defmodule FileProcessor.CLI do
  @doc """
  Main entry point for the Command Line Interface.
  Handles argument parsing and triggers the core logic or benchmark.
  """
  def main(args) do
    case parse_args(args) do
      {:benchmark, samples, paths} ->
        if paths == [], do: handle_error(), else: FileProcessor.Benchmark.run(paths, samples)

      {mode, timeout, paths} ->
        if paths == [], do: handle_error(), else: FileProcessor.run(paths, mode, timeout)
    end
  end

  # Internal function to handle errors and exit
@spec handle_error() :: no_return()
  defp handle_error do
    IO.puts "Error: You must specify at least one path (file or directory)."
    display_help()
    System.halt(1)
  end

  # Parse benchmark arguments: ./file_processor benchmark <samples> <paths>
  defp parse_args(["benchmark", samples_str | paths]) do
    case Integer.parse(samples_str) do
      {samples, _} -> {:benchmark, samples, paths}
      # If samples_str is not a number, treat it as a path and use 5 samples as default
      :error -> {:benchmark, 5, [samples_str | paths]}
    end
  end

  # Case 1: User provides all arguments -> [mode, timeout, path]
  defp parse_args([mode_str, timeout_str | paths])
    when mode_str in ["sequential", "parallel"] do
      case Integer.parse(timeout_str) do
        {timeout, _} -> {String.to_atom(mode_str), timeout, paths}
        :error -> {String.to_atom(mode_str), 5000, [timeout_str | paths]}
      end
  end

  # Case 2: User provides mode and path
  defp parse_args([mode_str | paths])
    when mode_str in ["sequential", "parallel"] do
      {String.to_atom(mode_str), 5000, paths}
  end

  # Case 3: Default behavior
  defp parse_args(paths) do
    {:sequential, 5000, paths}
  end

  defp display_help do
    IO.puts """
    Usage:
      ./file_processor benchmark [samples] <paths...>
      ./file_processor <mode> <timeout_ms> <paths...>

    Examples:
      ./file_processor benchmark 10 data/bulk
      ./file_processor parallel 2000 data/sales.csv
    """
  end
end
