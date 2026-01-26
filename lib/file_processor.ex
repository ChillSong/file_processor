defmodule FileProcessor do
  @moduledoc """
  Main orchestrator for the FileProcessor system.
  Handles file discovery, parallel/sequential execution, and global reporting.
  Modified to return results for benchmarking purposes.
  """
  require Logger

  @supported_extensions [".csv", ".json", ".log"]
  @output_dir "output"

  # ==================================================
  # PUBLIC API
  # ==================================================

  # MAIN ENTRY POINT
  # EXPECTS:
  #   - paths: List of strings (files or directories)
  #   - mode: Atom (:sequential or :parallel)
  #   - timeout: Integer (milliseconds)
  # RETURNS: {:ok, analysis_map, time} or {:error, reason}
  def run(paths, mode, timeout) do
    File.mkdir_p!(@output_dir)
    Logger.info(">>> Starting Process [Mode: #{mode}] [Timeout: #{timeout}ms]")

    # 1. Discovery and Classification
    # Purpose: Transforms raw strings into validated 'work unit' maps
    work_units =
      paths
      |> discover_files()
      |> filter_supported_files()
      |> validate_files()
      |> build_work_units()

    grouped_by_type = group_by_type(work_units)

    # 2. Progress Feedback
    total_files = length(work_units)
    IO.puts("\nProcessing Progress (#{total_files} files):")
    render_progress(0, total_files)

    # 3. Core Execution
    # Purpose: Executes the parsing logic and captures performance metrics
    {results, elapsed_time} =
      measure_time(fn ->
        case mode do
          :sequential -> execute_generators_sequentially(grouped_by_type, timeout, total_files)
          :parallel -> execute_generators_in_parallel(grouped_by_type, timeout, total_files)
        end
      end)

    IO.puts("\n")

    # 4. Result Analysis and Reporting
    success_count = Enum.count(results, fn {status, _, _, _} -> status == :ok end)

    if success_count > 0 do
      # If at least one file worked, aggregate data and write the .txt file
      analysis = analyze_results(results)
      generate_report(analysis, elapsed_time, mode, paths, timeout)
      Logger.info(">>> Report successfully generated at #{@output_dir}/reporte_global.txt")

      # RETURN: Analysis and time for external benchmarking
      {:ok, analysis, elapsed_time}
    else
      Logger.warning(">>> No global report generated: No valid files found.")
      {:error, :no_valid_results}
    end
  end

  # ==================================================
  # PROGRESS BAR RENDERER
  # ==================================================

  # EXPECTS: current (int), total (int)
  # BEHAVIOR: Uses '\r' to overwrite the current line in the terminal without scrolling
  defp render_progress(current, total) do
    percent = if total > 0, do: div(current * 100, total), else: 100
    filled = div(percent, 5)
    empty = 20 - filled
    bar = String.duplicate("█", filled) <> String.duplicate("░", empty)

    IO.write("\r[#{bar}] #{percent}% (#{current}/#{total})")
  end

  # ==================================================
  # TIME MEASUREMENT
  # ==================================================

  # EXPECTS: Anonymous function (fn -> ... end)
  # RETURNS: {function_result, float_seconds}
  defp measure_time(fun) do
    start = System.monotonic_time(:nanosecond)
    result = fun.()
    finish = System.monotonic_time(:nanosecond)

    elapsed_seconds = (finish - start) / 1_000_000_000
    {result, Float.round(elapsed_seconds, 4)}
  end

  # ==================================================
  # FILE DISCOVERY & PREPARATION
  # ==================================================

  # EXPECTS: List of paths. If a path is a dir, it lists all children.
  # RETURNS: A flattened list of file paths.
  defp discover_files(paths) do
    paths
    |> Enum.flat_map(fn path ->
      cond do
        File.regular?(path) -> [path]
        File.dir?(path) ->
          File.ls!(path)
          |> Enum.map(&Path.join(path, &1))
        true -> []
      end
    end)
  end

  # EXPECTS: List of strings.
  # RETURNS: List containing only files with allowed extensions.
  defp filter_supported_files(files) do
    Enum.filter(files, fn file ->
      File.regular?(file) and Path.extname(file) in @supported_extensions
    end)
  end

  defp validate_files(files), do: Enum.filter(files, &File.exists?/1)

  # EXPECTS: Validated list of file paths.
  # RETURNS: List of maps %{path: str, type: atom}
  defp build_work_units(files) do
    Enum.map(files, fn file ->
      %{path: file, type: file_type(file)}
    end)
  end

  defp file_type(file) do
    case Path.extname(file) do
      ".csv" -> :csv
      ".json" -> :json
      ".log" -> :log
    end
  end

  # EXPECTS: List of work_units
  # RETURNS: Map grouped by type key, e.g., %{csv: [...], json: [...]}
  defp group_by_type(units), do: Enum.group_by(units, & &1.type)

  # ==================================================
  # EXECUTION LOGIC
  # ==================================================

  # BEHAVIOR: Processes all files on the same process using Enum.reduce.
  # RETURNS: A list of result tuples.
  defp execute_generators_sequentially(grouped, _timeout, total) do
    all_units = (Map.get(grouped, :csv, []) ++ Map.get(grouped, :json, []) ++ Map.get(grouped, :log, []))

    {results, _} = Enum.reduce(all_units, {[], 0}, fn unit, {acc, count} ->
      res = dispatch_to_parser(unit)
      new_count = count + 1
      render_progress(new_count, total)
      {acc ++ [res], new_count}
    end)
    results
  end

  # BEHAVIOR: Uses Task.async_stream to process files in parallel.
  # max_concurrency is set to the number of CPU cores.
  # RETURNS: A list of result tuples.
  defp execute_generators_in_parallel(grouped, timeout, total) do
    all_units = (Map.get(grouped, :csv, []) ++ Map.get(grouped, :json, []) ++ Map.get(grouped, :log, []))

    all_units
    |> Task.async_stream(fn unit -> dispatch_to_parser(unit) end,
        max_concurrency: System.schedulers_online(),
        timeout: timeout,
        on_timeout: :kill_task
       )
    |> Enum.reduce({[], 0}, fn task_result, {acc, count} ->
      res = case task_result do
        {:ok, result} -> result
        {:error, _reason} ->
          Logger.error("CRITICAL ERROR: A process failed unexpectedly")
          {:error, :unknown, "unknown", :process_crashed}
        {:exit, :timeout} ->
          Logger.error("CRITICAL TIMEOUT: A process exceeded the time limit")
          {:error, :timeout, "unknown", :timeout_reached}
      end
      new_count = count + 1
      render_progress(new_count, total)
      {acc ++ [res], new_count}
    end)
    |> elem(0)
  end

  # ==================================================
  # DISPATCHER
  # ==================================================

  # BEHAVIOR: Directs the unit to the specific parser module.
  defp dispatch_to_parser(%{path: path, type: :csv}), do: FileProcessor.CSVParser.parse(path, @output_dir)
  defp dispatch_to_parser(%{path: path, type: :json}), do: FileProcessor.JSONParser.parse(path, @output_dir)
  defp dispatch_to_parser(%{path: path, type: :log}), do: FileProcessor.LOGParser.parse(path, @output_dir)

  # ==================================================
  # RESULT ANALYSIS
  # ==================================================

  # EXPECTS: List of tuples {:ok, type, path, data} or {:error, ...}
  # RETURNS: A organized map with categorized results.
  defp analyze_results(results) do
    initial = %{csv: [], json: [], log: [], errors: []}

    Enum.reduce(results, initial, fn
      {:ok, :csv, path, data}, acc -> %{acc | csv: acc.csv ++ [{path, data}]}
      {:ok, :json, path, data}, acc -> %{acc | json: acc.json ++ [{path, data}]}
      {:ok, :log, path, data}, acc -> %{acc | log: acc.log ++ [{path, data}]}
      {:error, type, path, reason}, acc -> %{acc | errors: acc.errors ++ [{type, path, reason}]}
      _, acc -> acc
    end)
  end

  # ==================================================
  # REPORT GENERATION & HELPERS
  # ==================================================

  # BEHAVIOR: Constructs a large string using heredocs and writes it to disk.
  defp generate_report(analysis, elapsed_time, mode, paths, timeout) do
    stats = global_stats(analysis)
    timestamp = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_string()

    # Dynamic section building - only add content if the list is not empty
    csv_part = if analysis.csv != [], do: """
--------------------------------------------------------------------------------
CSV FILE METRICS
--------------------------------------------------------------------------------
#{csv_section(analysis.csv)}
Totales Consolidados CSV:
  - Ventas totales: $#{stats.csv_total_sales}
  - Productos únicos totales: #{stats.csv_total_products}
""", else: ""

    json_part = if analysis.json != [], do: """
--------------------------------------------------------------------------------
JSON FILE METRICS
--------------------------------------------------------------------------------
#{json_section(analysis.json)}
""", else: ""

    log_part = if analysis.log != [], do: """
--------------------------------------------------------------------------------
LOG FILE METRICS
--------------------------------------------------------------------------------
#{log_section(analysis.log)}
""", else: ""

    error_part = if analysis.errors != [], do: """
--------------------------------------------------------------------------------
ERRORS AND WARNINGS
--------------------------------------------------------------------------------
#{error_section(analysis.errors)}
""", else: ""

    report = """
================================================================================
                        GLOBAL PROCESSING REPORT
================================================================================

Generation Date: #{timestamp}
Processed Paths: #{Enum.join(paths, ", ")}
Execution Mode: #{mode}
Configuration: Timeout limit #{timeout}ms

--------------------------------------------------------------------------------
EXECUTIVE SUMMARY
--------------------------------------------------------------------------------
Total Files Processed: #{stats.total}
  - CSV Files: #{stats.csv}
  - JSON Files: #{stats.json}
  - LOG Files: #{stats.log}

Total Elapsed Time: #{elapsed_time} seconds
Files with Errors: #{stats.errors}
Success Rate: #{stats.success_rate}%
#{csv_part}#{json_part}#{log_part}#{error_part}
================================================================================
                              END OF REPORT
================================================================================
"""
    File.write!(Path.join(@output_dir, "reporte_global.txt"), report)
  end

  # BEHAVIOR: Calculates totals by iterating through the analysis map.
  # USES: MapSet to calculate unique product names across ALL CSV files.
  defp global_stats(a) do
    total = length(a.csv) + length(a.json) + length(a.log) + length(a.errors)
    success = total - length(a.errors)

    {total_sales, products_set} =
      Enum.reduce(a.csv, {0.0, MapSet.new()}, fn {_path, d}, {sales_acc, set_acc} ->
        new_set = MapSet.union(set_acc, MapSet.new(d.all_product_names))
        {sales_acc + d.total_ventas, new_set}
      end)

    %{
      total: total,
      csv: length(a.csv),
      json: length(a.json),
      log: length(a.log),
      success_rate: if(total > 0, do: Float.round(success * 100 / total, 1), else: 0.0),
      errors: length(a.errors),
      csv_total_sales: Float.round(total_sales, 2),
      csv_total_products: MapSet.size(products_set)
    }
  end

  # FORMATTERS: These convert data maps into human-readable strings for the report.

  defp csv_section(files) do
    Enum.map_join(files, "\n", fn {path, d} ->
      """
[Archivo: #{Path.basename(path)}]
  * Total de Ventas: $#{d.total_ventas}
  * Productos Únicos: #{d.productos_unicos}
  * Producto más vendido: #{elem(d.producto_mas_vendido, 0)} (#{elem(d.producto_mas_vendido, 1)} unidades)
  * Descuento Promedio: #{d.descuento_promedio}%
  * Período: #{d.periodo_inicio} a #{d.periodo_fin}
"""
    end)
  end

  defp json_section(files) do
    Enum.map_join(files, "\n", fn {path, d} ->
      acciones_formateadas =
        d.top_acciones
        |> Enum.with_index(1)
        |> Enum.map_join("\n", fn {{accion, veces}, idx} ->
          "    #{idx}. #{accion} (#{veces} veces)"
        end)

      """
[Archivo: #{Path.basename(path)}]
  * Usuarios registrados: #{d.total_usuarios}
  * Usuarios activos: #{d.usuarios_activos} (#{d.porcentaje_activos}%)
  * Duración promedio de sesión: #{div(d.duracion_promedio_segundos, 60)} minutos
  * Páginas visitadas totales: #{d.paginas_visitadas_totales}
  * Top acciones:
#{acciones_formateadas}
"""
    end)
  end

  defp log_section(files) do
    Enum.map_join(files, "\n", fn {path, d} ->
      niveles_formateados =
        Enum.map_join(d.levels, "\n", fn {nivel, conteo, porc} ->
          "    - #{nivel}: #{conteo} (#{porc}%)"
        end)

      """
[Archivo: #{Path.basename(path)}]
  * Total de entradas: #{d.total_valid_entries + d.total_invalid_entries}
  * Distribución por nivel:
#{niveles_formateados}
  * Componente más problemático: #{elem(d.componente_mas_problematico, 0)} (#{elem(d.componente_mas_problematico, 1)} entradas)
  * Patrón de error frecuente: "#{elem(d.patron_error_frecuente, 0)}" (#{elem(d.patron_error_frecuente, 1)} ocurrencias)
"""
    end)
  end

  defp error_section(errors) do
    Enum.map_join(errors, "\n", fn {type, path, reason} ->
      "✗ [#{type}] #{Path.basename(path)}: #{inspect(reason)}"
    end)
  end
end
