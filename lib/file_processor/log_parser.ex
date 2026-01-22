defmodule FileProcessor.LOGParser do
  @log_regex ~r/^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2}) \[(DEBUG|INFO|WARN|ERROR|FATAL)\] \[(.+?)\] (.+)$/

  # Added for clarity in error reporting
  @expected_format "YYYY-MM-DD HH:MM:SS [LEVEL] [COMPONENT] MESSAGE"

  # ==================================================
  # ENTRY POINT
  # ==================================================
  def parse(file_path, output_dir \\ "output") do
    lines = File.stream!(file_path) |> Enum.to_list()

    initial_state = %{
      levels: %{},
      components: %{},
      error_messages: %{},
      total_valid: 0,
      total_invalid: 0,
      errors: []
    }

    final_state =
      lines
      |> Enum.with_index(1)
      |> Enum.reduce(initial_state, fn {line, number}, state ->
        case parse_line(line) do
          {:ok, data} ->
            update_metrics(state, data)

          {:error, msg} ->
            %{
              state
              | total_invalid: state.total_invalid + 1,
                errors: [{number, msg} | state.errors]
            }
        end
      end)

    # Write per-line error log file
    write_line_errors(file_path, final_state.errors, output_dir)

    # NOTE: If entries have errors, return an error tuple
    # so the global report accounts for it correctly.
    if final_state.errors != [] do
       {:error, :log, file_path, "File with #{final_state.total_invalid} invalid entries"}
    else
       {:ok, :log, file_path, build_metrics(final_state)}
    end

  rescue
    _ ->
      reason = error_report(:read_error)
      write_fatal_error(file_path, output_dir, reason)
      {:error, :log, file_path, :read_error}
  end

  # ==================================================
  # LINE PARSING
  # ==================================================
  defp parse_line(line) do
    case Regex.run(@log_regex, String.trim(line)) do
      [_, _date, _time, level, component, message] ->
        {:ok, %{level: level, component: component, message: message}}

      _ ->
        # ENHANCED: Added the expected structure to the error message
        {:error, "Invalid log format. Expected: [#{@expected_format}]"}
    end
  end

  # ==================================================
  # METRICS UPDATE
  # ==================================================
  defp update_metrics(state, data) do
    state
    |> Map.update!(:total_valid, &(&1 + 1))
    |> Map.update!(:levels, &Map.update(&1, data.level, 1, fn v -> v + 1 end))
    |> Map.update!(:components, &Map.update(&1, data.component, 1, fn v -> v + 1 end))
    |> then(fn s ->
      if data.level in ["ERROR", "FATAL"] do
        Map.update!(s, :error_messages, &Map.update(&1, data.message, 1, fn v -> v + 1 end))
      else
        s
      end
    end)
  end

  # ==================================================
  # RESULT NORMALIZATION
  # ==================================================
  defp build_metrics(state) do
    total = state.total_valid

    levels =
      Enum.map(state.levels, fn {n, c} ->
        percentage = if total > 0, do: Float.round(c * 100 / total, 1), else: 0.0
        {n, c, percentage}
      end)
      |> Enum.sort_by(fn {n, _, _} -> n end)

    {top_component, comp_count} =
      Enum.max_by(state.components, fn {_, v} -> v end, fn -> {"N/A", 0} end)

    {top_message, message_count} =
      Enum.max_by(state.error_messages, fn {_, v} -> v end, fn -> {"N/A", 0} end)

    %{
      total_valid_entries: total,
      total_invalid_entries: state.total_invalid,
      levels: levels,
      componente_mas_problematico: {top_component, comp_count},
      patron_error_frecuente: {top_message, message_count}
    }
  end

  # ==================================================
  # ERROR REPORTING
  # ==================================================
  defp error_report(type) do
    %{
      type: type,
      timestamp: DateTime.utc_now()
    }
  end

  defp write_fatal_error(file_path, output_dir, error) do
    path = error_path(file_path, output_dir)
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      """
      FATAL ERROR
      File: #{Path.basename(file_path)}
      TYPE: #{error.type}
      TIMESTAMP: #{error.timestamp}
      """
    )
  end

  defp write_line_errors(_file_path, [], _output_dir), do: :ok

  defp write_line_errors(file_path, errors, output_dir) do
    path = error_path(file_path, output_dir)
    File.mkdir_p!(Path.dirname(path))

    # ENHANCED: Added a header to the error file for better context
    header = "ERROR REPORT - #{Path.basename(file_path)}\n" <>
             "Expected structure: [#{@expected_format}]\n" <>
             String.duplicate("-", 40) <> "\n"

    content =
      errors
      |> Enum.reverse()
      |> Enum.map(fn {line, msg} -> "Line #{line}: #{msg}" end)
      |> Enum.join("\n")

    File.write!(path, header <> content)
  end

  defp error_path(file_path, output_dir) do
    Path.join([output_dir, "errors", "log", Path.basename(file_path) <> ".errors.txt"])
  end
end
