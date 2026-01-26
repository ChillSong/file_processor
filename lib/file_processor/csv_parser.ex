# Format definition to accept quotes as normal text
NimbleCSV.define(FileProcessor.CSVFormat,
  separator: ",",
  escape: "\0"
)

defmodule FileProcessor.CSVParser do
  @moduledoc """
  Parser for CSV sales files.
  Provides detailed error reporting for corrupted lines while
  maintaining performance through Enum.reduce.
  """
  alias FileProcessor.CSVFormat

  @expected_headers [
    "fecha",
    "producto",
    "categoria",
    "precio_unitario",
    "cantidad",
    "descuento"
  ]

  # ==================================================
  # ENTRY POINT
  # ==================================================

  # EXPECTS: file_path (string), output_dir (string)
  # RETURNS: {:ok, :csv, path, result_map} OR {:error, :csv, path, reason}
  # BEHAVIOR: Reads file, cleans BOM, splits by lines and validates headers.
  def parse(file_path, output_dir \\ "output") do
    try do
      # Read and remove the invisible BOM that could offset headers
      content = File.read!(file_path) |> String.replace("\uFEFF", "")

      # Process line by line to handle Windows (CRLF) properly
      rows =
        content
        |> String.split(~r/\r?\n/, trim: true)
        |> Enum.map(fn line ->
          [fields] = CSVFormat.parse_string(line, skip_headers: false)
          fields
        end)

      case rows do
        [] ->
          write_fatal_error(file_path, output_dir, "Empty CSV file")
          {:error, :csv, file_path, :empty_file}

        [header | data_rows] ->
          # Header normalization: trimming, lowercase and quote removal
          header = Enum.map(header, fn h ->
            h |> String.trim() |> String.replace("\"", "") |> String.downcase()
          end)

          if header != @expected_headers do
            actual = Enum.join(header, "|")
            write_fatal_error(file_path, output_dir, "Invalid CSV headers. Received: [#{actual}]")
            {:error, :csv, file_path, :invalid_headers}
          else
            process_rows(file_path, data_rows, output_dir)
          end
      end
    rescue
      e ->
        error_msg = "Unrecoverable error: #{inspect(e)}"
        write_fatal_error(file_path, output_dir, error_msg)
        {:error, :csv, file_path, :read_error}
    end
  end

  # ==================================================
  # ROW PROCESSING
  # ==================================================

  # EXPECTS: file_path (str), rows (list of lists), output_dir (str)
  # BEHAVIOR: Iterates through rows using Enum.reduce to accumulate metrics or errors.
  # RETURNS: {:ok, ...} if clean, or {:error, ...} if line errors are found.
  defp process_rows(file_path, rows, output_dir) do
    initial_state = %{
      total_sales: 0.0,
      products: %{},
      categories: %{},
      discounts: [],
      dates: [],
      errors: [],
      processed_lines: 0
    }

    final_state =
      rows
      |> Enum.with_index(2) # Starts at 2 considering the header is line 1
      |> Enum.reduce(initial_state, fn {fields, line_number}, state ->
        case parse_line(fields) do
          {:ok, data} ->
            update_metrics(state, data)

          {:error, msg} ->
            %{state | errors: [{line_number, msg} | state.errors]}
        end
      end)

    # Error handling logic
    if final_state.errors != [] do
      write_line_errors(file_path, final_state.errors, output_dir)
      {:error, :csv, file_path, "File contains #{length(final_state.errors)} corrupted lines"}
    else
      cond do
        final_state.processed_lines == 0 ->
          write_fatal_error(file_path, output_dir, "No valid data rows found")
          {:error, :csv, file_path, :no_valid_lines}

        true ->
          {:ok, :csv, file_path, build_result(final_state)}
      end
    end
  end

  # ==================================================
  # LINE PARSING
  # ==================================================

  # EXPECTS: List of field strings.
  # BEHAVIOR: Cleans quotes, checks column count, and triggers specific type validations.
  # RETURNS: {:ok, data_map} or {:error, reason_string}
  defp parse_line(fields) do
    # Remove loose quotes and whitespace from fields
    fields = Enum.map(fields, fn f -> String.trim(f) |> String.replace("\"", "") end)
    actual_count = length(fields)

    if actual_count != 6 do
      {:error, "Wrong column count: expected 6, got #{actual_count}"}
    else
      [date, product, category, price, quantity, discount] = fields

      # Pipeline of validations using 'with' to stop at the first error
      with {:ok, date} <- validate_date(date),
           {:ok, price} <- validate_float(price, "price"),
           {:ok, quantity} <- validate_integer(quantity, "quantity"),
           {:ok, discount} <- validate_discount(discount) do
        {:ok,
         %{
           date: date,
           product: product,
           category: category,
           price: price,
           quantity: quantity,
           discount: discount
         }}
      else
        {:error, msg} -> {:error, msg}
      end
    end
  end

  # ==================================================
  # VALIDATIONS
  # ==================================================

  # INTERNAL VALIDATORS
  # Each takes a string and returns {:ok, typed_value} or {:error, msg}

  defp validate_date(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {:ok, date}
      _ -> {:error, "Invalid date format: expected YYYY-MM-DD, received [#{value}]"}
    end
  end

  defp validate_float(value, field_name) do
    case Float.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _ ->
        case Integer.parse(value) do
          {number, ""} -> {:ok, number / 1.0}
          _ -> {:error, "Invalid #{field_name}: expected decimal number, received [#{value}]"}
        end
    end
  end

  defp validate_integer(value, field_name) do
    case Integer.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _ -> {:error, "Invalid #{field_name}: expected whole number, received [#{value}]"}
    end
  end

  defp validate_discount(value) do
    case Float.parse(value) do
      {number, ""} when number >= 0 and number <= 100 ->
        {:ok, number}
      {number, ""} ->
        {:error, "Discount out of range: expected 0-100, received [#{number}]"}
      _ ->
        {:error, "Invalid discount: expected percentage number, received [#{value}]"}
    end
  end

  # ==================================================
  # METRICS
  # ==================================================

  # EXPECTS: state map, data map from parse_line.
  # BEHAVIOR: Updates sales, product counts, and category totals.
  # RETURNS: Updated state map.
  defp update_metrics(state, data) do
    sale_amount = data.price * data.quantity * (1 - data.discount / 100)

    state
    |> Map.update!(:total_sales, &(&1 + sale_amount))
    |> Map.update!(:products,
      &Map.update(&1, data.product, data.quantity, fn v -> v + data.quantity end)
    )
    |> Map.update!(:categories,
      &Map.update(&1, data.category, sale_amount, fn v -> v + sale_amount end)
    )
    |> Map.update!(:discounts, &[data.discount | &1])
    |> Map.update!(:dates, &[data.date | &1])
    |> Map.update!(:processed_lines, &(&1 + 1))
  end

  # ==================================================
  # RESULT NORMALIZATION
  # ==================================================

  # EXPECTS: The final state map from process_rows.
  # BEHAVIOR: Computes averages, identifies max values, and formats dates.
  # RETURNS: A structured map ready for the report.
  defp build_result(state) do
    {best_selling_product, product_units} =
      Enum.max_by(state.products, fn {_k, v} -> v end, fn -> {"N/A", 0} end)

    {top_category, category_amount} =
      Enum.max_by(state.categories, fn {_k, v} -> v end, fn -> {"N/A", 0.0} end)

    avg_discount =
      if state.discounts != [] do
        Enum.sum(state.discounts) / length(state.discounts)
      else
        0.0
      end

    %{
      total_ventas: Float.round(state.total_sales, 2),
      productos_unicos: map_size(state.products),
      # Added for cross-file unique product consolidation in FileProcessor
      all_product_names: Map.keys(state.products),
      producto_mas_vendido: {best_selling_product, product_units},
      categoria_top: {top_category, Float.round(category_amount, 2)},
      descuento_promedio: Float.round(avg_discount, 1),
      periodo_inicio: min_date(state.dates),
      periodo_fin: max_date(state.dates)
    }
  end

  defp min_date([]), do: "N/A"
  defp min_date(dates), do: Enum.min(dates) |> Date.to_string()

  defp max_date([]), do: "N/A"
  defp max_date(dates), do: Enum.max(dates) |> Date.to_string()

  # ==================================================
  # ERROR REPORTS
  # ==================================================

  # BEHAVIOR: Helper functions to write error logs to the 'output/errors/csv' folder.

  defp error_path(file_path, output_dir) do
    Path.join([output_dir, "errors", "csv", Path.basename(file_path) <> ".errors.txt"])
  end

  defp write_fatal_error(file_path, output_dir, msg) do
    path = error_path(file_path, output_dir)
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    FATAL ERROR
    File: #{Path.basename(file_path)}
    Reason: #{msg}
    """)
  end

  defp write_line_errors(_file_path, [], _output_dir), do: :ok

  defp write_line_errors(file_path, errors, output_dir) do
    path = error_path(file_path, output_dir)
    File.mkdir_p!(Path.dirname(path))

    header = "ERROR REPORT - #{Path.basename(file_path)}\n" <>
             "Found #{length(errors)} corrupted lines.\n" <>
             String.duplicate("-", 30) <> "\n"

    content =
      errors
      |> Enum.reverse()
      |> Enum.map(fn {line, msg} -> "Line #{line}: #{msg}" end)
      |> Enum.join("\n")

    File.write!(path, header <> content)
  end
end
