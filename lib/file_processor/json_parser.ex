defmodule FileProcessor.JSONParser do
  @moduledoc """
  Module responsible for processing user and session JSON files.
  """

  # ==================================================
  # ENTRY POINT
  # ==================================================

  # EXPECTS: path (string), output_dir (string)
  # RETURNS: {:ok, :json, path, metrics_map} OR {:error, :json, path, reason_string}
  # BEHAVIOR: Coordinates reading, decoding, and metric extraction using a 'with' pipeline.
  def parse(path, output_dir \\ "output") do
    with {:ok, content} <- File.read(path),
         {:ok, data} <- decode_json(content),
         {:ok, metrics} <- process_data(data) do
      {:ok, :json, path, metrics}
    else
      {:error, reason} ->
        write_error(path, output_dir, reason)
        {:error, :json, path, reason}
    end
  rescue
    _ ->
      reason = error_report(:read_error)
      write_error(path, output_dir, reason)
      {:error, :json, path, reason}
  end

  # ==================================================
  # DECODING
  # ==================================================

  # EXPECTS: content (binary/string)
  # RETURNS: {:ok, decoded_data} OR {:error, formatted_error_message}
  # BEHAVIOR: Uses Jason library to parse JSON and catches decoding errors to pinpoint failure positions.
  defp decode_json(content) do
    case Jason.decode(content) do
      {:ok, data} -> {:ok, data}
      {:error, %Jason.DecodeError{} = error} ->
        {:error, error_report(:invalid_json, %{position: error.position})}
    end
  end

  # ==================================================
  # DATA PROCESSING
  # ==================================================

  # EXPECTS: A map containing "usuarios" and "sesiones" keys as lists.
  # RETURNS: {:ok, metrics_map}
  # BEHAVIOR: Performs statistical analysis on user activity and session lengths.
  defp process_data(%{"usuarios" => usuarios, "sesiones" => sesiones})
       when is_list(usuarios) and is_list(sesiones) do
    total_usuarios = length(usuarios)

    # Calculate active user count
    usuarios_activos =
      Enum.count(usuarios, fn u -> u["activo"] == true end)

    # Filter out corrupted or negative duration sessions
    sesiones_validas =
      Enum.filter(sesiones, fn s ->
        is_integer(s["duracion_segundos"]) and s["duracion_segundos"] > 0
      end)

    total_sesiones = length(sesiones_validas)

    # Calculate average duration (integer division)
    duracion_promedio =
      if total_sesiones > 0 do
        sesiones_validas
        |> Enum.map(& &1["duracion_segundos"])
        |> Enum.sum()
        |> div(total_sesiones)
      else
        0
      end

    total_paginas =
      sesiones_validas
      |> Enum.map(& &1["paginas_visitadas"])
      |> Enum.sum()

    # Identify top 3 most frequent actions using frequencies and reverse sorting
    top_acciones =
      sesiones_validas
      |> Enum.flat_map(& &1["acciones"])
      |> Enum.frequencies()
      |> Enum.sort_by(fn {_accion, veces} -> -veces end)
      |> Enum.take(3)

    {:ok,
     %{
       total_usuarios: total_usuarios,
       usuarios_activos: usuarios_activos,
       porcentaje_activos: porcentaje(total_usuarios, usuarios_activos),
       sesiones_validas: total_sesiones,
       duracion_promedio_segundos: duracion_promedio,
       paginas_visitadas_totales: total_paginas,
       top_acciones: top_acciones
     }}
  end

  # Fallback for JSON files that don't match the expected schema
  defp process_data(_) do
    {:error, error_report(:invalid_structure)}
  end

  # ==================================================
  # ERROR REPORTING
  # ==================================================

  # BEHAVIOR: Unified error message generator using multi-clause patterns.
  # EXPECTS: type (atom), extra (map for context)
  # RETURNS: string
  defp error_report(type, extra \\ %{})

  defp error_report(:invalid_json, %{position: pos}) do
    "Error de sintaxis JSON cerca de la posición #{pos}"
  end

  defp error_report(:invalid_structure, _) do
    "Estructura JSON inválida: faltan las llaves requeridas ('usuarios' o 'sesiones')"
  end

  defp error_report(:read_error, _) do
    "No se pudo leer el archivo o el formato es incompatible"
  end

  defp error_report(type, _) do
    "Error desconocido: #{type}"
  end

  # BEHAVIOR: Writes a detailed .txt error log to the output folder.
  defp write_error(file_path, output_dir, error_message) do
    path = error_path(file_path, output_dir)
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    ERROR DE PROCESAMIENTO JSON
    ===========================
    Fecha: #{DateTime.utc_now()}
    Archivo: #{Path.basename(file_path)}
    Detalle: #{error_message}
    """)
  end

  defp error_path(file_path, output_dir) do
    Path.join([output_dir, "errors", "json", Path.basename(file_path) <> ".errors.txt"])
  end

  # ==================================================
  # UTILITIES
  # ==================================================

  # BEHAVIOR: Calculates percentage safely avoiding division by zero.
  defp porcentaje(total, activos) do
    if total > 0, do: Float.round(activos / total * 100, 1), else: 0.0
  end
end
