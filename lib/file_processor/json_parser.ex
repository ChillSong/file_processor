defmodule FileProcessor.JSONParser do
  # ==================================================
  # ENTRY POINT
  # ==================================================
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
  defp decode_json(content) do
    case Jason.decode(content) do
      {:ok, data} -> {:ok, data}
      {:error, %Jason.DecodeError{} = error} ->
        {:error, error_report(:invalid_json, %{position: error.position, token: error.token})}
    end
  end

  # ==================================================
  # DATA PROCESSING
  # ==================================================
  defp process_data(%{"usuarios" => usuarios, "sesiones" => sesiones})
       when is_list(usuarios) and is_list(sesiones) do
    total_usuarios = length(usuarios)

    usuarios_activos =
      Enum.count(usuarios, fn u -> u["activo"] == true end)

    sesiones_validas =
      Enum.filter(sesiones, fn s ->
        is_integer(s["duracion_segundos"]) and s["duracion_segundos"] > 0
      end)

    total_sesiones = length(sesiones_validas)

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

  defp process_data(_) do
    {:error, error_report(:invalid_structure)}
  end

  # ==================================================
  # ERROR REPORTING
  # ==================================================
  defp error_report(type, extra \\ %{}) do
    Map.merge(%{type: type, timestamp: DateTime.utc_now()}, extra)
  end

  defp write_error(file_path, output_dir, error) do
    path = error_path(file_path, output_dir)
    File.mkdir_p!(Path.dirname(path))

    content =
      error
      |> Enum.map(fn {k, v} -> "#{String.upcase(to_string(k))}: #{v}" end)
      |> Enum.join("\n")

    File.write!(path, """
    ERROR DE PROCESAMIENTO JSON
    Archivo: #{Path.basename(file_path)}
    #{content}
    """)
  end

  defp error_path(file_path, output_dir) do
    Path.join([output_dir, "errors", "json", Path.basename(file_path) <> ".errors.txt"])
  end

  # ==================================================
  # UTILITIES
  # ==================================================
  defp porcentaje(total, activos) do
    if total > 0, do: Float.round(activos / total * 100, 1), else: 0.0
  end
end
