defmodule FileProcessor.CLI do
  @doc """
  Main entry point for the Command Line Interface.
  Handles argument parsing and triggers the core logic or benchmark.
  """

  # MAIN ENTRY POINT
  # EXPECTS: A list of strings from the command line (e.g., ["parallel", "5000", "data/"])
  # BEHAVIOR: Routes the execution to the normal 'run' flow or the 'benchmark' tool.
  def main(args) do
    case parse_args(args) do
      {:benchmark, samples, paths} ->
        if paths == [], do: handle_error(), else: FileProcessor.Benchmark.run(paths, samples)

      {mode, timeout, paths} ->
        if paths == [], do: handle_error(), else: FileProcessor.run(paths, mode, timeout)
    end
  end

  # BEHAVIOR: Displays usage instructions and terminates the BEAM VM with status 1.
  @spec handle_error() :: no_return()
  defp handle_error do
    IO.puts "Error: You must specify at least one path (file or directory)."
    display_help()
    System.halt(1)
  end

  # PARSER: BENCHMARK MODE
  # EXPECTS: ["benchmark", "10", "path1", ...]
  # RETURNS: {:benchmark, samples_count, paths_list}
  defp parse_args(["benchmark", samples_str | paths]) do
    case Integer.parse(samples_str) do
      {samples, _} -> {:benchmark, samples, paths}
      # Fallback: if samples_str is not a number, it's treated as a path with default 5 samples
      :error -> {:benchmark, 5, [samples_str | paths]}
    end
  end

  # PARSER: MODE + TIMEOUT + PATHS
  # EXPECTS: ["parallel", "2000", "data/"]
  # RETURNS: {:parallel, 2000, ["data/"]}
  defp parse_args([mode_str, timeout_str | paths])
    when mode_str in ["sequential", "parallel"] do
      case Integer.parse(timeout_str) do
        {timeout, _} -> {String.to_atom(mode_str), timeout, paths}
        :error -> {String.to_atom(mode_str), 5000, [timeout_str | paths]}
      end
  end

  # PARSER: MODE + PATHS (Default timeout)
  # EXPECTS: ["sequential", "data/"]
  # RETURNS: {:sequential, 5000, ["data/"]}
  defp parse_args([mode_str | paths])
    when mode_str in ["sequential", "parallel"] do
      {String.to_atom(mode_str), 5000, paths}
  end

  # PARSER: DEFAULT / ONLY PATHS
  # BEHAVIOR: Assumes sequential mode and 5s timeout if only paths are provided.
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
