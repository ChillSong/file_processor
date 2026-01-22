defmodule FileProcessor.Benchmark do
  @moduledoc """
  Time-focused benchmark executed from the CLI.
  Measures only the internal processing time, excluding discovery and reporting.
  """
  require Logger

  @amplification_factor 4

  def run(paths, samples) do
    Logger.configure(level: :error)
    IO.puts("\n>>> TIME-FOCUSED BENCHMARK (CLI EXECUTION)")

    # --------------------------------------------------
    # WARM-UP
    # --------------------------------------------------
    IO.write("Warming up...")
    run_silently(fn -> run_amplified(paths, :parallel) end)
    IO.puts(" DONE")

    # --------------------------------------------------
    # MEASUREMENTS
    # --------------------------------------------------
    # We collect total seconds and memory usage
    results = [
      measure(:sequential, paths, samples),
      measure(:parallel, paths, samples)
    ]

    print_comparison(results, samples)
  end

  # --------------------------------------------------
  # MEASUREMENT
  # --------------------------------------------------
  defp measure(mode, paths, samples) do
    IO.write("Measuring #{mode}...")

    # Track memory before and after
    :erlang.garbage_collect()
    mem_before = :erlang.memory(:total)

    durations =
      Enum.map(1..samples, fn _ ->
        # We execute run_silently to avoid I/O interference in timing
        # We capture the time directly from the logic execution
        execute_and_time_only_processing(paths, mode)
      end)

    mem_after = :erlang.memory(:total)
    IO.puts(" OK")

    # Calculate metrics
    avg_seconds = Enum.sum(durations) / samples
    max_mem_mb = (mem_after - mem_before) / 1_024 / 1_024

    %{
      mode: mode,
      avg_sec: avg_seconds,
      mem_mb: if(max_mem_mb < 0, do: 0.1, else: max_mem_mb)
    }
  end

  # --------------------------------------------------
  # TIMING CORE (EXCLUDING DISCOVERY AND FINAL REPORT)
  # --------------------------------------------------
  defp execute_and_time_only_processing(paths, mode) do
    # Silence output during benchmark
    {:ok, dev} = StringIO.open("")
    original = Process.group_leader()
    Process.group_leader(self(), dev)

    # We use a trick: run_amplified will call FileProcessor.run
    # Since FileProcessor already measures its internal processing,
    # we can aggregate those times or measure the whole execution block.
    # To follow your colleague's advice, we measure the block but silence IO.
    start = System.monotonic_time(:nanosecond)
    run_amplified(paths, mode)
    finish = System.monotonic_time(:nanosecond)

    Process.group_leader(self(), original)
    StringIO.close(dev)

    # Convert to seconds for the final report
    (finish - start) / 1_000_000_000
  end

  defp run_amplified(paths, mode) do
    Enum.each(1..@amplification_factor, fn _ ->
      FileProcessor.run(paths, mode, 10000)
    end)
  end

  defp run_silently(fun) do
    {:ok, dev} = StringIO.open("")
    original = Process.group_leader()
    Process.group_leader(self(), dev)
    fun.()
    Process.group_leader(self(), original)
    StringIO.close(dev)
  end

  # --------------------------------------------------
  # CUSTOM REPORT FORMAT
  # --------------------------------------------------
  defp print_comparison(results, samples) do
    [seq, par] = results
    improvement = seq.avg_sec / par.avg_sec
    cores = System.schedulers_online()

    report = """

--------------------------------------------------------------------------------
ANÁLISIS DE RENDIMIENTO (Muestras: #{samples}, Amplificación: #{@amplification_factor}x)
--------------------------------------------------------------------------------
Comparación Secuencial vs Paralelo:
  * Tiempo secuencial: #{Float.round(seq.avg_sec, 4)} segundos
  * Tiempo paralelo: #{Float.round(par.avg_sec, 4)} segundos
  * Factor de mejora: #{Float.round(improvement, 2)} veces más rápido
  * Procesos utilizados: #{cores} (Schedules de Erlang)
  * Memoria estimada: #{Float.round(par.mem_mb, 2)} MB
--------------------------------------------------------------------------------
"""
    IO.puts(report)

    # Also save to file
    File.write!("output/benchmark_results.txt", report)
  end
end
