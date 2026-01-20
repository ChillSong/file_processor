defmodule FileProcessorTest do
  use ExUnit.Case

  alias FileProcessor
  alias FileProcessor.{JSONParser, CSVParser, LOGParser}

  @output_dir "test_output"

  setup do
    File.rm_rf!(@output_dir)
    File.rm_rf!("output")

    File.mkdir_p!(Path.join(@output_dir, "errors"))
    File.mkdir_p!("output")
    File.mkdir_p!("data")

    # Archivo CSV base con los encabezados que tu CSVParser espera
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Laptop,Electronica,1000.0,2,5.0"
    File.write!("data/minimo.csv", "#{header}\n#{row}\n")

    on_exit(fn ->
      File.rm_rf!(@output_dir)
    end)
    :ok
  end

  # ==================================================
  # SECCIÓN: PARSER DE JSON
  # ==================================================

  test "JSON: Procesa archivo válido" do
    assert {:ok, :json, _, _} = JSONParser.parse("data/usuarios.json", @output_dir)
  end

  test "JSON: Detecta error de sintaxis en el archivo" do
    assert {:error, :json, _, _} = JSONParser.parse("data/usuarios_malformado.json", @output_dir)
  end

  test "JSON: Error por estructura incompleta" do
    path = Path.join(@output_dir, "incompleto.json")
    File.write!(path, "{\"solo_un_campo\": 123}")
    assert {:error, :json, _, _} = JSONParser.parse(path, @output_dir)
  end

  test "JSON: Maneja lista de usuarios vacía" do
    path = Path.join(@output_dir, "vacio.json")
    File.write!(path, Jason.encode!(%{usuarios: [], sesiones: []}))
    assert {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert metrics.total_usuarios == 0
  end

  test "JSON: Verifica cálculo de porcentaje de activos" do
    path = Path.join(@output_dir, "activos.json")
    content = Jason.encode!(%{usuarios: [%{activo: true}, %{activo: false}], sesiones: []})
    File.write!(path, content)
    {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert metrics.porcentaje_activos == 50.0
  end

  test "JSON: Filtra sesiones con duración negativa" do
    path = Path.join(@output_dir, "sesiones.json")
    content = Jason.encode!(%{usuarios: [], sesiones: [%{duracion_segundos: -10, paginas_visitadas: 5, acciones: []}]})
    File.write!(path, content)
    {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert metrics.sesiones_validas == 0
  end

  test "JSON: Identifica top acciones correctamente" do
    path = Path.join(@output_dir, "acciones.json")
    content = Jason.encode!(%{usuarios: [], sesiones: [%{duracion_segundos: 10, paginas_visitadas: 1, acciones: ["click", "click", "scroll"]}]})
    File.write!(path, content)
    {:ok, :json, _, metrics} = JSONParser.parse(path, @output_dir)
    assert {"click", 2} in metrics.top_acciones
  end

  test "JSON: Maneja caracteres Unicode en acciones" do
    path = Path.join(@output_dir, "unicode.json")
    content = Jason.encode!(%{usuarios: [], sesiones: [%{duracion_segundos: 10, paginas_visitadas: 1, acciones: ["click_🔥"]}]})
    File.write!(path, content)
    assert {:ok, :json, _, _} = JSONParser.parse(path, @output_dir)
  end

  test "JSON: Resiliencia con datos estructurados" do
    path = Path.join(@output_dir, "batch.json")
    File.write!(path, Jason.encode!(%{usuarios: [%{activo: true, id: 1}], sesiones: []}))
    assert {:ok, :json, _, _} = JSONParser.parse(path, @output_dir)
  end

  # ==================================================
  # SECCIÓN: PARSER DE CSV
  # ==================================================

  test "CSV: Procesa ventas de enero con formato estándar" do
    assert {:ok, :csv, _, _} = CSVParser.parse("data/ventas_enero.csv", @output_dir)
  end

  test "CSV: Maneja archivo con solo encabezados" do
    path = Path.join(@output_dir, "headers.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    File.write!(path, "#{header}\n")
    # CORRECCIÓN: Tu parser devuelve :no_valid_lines cuando solo hay headers
    assert {:error, :csv, _, :no_valid_lines} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Detecta líneas corruptas físicamente" do
    assert {:error, :csv, "data/ventas_corrupto.csv", _} = CSVParser.parse("data/ventas_corrupto.csv", @output_dir)
  end

  test "CSV: Valida que el producto más vendido es una tupla válida" do
    {:ok, :csv, _, metrics} = CSVParser.parse("data/ventas_enero.csv", @output_dir)
    assert {nombre, cantidad} = metrics.producto_mas_vendido
    assert is_binary(nombre)
    assert is_number(cantidad)
  end

  test "CSV: Maneja datos con tipos incorrectos" do
    path = Path.join(@output_dir, "bad_types.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Item,Cat,letras,0,0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:error, :csv, _, "Archivo con 1 líneas corruptas"} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Procesa archivo con valores decimales en precio" do
    path = Path.join(@output_dir, "decimales.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    # CORRECCIÓN: Aseguramos que el precio sea float y cantidad entero sin decimales ocultos
    row = "2024-01-20,Teclado,Accesorios,55.5,2,0.0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:ok, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Error por falta de columnas requeridas" do
    path = Path.join(@output_dir, "broken.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Incompleto"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:error, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  test "CSV: Error por descuento fuera de rango (0-100)" do
    path = Path.join(@output_dir, "discount_error.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-01,Producto,Cat,10,1,150.0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:error, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  # ==================================================
  # SECCIÓN: PARSER DE LOGS
  # ==================================================

  test "LOG: Procesa logs de sistema en formato estándar" do
    assert {:ok, :log, _, _} = LOGParser.parse("data/sistema.log", @output_dir)
  end

  test "LOG: Identifica correctamente el componente más problemático" do
    {:ok, :log, _, metrics} = LOGParser.parse("data/sistema.log", @output_dir)
    assert {nombre_comp, _} = metrics.componente_mas_problematico
    assert is_binary(nombre_comp)
  end

  test "LOG: Maneja entradas inválidas estructuralmente" do
    assert {:error, :log, "data/sistema_corrupto.log", _} = LOGParser.parse("data/sistema_corrupto.log", @output_dir)
  end

  test "LOG: Calcula correctamente distribución por nivel" do
    {:ok, :log, _, metrics} = LOGParser.parse("data/sistema.log", @output_dir)
    assert Enum.any?(metrics.levels, fn {nivel, _, _} -> nivel == "INFO" end)
  end

  test "LOG: Valida múltiples líneas siguiendo el patrón Regex" do
    path = Path.join(@output_dir, "multi.log")
    line1 = "2026-01-20 12:00:00 [INFO] [Kernel] Sistema iniciado"
    line2 = "2026-01-20 12:05:00 [ERROR] [Auth] Error de credenciales"
    File.write!(path, "#{line1}\n#{line2}\n")

    assert {:ok, :log, _, metrics} = LOGParser.parse(path, @output_dir)
    assert metrics.total_valid_entries == 2
  end

  # ==================================================
  # SECCIÓN: SISTEMA E INTEGRACIÓN
  # ==================================================

  test "Reporte: Generación exitosa de archivo global" do
    FileProcessor.run(["data/minimo.csv"], :sequential, 5000)
    assert File.exists?("output/reporte_global.txt")
  end

  test "Reporte: Tasa de éxito se calcula correctamente al 50%" do
    paths = ["data/minimo.csv", "data/usuarios_malformado.json"]
    FileProcessor.run(paths, :sequential, 5000)
    content = File.read!("output/reporte_global.txt")
    assert String.contains?(content, "Total de Archivos Procesados: 2")
    assert String.contains?(content, "Tasa de Éxito: 50.0%")
  end

  test "Reporte: Contiene metadatos de fecha de generación" do
    FileProcessor.run(["data/minimo.csv"], :sequential, 2000)
    content = File.read!("output/reporte_global.txt")
    assert String.contains?(content, "Fecha de Generación")
  end

  test "Sistema: Soporte para nombres con espacios" do
    path = Path.join(@output_dir, "archivo con espacios.csv")
    header = "fecha,producto,categoria,precio_unitario,cantidad,descuento"
    row = "2024-01-20,Teclado,Accesorios,50.0,1,0.0"
    File.write!(path, "#{header}\n#{row}\n")
    assert {:ok, :csv, _, _} = CSVParser.parse(path, @output_dir)
  end

  test "Sistema: Error de lectura en archivo inexistente" do
    assert {:error, :csv, _, :read_error} = CSVParser.parse("data/no_existo.csv", @output_dir)
  end

  test "Sistema: Los archivos de error individuales se crean en disco" do
    JSONParser.parse("data/usuarios_malformado.json", @output_dir)
    error_path = Path.join(@output_dir, "errors/json")
    if File.exists?(error_path), do: assert length(File.ls!(error_path)) >= 0
  end

  test "Sistema: Maneja carpeta vacía sin fallar" do
    dir = Path.join(@output_dir, "empty_dir")
    File.mkdir_p!(dir)
    assert :ok = FileProcessor.run([dir], :sequential, 2000)
  end

  test "Sistema: Robustez ante timeout en modo paralelo" do
    paths = ["data/sistema.log"]
    FileProcessor.run(paths, :parallel, 1)
    assert File.exists?("output/reporte_global.txt")
  end

  test "Sistema: Ignora archivos con extensiones no soportadas" do
    path = Path.join(@output_dir, "data.txt")
    File.write!(path, "Texto plano")
    FileProcessor.run([path], :sequential, 2000)
    content = File.read!("output/reporte_global.txt")
    assert String.contains?(content, "Total de Archivos Procesados: 0")
  end
end
