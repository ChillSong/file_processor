defmodule FileProcessorTest do
  use ExUnit.Case

  # ==================================================
  # CONFIGURACIÓN DE RUTAS
  # ==================================================
  @output_dir "output"
  @default_timeout 5000

  # Archivos Válidos
  @csv_valid "data/ventas_enero.csv"
  @json_valid "data/usuarios.json"
  @log_valid "data/sistema.log"

  # Archivos Corruptos / Malformados
  @csv_corrupt "data/ventas_corrupto.csv"
  @json_corrupt "data/usuarios_malformado.json"
  @log_corrupt "data/sistema_corrupto.log"

  setup do
    # Limpiamos la carpeta de salida antes de cada prueba
    File.rm_rf!(@output_dir)
    File.mkdir_p!(@output_dir)
    :ok
  end

  # ==================================================
  # PRUEBAS INDIVIDUALES: CSV PARSER
  # ==================================================
  test "CSV: Procesa archivo válido" do
    if File.exists?(@csv_valid) do
      result = FileProcessor.CSVParser.parse(@csv_valid, @output_dir)
      assert elem(result, 0) == :ok
    end
  end

  test "CSV: Maneja archivo corrupto" do
    if File.exists?(@csv_corrupt) do
      result = FileProcessor.CSVParser.parse(@csv_corrupt, @output_dir)
      # Validamos que el parser detecte el error
      assert elem(result, 0) == :error
    end
  end

  # ==================================================
  # PRUEBAS INDIVIDUALES: JSON PARSER
  # ==================================================
  test "JSON: Procesa archivo válido" do
    if File.exists?(@json_valid) do
      result = FileProcessor.JSONParser.parse(@json_valid, @output_dir)
      assert elem(result, 0) == :ok
    end
  end

  test "JSON: Maneja archivo malformado" do
    if File.exists?(@json_corrupt) do
      result = FileProcessor.JSONParser.parse(@json_corrupt, @output_dir)
      assert elem(result, 0) == :error
    end
  end

  # ==================================================
  # PRUEBAS INDIVIDUALES: LOG PARSER
  # ==================================================
  test "LOG: Procesa archivo válido" do
    if File.exists?(@log_valid) do
      result = FileProcessor.LOGParser.parse(@log_valid, @output_dir)
      assert elem(result, 0) == :ok
    end
  end

  test "LOG: Maneja archivo corrupto" do
    if File.exists?(@log_corrupt) do
      result = FileProcessor.LOGParser.parse(@log_corrupt, @output_dir)
      assert elem(result, 0) == :error
    end
  end

  # ==================================================
  # PRUEBAS DE INTEGRACIÓN (ENTREGA 3)
  # ==================================================
  test "Procesamiento Secuencial: Mezcla de archivos válidos y corruptos" do
    paths = [
      @csv_valid, @csv_corrupt,
      @json_valid, @json_corrupt,
      @log_valid, @log_corrupt
    ] |> Enum.filter(&File.exists?/1)

    if paths != [] do
      FileProcessor.run(paths, :sequential, @default_timeout)

      # El objetivo principal es que se genere el reporte consolidado
      report_path = Path.join(@output_dir, "reporte_global.txt")
      assert File.exists?(report_path)

      # Verificamos que el reporte contenga información de errores
      report_content = File.read!(report_path)
      assert String.contains?(report_content, "ERRORS AND WARNINGS")
    end
  end

  test "Procesamiento Paralelo: Resiliencia ante fallos múltiples" do
    paths = [
      @csv_corrupt, @json_corrupt, @log_corrupt
    ] |> Enum.filter(&File.exists?/1)

    if paths != [] do
      # El sistema debe sobrevivir aunque todos los archivos fallen
      FileProcessor.run(paths, :parallel, @default_timeout)

      report_path = Path.join(@output_dir, "reporte_global.txt")
      assert File.exists?(report_path)

      # Verificamos que el reporte indique un 0% de éxito si todo falló
      # o al menos que documente los fallos.
      assert File.stat!(report_path).size > 0
    end
  end
end
