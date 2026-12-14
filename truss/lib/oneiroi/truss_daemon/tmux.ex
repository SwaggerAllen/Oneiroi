defmodule Oneiroi.TrussDaemon.Tmux do
  @moduledoc """
  How the daemon runs tmux: one command, its arguments, and optionally a
  line on its standard input (`load-buffer -`). A behaviour so the wake
  is tested against a recording fake, never a real tmux; the wake holds
  it as `{module, opts}` and passes `opts` first.
  """

  @callback run(opts :: term(), args :: [String.t()], stdin :: String.t() | nil) ::
              {output :: String.t(), exit_status :: non_neg_integer()}
end

defmodule Oneiroi.TrussDaemon.Tmux.System do
  @moduledoc """
  The real tmux. A command with standard input goes through `sh`, the
  input passed as a positional argument and printed with `printf %s`
  (never interpolated into the script), because a port cannot close its
  write side alone.
  """

  @behaviour Oneiroi.TrussDaemon.Tmux

  @impl true
  def run(_opts, args, nil), do: cmd("tmux", args)

  def run(_opts, args, stdin) when is_binary(stdin) do
    cmd("sh", ["-c", ~s(line="$1"; shift; printf %s "$line" | tmux "$@"), "sh", stdin | args])
  end

  defp cmd(program, args) do
    System.cmd(program, args, stderr_to_stdout: true)
  rescue
    _ in ErlangError -> {"#{program} is not installed", 127}
  end
end
