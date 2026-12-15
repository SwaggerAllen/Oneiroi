defmodule Oneiroi.TrussDaemon.Launcher do
  @moduledoc """
  Starts a Claude Code primary that is not running, for a wake with no
  session key (truss#10): the kit's
  `oneiroi-claude-code <slug> --detached --session-id <uuid> --wake <letter>`,
  which starts the conversation in its tmux hold with the fixed line as
  its first prompt. Codex has no detached start; its start goes through
  the app server. A behaviour so the started path is tested without the
  kit.
  """

  @callback launch(
              dir :: Path.t(),
              slug :: String.t(),
              runtime :: String.t(),
              session_id :: String.t(),
              letter :: pos_integer()
            ) :: :ok | {:error, String.t()}
end

defmodule Oneiroi.TrussDaemon.Launcher.System do
  @moduledoc "Runs the kit's launcher from `dir` (`~/.local/bin` unless configured)."

  @behaviour Oneiroi.TrussDaemon.Launcher

  @impl true
  def launch(dir, slug, runtime, session_id, letter) when is_integer(letter) and letter > 0 do
    path = Path.join(dir, "oneiroi-" <> runtime)
    args = [slug, "--detached", "--session-id", session_id, "--wake", Integer.to_string(letter)]

    case System.cmd(path, args, stderr_to_stdout: true) do
      {_out, 0} -> :ok
      {out, status} -> {:error, "#{path} exited #{status}: #{String.slice(out, 0, 200)}"}
    end
  rescue
    _ in ErlangError -> {:error, "#{Path.join(dir, "oneiroi-" <> runtime)} cannot be run"}
  end
end
