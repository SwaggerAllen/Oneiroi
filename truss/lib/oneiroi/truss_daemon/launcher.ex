defmodule Oneiroi.TrussDaemon.Launcher do
  @moduledoc """
  Starts a primary that is not running (truss#5, sunna#219's pending
  binding): the kit's `oneiroi-<runtime> <slug> --detached`. A behaviour
  so the started path is tested without the kit.
  """

  @callback launch(dir :: Path.t(), slug :: String.t(), runtime :: String.t()) ::
              :ok | {:error, String.t()}
end

defmodule Oneiroi.TrussDaemon.Launcher.System do
  @moduledoc "Runs the kit's launcher from `dir` (`~/.local/bin` unless configured)."

  @behaviour Oneiroi.TrussDaemon.Launcher

  @impl true
  def launch(dir, slug, runtime) do
    path = Path.join(dir, "oneiroi-" <> runtime)

    case System.cmd(path, [slug, "--detached"], stderr_to_stdout: true) do
      {_out, 0} -> :ok
      {out, status} -> {:error, "#{path} exited #{status}: #{String.slice(out, 0, 200)}"}
    end
  rescue
    _ in ErlangError -> {:error, "#{Path.join(dir, "oneiroi-" <> runtime)} cannot be run"}
  end
end
