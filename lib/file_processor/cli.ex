defmodule FileProcessor.CLI do
  @doc """
  Main entry point for the Command Line Interface.
  Handles argument parsing and triggers the core logic.
  """
  def main(args) do
    {mode, timeout, paths} = parse_args(args)

    # Check if there are paths to process
    if paths == [] do
      IO.puts "Error: You must specify at least one path (file or directory)."
      display_help()
      System.halt(1)
    else
      FileProcessor.run(paths, mode, timeout)
    end
  end

  # Case 1: User provides all arguments -> [mode, timeout, path]
  defp parse_args([mode_str, timeout_str | paths])
    when mode_str in ["sequential", "parallel"] do
      case Integer.parse(timeout_str) do
        {timeout, _} -> {String.to_atom(mode_str), timeout, paths}
        # If timeout_str is not a number, treat it as a path and use default timeout
        :error -> {String.to_atom(mode_str), 5000, [timeout_str | paths]}
      end
  end

  # Case 2: User provides mode and path (missing timeout)
  defp parse_args([mode_str | paths])
    when mode_str in ["sequential", "parallel"] do
      {String.to_atom(mode_str), 5000, paths}
  end

  # Case 3: User only provides paths (missing mode and timeout)
  defp parse_args(paths) do
    {:sequential, 5000, paths}
  end

  defp display_help do
    IO.puts """
    Usage:
      ./file_processor <mode> <timeout_ms> <paths...>

    Defaults:
      Mode: parallel
      Timeout: 5000ms
    """
  end
end
