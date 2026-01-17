# Mantenemos la definición del formato para que acepte comillas como texto normal
NimbleCSV.define(FileProcessor.CSVFormat,
  separator: ",",
  escape: "\0"
)

defmodule FileProcessor.CSVParser do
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
  def parse(file_path, output_dir \\ "output") do
    try do
      # Leemos y eliminamos el BOM invisible que descuadra los encabezados
      content = File.read!(file_path) |> String.replace("\uFEFF", "")

      # Procesamos línea por línea para evitar que Windows (CRLF) mezcle el header con los datos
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
          # Limpieza del encabezado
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
      |> Enum.with_index(2)
      |> Enum.reduce(initial_state, fn {fields, line_number}, state ->
        case parse_line(fields) do
          {:ok, data} ->
            update_metrics(state, data)

          {:error, msg} ->
            %{state | errors: [{line_number, msg} | state.errors]}
        end
      end)

    # CONSIDERACIÓN: Si hay errores en las líneas, devolvemos tupla de error
    # para que el reporte global lo contabilice correctamente.
    if final_state.errors != [] do
      write_line_errors(file_path, final_state.errors, output_dir)
      {:error, :csv, file_path, "Archivo con #{length(final_state.errors)} líneas corruptas"}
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
  defp parse_line(fields) do
    # Quitamos comillas sueltas de los campos de texto
    fields = Enum.map(fields, fn f -> String.trim(f) |> String.replace("\"", "") end)

    if length(fields) != 6 do
      {:error, "Incorrect number of fields"}
    else
      [date, product, category, price, quantity, discount] = fields

      with {:ok, date} <- validate_date(date),
           {:ok, price} <- validate_float(price, "Invalid price"),
           {:ok, quantity} <- validate_integer(quantity, "Invalid quantity"),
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
  defp validate_date(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {:ok, date}
      _ -> {:error, "Invalid date format"}
    end
  end

  defp validate_float(value, msg) do
    case Float.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _ ->
        case Integer.parse(value) do
          {number, ""} -> {:ok, number / 1.0}
          _ -> {:error, msg}
        end
    end
  end

  defp validate_integer(value, msg) do
    case Integer.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _ -> {:error, msg}
    end
  end

  defp validate_discount(value) do
    case Float.parse(value) do
      {number, ""} when number >= 0 and number <= 100 -> {:ok, number}
      _ -> {:error, "Discount out of range"}
    end
  end

  # ==================================================
  # METRICS
  # ==================================================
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
  defp build_result(state) do
    {producto_mas_vendido, unidades_producto} =
      Enum.max_by(state.products, fn {_k, v} -> v end, fn -> {"N/A", 0} end)

    {categoria_top, monto_categoria} =
      Enum.max_by(state.categories, fn {_k, v} -> v end, fn -> {"N/A", 0.0} end)

    descuento_promedio =
      if state.discounts != [] do
        Enum.sum(state.discounts) / length(state.discounts)
      else
        0.0
      end

    %{
      total_ventas: Float.round(state.total_sales, 2),
      productos_unicos: map_size(state.products),
      producto_mas_vendido: {producto_mas_vendido, unidades_producto},
      categoria_top: {categoria_top, Float.round(monto_categoria, 2)},
      descuento_promedio: Float.round(descuento_promedio, 1),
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

    content =
      errors
      |> Enum.reverse()
      |> Enum.map(fn {line, msg} -> "Line #{line}: #{msg}" end)
      |> Enum.join("\n")

    File.write!(path, content)
  end
end
