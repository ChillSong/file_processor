defmodule FileProcessor do
  require Logger

  @supported_extensions [".csv", ".json", ".log"]
  @output_dir "output"

  # ==================================================
  # PUBLIC API
  # ==================================================
  def run(paths, mode, timeout) do
    File.mkdir_p!(@output_dir)
    Logger.info(">>> Iniciando Procesamiento [Modo: #{mode}] [Timeout: #{timeout}ms]")

    # 1. Discovery and Classification
    work_units =
      paths
      |> discover_files()
      |> filter_supported_files()
      |> validate_files()
      |> build_work_units()

    grouped_by_type = group_by_type(work_units)

    # 2. Progress Feedback
    total_files = length(work_units)
    IO.puts("\nProgreso de procesamiento (#{total_files} archivos):")
    render_progress(0, total_files)

    # 3. Core Execution
    {results, elapsed_time} =
      measure_time(fn ->
        case mode do
          :sequential -> execute_generators_sequentially(grouped_by_type, timeout, total_files)
          :parallel -> execute_generators_in_parallel(grouped_by_type, timeout, total_files)
        end
      end)

    IO.puts("\n")

    # 4. Conditional Result Analysis and Reporting
    # We count how many files were successfully processed
    success_count = Enum.count(results, fn {status, _, _, _} -> status == :ok end)

    if success_count > 0 do
      # Only generate the global report if at least one file was successful
      analysis = analyze_results(results)
      generate_report(analysis, elapsed_time, mode, paths, timeout)
      Logger.info(">>> Reporte generado exitosamente en #{@output_dir}/reporte_global.txt")
    else
      # If everything failed, we skip the global report generation
      Logger.warning(">>> No se generó reporte global: Todos los archivos procesados fallaron o no había archivos válidos.")
    end
  end

  # ==================================================
  # PROGRESS BAR RENDERER
  # ==================================================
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

  defp filter_supported_files(files) do
    Enum.filter(files, fn file ->
      File.regular?(file) and Path.extname(file) in @supported_extensions
    end)
  end

  defp validate_files(files), do: Enum.filter(files, &File.exists?/1)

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

  defp group_by_type(units), do: Enum.group_by(units, & &1.type)

  # ==================================================
  # EXECUTION LOGIC
  # ==================================================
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

  defp execute_generators_in_parallel(grouped, timeout, total) do
    all_units = (Map.get(grouped, :csv, []) ++ Map.get(grouped, :json, []) ++ Map.get(grouped, :log, []))

    tasks = Enum.map(all_units, fn unit ->
      Task.async(fn -> dispatch_to_parser(unit) end)
    end)

    {results, _} = Enum.reduce(tasks, {[], 0}, fn task, {acc, count} ->
      res = case Task.yield(task, timeout) || Task.shutdown(task) do
        {:ok, result} -> result
        nil ->
          Logger.error("CRITICAL TIMEOUT: Un proceso no respondió dentro de #{timeout}ms")
          {:error, :timeout, "desconocido", :timeout_reached}
      end
      new_count = count + 1
      render_progress(new_count, total)
      {acc ++ [res], new_count}
    end)
    results
  end

  # ==================================================
  # DISPATCHER
  # ==================================================
  defp dispatch_to_parser(%{path: path, type: :csv}), do: FileProcessor.CSVParser.parse(path, @output_dir)
  defp dispatch_to_parser(%{path: path, type: :json}), do: FileProcessor.JSONParser.parse(path, @output_dir)
  defp dispatch_to_parser(%{path: path, type: :log}), do: FileProcessor.LOGParser.parse(path, @output_dir)

  # ==================================================
  # RESULT ANALYSIS
  # ==================================================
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
  defp generate_report(analysis, elapsed_time, mode, paths, timeout) do
    stats = global_stats(analysis)
    timestamp = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_string()

    report = """
================================================================================
                        REPORTE GLOBAL DE PROCESAMIENTO
================================================================================

Fecha de Generación: #{timestamp}
Rutas Procesadas: #{Enum.join(paths, ", ")}
Modo de Ejecución: #{mode}
Configuración: Tiempo límite #{timeout}ms

--------------------------------------------------------------------------------
RESUMEN EJECUTIVO
--------------------------------------------------------------------------------
Total de Archivos Procesados: #{stats.total}
  - Archivos CSV: #{stats.csv}
  - Archivos JSON: #{stats.json}
  - Archivos LOG: #{stats.log}

Tiempo Total Transcurrido: #{elapsed_time} segundos
Archivos con Errores: #{stats.errors}
Tasa de Éxito: #{stats.success_rate}%

--------------------------------------------------------------------------------
MÉTRICAS DE ARCHIVOS CSV
--------------------------------------------------------------------------------
#{csv_section(analysis.csv)}

--------------------------------------------------------------------------------
MÉTRICAS DE ARCHIVOS JSON
--------------------------------------------------------------------------------
#{json_section(analysis.json)}

--------------------------------------------------------------------------------
MÉTRICAS DE ARCHIVOS LOG
--------------------------------------------------------------------------------
#{log_section(analysis.log)}

--------------------------------------------------------------------------------
ERRORES Y ADVERTENCIAS
--------------------------------------------------------------------------------
#{error_section(analysis.errors)}

================================================================================
                              FIN DEL REPORTE
================================================================================
"""
    File.write!(Path.join(@output_dir, "reporte_global.txt"), report)
  end

  defp global_stats(a) do
    total = length(a.csv) + length(a.json) + length(a.log) + length(a.errors)
    success = total - length(a.errors)
    %{
      total: total,
      csv: length(a.csv),
      json: length(a.json),
      log: length(a.log),
      success_rate: if(total > 0, do: Float.round(success * 100 / total, 1), else: 0.0),
      errors: length(a.errors)
    }
  end

  # Helpers remain in Spanish for user-facing output
  defp csv_section([]), do: "No se procesaron archivos CSV.\n"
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

  defp json_section([]), do: "No se procesaron archivos JSON.\n"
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

  defp log_section([]), do: "No se procesaron archivos LOG.\n"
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

  defp error_section([]), do: "No se detectaron errores.\n"
  defp error_section(errors) do
    Enum.map_join(errors, "\n", fn {type, path, reason} ->
      "✗ [#{type}] #{Path.basename(path)}: #{inspect(reason)}"
    end)
  end
end
