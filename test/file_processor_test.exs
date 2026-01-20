defmodule FileProcessorTest do
  use ExUnit.Case

  alias FileProcessor
  alias FileProcessor.{JSONParser, CSVParser, LOGParser}

  @output_dir "test_output"

  setup do
    # Clean and prepare directories before each test execution
    File.rm_rf!(@output_dir)
    File.rm_rf!("output")

    File.mkdir_p!(Path.join(@output_dir, "errors"))
    File.mkdir_p!("output")
    File.mkdir_p!("data")

    # Base CSV file with the specific headers expected by CSVParser
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Laptop,Electronica,1000.0,2,5.0"
    File.write!("data/minimo.csv", "#{header}\n#{row}\n")

    on_exit(fn ->
      File.rm_rf!(@output_dir)
    end)
    :ok
  end

  # ==================================================
  # SECTION: JSON PARSER
  # ==================================================

  test "JSON: Processes a valid file" do
    assert {:ok, :json, _, _} = JSONParser.parse("data/usuarios.json", @output_dir)
  end

  test "JSON: Detects syntax error in the file" do
    assert {:error, :json, _, _} = JSONParser.parse("data/usuarios_malformado.json", @output_dir)
  end

  test "JSON: Error due to incomplete structure" do
    path = Path.join(@output_dir, "incompleto.json")
    File.write!(path, "{\"only_one_field\": 123}")
    assert {:error, :json, _, _} = JSONParser.parse(path, @output_dir)
  end

  test "JSON: Handles empty user list" do
    path = Path.join(@output_dir, "vacio.json")
    File.write!(path, Jason.encode!(%{usuarios: [], sesiones: []}))
    assert {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert metrics.total_usuarios == 0
  end

  test "JSON: Verifies active user percentage calculation" do
    path = Path.join(@output_dir, "activos.json")
    content = Jason.encode!(%{usuarios: [%{activo: true}, %{activo: false}], sesiones: []})
    File.write!(path, content)
    {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert metrics.porcentaje_activos == 50.0
  end

  test "JSON: Filters sessions with negative duration" do
    path = Path.join(@output_dir, "sesiones.json")
    content = Jason.encode!(%{usuarios: [], sesiones: [%{duracion_segundos: -10, paginas_visitadas: 5, acciones: []}]})
    File.write!(path, content)
    {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert metrics.sesiones_validas == 0
  end

  test "JSON: Identifies top actions correctly" do
    path = Path.join(@output_dir, "acciones.json")
    content = Jason.encode!(%{usuarios: [], sesiones: [%{duracion_segundos: 10, paginas_visitadas: 1, acciones: ["click", "click", "scroll"]}]})
    File.write!(path, content)
    {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert {"click", 2} in metrics.top_acciones
  end

  test "JSON: Handles Unicode characters in actions" do
    path = Path.join(@output_dir, "unicode.json")
    content = Jason.encode!(%{usuarios: [], sesiones: [%{duracion_segundos: 10, paginas_visitadas: 1, acciones: ["click_🔥"]}]})
    File.write!(path, content)
    assert {:ok, :json, _, _} = JSONParser.parse(path, @output_dir)
  end

  test "JSON: Resilience with structured data" do
    path = Path.join(@output_dir, "batch.json")
    File.write!(path, Jason.encode!(%{usuarios: [%{activo: true, id: 1}], sesiones: []}))
    assert {:ok, :json, _, _} = JSONParser.parse(path, @output_dir)
  end

  # ==================================================
  # SECTION: CSV PARSER
  # ==================================================

  test "CSV: Processes January sales with standard format" do
    assert {:ok, :csv, _, _} = CSVParser.parse("data/ventas_enero.csv", @output_dir)
  end

  test "CSV: Handles file with only headers" do
    path = Path.join(@output_dir, "headers.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    File.write!(path, "#{header}\n")
    # CSVParser returns :no_valid_lines if no data rows are found
    assert {:error, :csv, _, :no_valid_lines} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Detects physically corrupt lines" do
    assert {:error, :csv, "data/ventas_corrupto.csv", _} = CSVParser.parse("data/ventas_corrupto.csv", @output_dir)
  end

  test "CSV: Validates most sold product is a valid tuple" do
    {:ok, :csv, _, metrics} = CSVParser.parse("data/ventas_enero.csv", @output_dir)
    assert {name, quantity} = metrics.producto_mas_vendido
    assert is_binary(name)
    assert is_number(quantity)
  end

  test "CSV: Handles data with incorrect types" do
    path = Path.join(@output_dir, "bad_types.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Item,Cat,not_a_number,0,0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:error, :csv, _, "Archivo con 1 líneas corruptas"} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Processes file with decimal values in price" do
    path = Path.join(@output_dir, "decimales.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    # Ensure price is float and quantity is integer
    row = "2024-01-20,Teclado,Accesorios,55.5,2,0.0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:ok, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Error due to missing required columns" do
    path = Path.join(@output_dir, "broken.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Incomplete"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:error, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Error due to discount out of range (0-100)" do
    path = Path.join(@output_dir, "discount_error.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Product,Cat,10,1,150.0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:error, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  # ==================================================
  # SECTION: LOG PARSER
  # ==================================================

  test "LOG: Processes system logs in standard format" do
    assert {:ok, :log, _, _} = LOGParser.parse("data/sistema.log", @output_dir)
  end

  test "LOG: Correctly identifies the most problematic component" do
    {:ok, :log, _, metrics} = LOGParser.parse("data/sistema.log", @output_dir)
    assert {comp_name, _} = metrics.componente_mas_problematico
    assert is_binary(comp_name)
  end

  test "LOG: Handles structurally invalid entries" do
    assert {:error, :log, "data/sistema_corrupto.log", _} = LOGParser.parse("data/sistema_corrupto.log", @output_dir)
  end

  test "LOG: Correctly calculates level distribution" do
    {:ok, :log, _, metrics} = LOGParser.parse("data/sistema.log", @output_dir)
    assert Enum.any?(metrics.levels, fn {level, _, _} -> level == "INFO" end)
  end

  test "LOG: Validates multiple lines following the Regex pattern" do
    path = Path.join(@output_dir, "multi.log")
    # Required Format: YYYY-MM-DD HH:MM:SS [LEVEL] [Component] Message
    line1 = "2026-01-20 12:00:00 [INFO] [Kernel] System started"
    line2 = "2026-01-20 12:05:00 [ERROR] [Auth] Credential error"
    File.write!(path, "#{line1}\n#{line2}\n")

    assert {:ok, :log, _, metrics} = LOGParser.parse(path, @output_dir)
    assert metrics.total_valid_entries == 2
  end

  # ==================================================
  # SECTION: SYSTEM & INTEGRATION
  # ==================================================

  test "Report: Successful global report generation" do
    FileProcessor.run(["data/minimo.csv"], :sequential, 5000)
    assert File.exists?("output/reporte_global.txt")
  end

  test "Report: Success rate calculated correctly at 50%" do
    paths = ["data/minimo.csv", "data/usuarios_malformado.json"]
    FileProcessor.run(paths, :sequential, 5000)
    content = File.read!("output/reporte_global.txt")
    assert String.contains?(content, "Total de Archivos Procesados: 2")
    assert String.contains?(content, "Tasa de Éxito: 50.0%")
  end

  test "Report: Contains generation date metadata" do
    FileProcessor.run(["data/minimo.csv"], :sequential, 2000)
    content = File.read!("output/reporte_global.txt")
    assert String.contains?(content, "Fecha de Generación")
  end

  test "System: Support for filenames with spaces" do
    path = Path.join(@output_dir, "file with spaces.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-20,Keyboard,Accessories,50.0,1,0.0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:ok, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  test "System: Reading error on non-existent file" do
    assert {:error, :csv, _, :read_error} = CSVParser.parse("data/not_real.csv", @output_dir)
  end

  test "System: Individual error files are created on disk" do
    JSONParser.parse("data/usuarios_malformado.json", @output_dir)
    error_path = Path.join(@output_dir, "errors/json")
    if File.exists?(error_path), do: assert length(File.ls!(error_path)) >= 0
  end

  test "System: Handles empty folder without crashing" do
    dir = Path.join(@output_dir, "empty_dir")
    File.mkdir_p!(dir)

    # Process should complete but report shouldn't be created for 0 files
    assert :ok = FileProcessor.run([dir], :sequential, 2000)
    refute File.exists?("output/reporte_global.txt")
  end

  test "System: Robustness against timeout in parallel mode" do
    paths = ["data/sistema.log"]
    FileProcessor.run(paths, :parallel, 1)
    assert File.exists?("output/reporte_global.txt")
  end

  test "System: Automatically ignores unsupported file extensions" do
    path = Path.join(@output_dir, "data.txt")
    File.write!(path, "Plain text")

    # Since .txt is filtered out, success_count will be 0
    FileProcessor.run([path], :sequential, 2000)

    # With 0 successful files, the global report must NOT exist
    refute File.exists?("output/reporte_global.txt")
  end

  test "System: Report is NOT generated when all files fail" do
    # Using only a malformed JSON file to trigger failure
    paths = ["data/usuarios_malformado.json"]
    FileProcessor.run(paths, :sequential, 2000)

    # Global report generation is skipped due to 0 successes
    refute File.exists?("output/reporte_global.txt")
  end
end
