defmodule Oneiroi.TrussDaemon.Paths do
  @moduledoc """
  The paths on the witness's machine the kit writes and the daemon reads
  (contract §2.4), under one base directory, `~/.config/oneiroi` unless
  `ONEIROI_CONFIG_HOME` says otherwise.
  """

  @doc "The truss directory: config, token and socket."
  @spec truss_dir(Path.t()) :: Path.t()
  def truss_dir(base), do: Path.join(base, "truss")

  @doc "The daemon's config file."
  @spec config_file(Path.t()) :: Path.t()
  def config_file(base), do: Path.join(truss_dir(base), "config.json")

  @doc "The truss token."
  @spec token_file(Path.t()) :: Path.t()
  def token_file(base), do: Path.join(truss_dir(base), "token")

  @doc "The handled-once record of the platform's messages (truss#4)."
  @spec handled_file(Path.t()) :: Path.t()
  def handled_file(base), do: Path.join(truss_dir(base), "handled.json")

  @doc "The local Unix socket."
  @spec socket_file(Path.t()) :: Path.t()
  def socket_file(base), do: Path.join(truss_dir(base), "sock")

  @doc "A coder's directory."
  @spec coder_dir(Path.t(), String.t()) :: Path.t()
  def coder_dir(base, slug), do: Path.join([base, "coders", slug])

  @doc "The pid the launcher started."
  @spec pid_file(Path.t(), String.t(), String.t()) :: Path.t()
  def pid_file(base, slug, runtime), do: Path.join(coder_dir(base, slug), runtime <> ".pid")

  @doc "The running session, written by the SessionStart hook."
  @spec session_file(Path.t(), String.t(), String.t()) :: Path.t()
  def session_file(base, slug, runtime),
    do: Path.join(coder_dir(base, slug), runtime <> ".session")

  @doc "The open-turn markers' directory."
  @spec open_dir(Path.t(), String.t(), String.t()) :: Path.t()
  def open_dir(base, slug, runtime), do: Path.join([coder_dir(base, slug), runtime, "open"])

  @doc "The wake files' directory."
  @spec wake_dir(Path.t(), String.t(), String.t()) :: Path.t()
  def wake_dir(base, slug, runtime), do: Path.join([coder_dir(base, slug), runtime, "wake"])

  @doc "A coder's settings as the kit's setup wrote them (`folder`, `url`, `resident`)."
  @spec coder_file(Path.t(), String.t()) :: Path.t()
  def coder_file(base, slug), do: Path.join(coder_dir(base, slug), "coder.json")

  @doc "A Codex primary's own home, `~/.codex-<slug>-code` (dioscuri#16), under `home`."
  @spec codex_home(Path.t(), String.t()) :: Path.t()
  def codex_home(home, slug), do: Path.join(home, ".codex-#{slug}-code")

  @doc "The control socket of the app server Codex runs under its home (truss#9)."
  @spec app_server_socket(Path.t()) :: Path.t()
  def app_server_socket(codex_home),
    do: Path.join([codex_home, "app-server-control", "app-server-control.sock"])

  @doc "The tmux session a Claude Code primary runs in."
  @spec tmux_session(String.t(), String.t()) :: String.t()
  def tmux_session(slug, runtime), do: "oneiroi-#{slug}-#{runtime}"
end
