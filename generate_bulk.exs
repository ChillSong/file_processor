# generate_bulk.exs

# Configuration: Source files and destination
source_csv = "data/ventas_enero.csv"
source_json = "data/usuarios.json"
source_log = "data/sistema.log"
source_error_csv = "data/ventas_corrupto.csv"
source_error_json = "data/usuarios_malformado.json"
source_error_log = "data/sistema_corrupto.log"
target_dir = "data/bulk"
count = 1000

# Ensure the directory exists
File.mkdir_p!(target_dir)

IO.puts(">>> Starting file generation in #{target_dir}...")

# Use a range to copy files
Enum.each(1..count, fn i ->
  # Copy CSV
  File.cp!(source_csv, Path.join(target_dir, "test_#{i}.csv"))
  # Copy JSON
  File.cp!(source_json, Path.join(target_dir, "test_#{i}.json"))
  # Copy LOG
  File.cp!(source_log, Path.join(target_dir, "test_#{i}.log"))
  # Copy Error CSV
  File.cp!(source_error_csv, Path.join(target_dir, "error_#{i}.csv"))
  # Copy Error JSON
  File.cp!(source_error_json, Path.join(target_dir, "error_#{i}.json"))
  # Copy Error LOG
  File.cp!(source_error_log, Path.join(target_dir, "error_#{i}.log"))
end)

# Verify results
total = File.ls!(target_dir) |> length()
IO.puts(">>> Success! Total files in bulk folder: #{total}")
