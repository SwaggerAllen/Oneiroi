defmodule Oneiroi.TrussDaemon.Wake do
  @moduledoc """
  The wake (truss#5): type the one fixed line into a primary's tmux pane,
  and only into the right, idle conversation.

  With a session key, the checks run in order and the first to fail
  answers, typing nothing:

  1. the target: the tmux session `oneiroi-<slug>-<runtime>` exists
     (else `no_session`); its pane's process is (or descends from) the
     pid the launcher wrote, and `<runtime>.session`'s key is the wake's
     (else `wrong_target`);
  2. local idle: no open-turn marker (else `busy`);
  3. nobody typing: no input in the pane's window and no attached
     client's activity for the typing window, 10 s (else `typing`).

  Then the wake file `<runtime>/wake/<session_id>` (`0600`, the nonce the
  turn-start hook reads and deletes) is written, and only then is the
  line typed: `typed`.

  With no session key (sunna#219's pending binding) the kit's launcher
  starts the conversation detached; once a `<runtime>.session` newer
  than the launch appears (60 s at most) the wake file is written for
  it and the line typed: `started`, else `no_session`.

  The driver, the same for Codex and Claude Code (observed for Codex
  0.177.4 under tmux 3.6, contract §12 Q4): the line is loaded into a
  buffer of its own from standard input, pasted bracketed
  (`paste-buffer -p`), and Enter is sent as its own command a second
  later. An Enter sent right after typed or pasted characters is taken by
  Codex's paste-burst detection as a newline; one sent about a second
  later submits. The only text ever typed is
  `Oneiroi.TrussContract.wake_line/1`.
  """

  require Logger

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussDaemon.{Coders, Paths}

  defmodule Env do
    @moduledoc "What a wake runs against: the base directory and the injected side effects."
    @enforce_keys [:base]
    defstruct base: nil,
              tmux: {Oneiroi.TrussDaemon.Tmux.System, []},
              proc: Oneiroi.TrussDaemon.ProcTree.OS,
              launcher: Oneiroi.TrussDaemon.Launcher.System,
              launcher_dir: nil,
              now: &__MODULE__.now/0,
              sleep: &Process.sleep/1,
              typing_window: 10,
              start_timeout_ms: 60_000,
              start_poll_ms: 500,
              submit_pause_ms: 1_000

    @type t :: %__MODULE__{}

    @doc "The wall clock in Unix seconds, tmux's unit for activity."
    @spec now() :: integer()
    def now, do: System.os_time(:second)
  end

  @type outcome :: String.t()

  @doc "Runs one wake and answers its outcome, a `wake_result` word."
  @spec run(TrussContract.Message.Wake.t(), Env.t()) :: outcome()
  def run(%{session_key: nil} = wake, %Env{} = env), do: start(wake, env)
  def run(wake, %Env{} = env), do: type_into_running(wake, env)

  defp type_into_running(wake, env) do
    session = Paths.tmux_session(wake.slug, wake.runtime)

    with :ok <- session_exists(env, session),
         :ok <- runs_launched_process(env, wake, session),
         {:ok, running} <- runs_bound_session(env, wake),
         :ok <- locally_idle(env, wake),
         :ok <- nobody_typing(env, session),
         :ok <- write_wake_file(env, wake, running.session_id),
         :ok <- type(env, wake, session, running.session_id) do
      "typed"
    else
      {:fail, outcome, why} ->
        Logger.info("truss wake #{wake.wake_id}: #{outcome} (#{why})")
        outcome
    end
  end

  defp start(wake, env) do
    session = Paths.tmux_session(wake.slug, wake.runtime)
    before = Coders.session(env.base, wake.slug, wake.runtime)
    launched_at = env.now.()

    with :ok <- launch(env, wake),
         {:ok, running} <- await_session(env, wake, before, launched_at),
         :ok <- write_wake_file(env, wake, running.session_id),
         :ok <- type(env, wake, session, running.session_id) do
      "started"
    else
      {:fail, outcome, why} ->
        Logger.info("truss wake #{wake.wake_id}: #{outcome} (#{why})")
        outcome
    end
  end

  # -- the checks ---------------------------------------------------------

  defp session_exists(env, session) do
    case tmux(env, ["has-session", "-t", "=" <> session], nil) do
      {_out, 0} -> :ok
      _other -> {:fail, "no_session", "no tmux session #{session}"}
    end
  end

  defp runs_launched_process(env, wake, session) do
    launched = Coders.launcher_pid(env.base, wake.slug, wake.runtime)

    with {:ok, pane_pid} <- pane_pid(env, session),
         true <- is_integer(launched) || {:fail, "wrong_target", "no launcher pid file"},
         true <-
           env.proc.descends?(pane_pid, launched) ||
             {:fail, "wrong_target", "pane pid #{pane_pid} is not the launcher's #{launched}"} do
      :ok
    end
  end

  defp pane_pid(env, session) do
    with {out, 0} <- tmux(env, ["display", "-p", "-t", pane(session), ~S(#{pane_pid})], nil),
         {pid, ""} when pid > 0 <- Integer.parse(String.trim(out)) do
      {:ok, pid}
    else
      _ -> {:fail, "wrong_target", "no pane pid for #{session}"}
    end
  end

  defp runs_bound_session(env, wake) do
    case Coders.session(env.base, wake.slug, wake.runtime) do
      %{session_key: key} = running when key == wake.session_key -> {:ok, running}
      nil -> {:fail, "wrong_target", "no session file"}
      _other -> {:fail, "wrong_target", "the running session is not the bound one"}
    end
  end

  defp locally_idle(env, wake) do
    if Coders.idle?(env.base, wake.slug, wake.runtime),
      do: :ok,
      else: {:fail, "busy", "an open-turn marker is present"}
  end

  defp nobody_typing(env, session) do
    last = Enum.max([0 | client_activity(env, session) ++ window_activity(env, session)])
    quiet = env.now.() - last

    if quiet >= env.typing_window,
      do: :ok,
      else: {:fail, "typing", "input #{quiet}s ago"}
  end

  defp client_activity(env, session) do
    case tmux(env, ["list-clients", "-t", "=" <> session, "-F", ~S(#{client_activity})], nil) do
      {out, 0} -> integers(out)
      _other -> []
    end
  end

  defp window_activity(env, session) do
    case tmux(env, ["display", "-p", "-t", pane(session), ~S(#{window_activity})], nil) do
      {out, 0} -> integers(out)
      _other -> []
    end
  end

  defp integers(out) do
    out
    |> String.split()
    |> Enum.flat_map(fn word ->
      case Integer.parse(word) do
        {n, ""} -> [n]
        _ -> []
      end
    end)
  end

  # -- the started path ---------------------------------------------------

  defp launch(env, wake) do
    case env.launcher.launch(env.launcher_dir, wake.slug, wake.runtime) do
      :ok -> :ok
      {:error, reason} -> {:fail, "no_session", reason}
    end
  end

  defp await_session(env, wake, before, launched_at) do
    tries = max(div(env.start_timeout_ms, max(env.start_poll_ms, 1)), 1)
    await_session(env, wake, before, launched_at, tries)
  end

  defp await_session(_env, _wake, _before, _launched_at, 0),
    do: {:fail, "no_session", "no new session file within the start timeout"}

  defp await_session(env, wake, before, launched_at, tries) do
    case fresh_session(env, wake, before, launched_at) do
      {:ok, running} ->
        {:ok, running}

      :none ->
        env.sleep.(env.start_poll_ms)
        await_session(env, wake, before, launched_at, tries - 1)
    end
  end

  defp fresh_session(env, wake, before, launched_at) do
    path = Paths.session_file(env.base, wake.slug, wake.runtime)

    with {:ok, %File.Stat{mtime: mtime}} <- File.stat(path, time: :posix),
         true <- mtime >= launched_at,
         %{session_id: id} = running <- Coders.session(env.base, wake.slug, wake.runtime),
         true <- before == nil or before.session_id != id do
      {:ok, running}
    else
      _ -> :none
    end
  end

  # -- the wake file and the driver ---------------------------------------

  defp write_wake_file(env, wake, session_id) do
    dir = Paths.wake_dir(env.base, wake.slug, wake.runtime)
    path = Path.join(dir, session_id)
    tmp = Path.join(dir, ".#{wake.wake_id}.tmp")

    body =
      JSON.encode!(%{"wake_id" => wake.wake_id, "letter" => wake.letter, "nonce" => wake.nonce})

    with :ok <- File.mkdir_p(dir),
         :ok <- File.write(tmp, ""),
         :ok <- File.chmod(tmp, 0o600),
         :ok <- File.write(tmp, body),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      {:error, reason} ->
        File.rm(tmp)
        {:fail, "wrong_target", "the wake file cannot be written (#{reason})"}
    end
  end

  defp type(env, wake, session, session_id) do
    buffer = "oneiroi-wake-" <> wake.wake_id
    line = TrussContract.wake_line(wake.letter)
    target = pane(session)

    with {_, 0} <- tmux(env, ["load-buffer", "-b", buffer, "-"], line),
         {_, 0} <- tmux(env, ["paste-buffer", "-p", "-d", "-b", buffer, "-t", target], nil),
         :ok <- env.sleep.(env.submit_pause_ms),
         {_, 0} <- tmux(env, ["send-keys", "-t", target, "Enter"], nil) do
      :ok
    else
      _failed ->
        tmux(env, ["delete-buffer", "-b", buffer], nil)
        File.rm(Path.join(Paths.wake_dir(env.base, wake.slug, wake.runtime), session_id))
        {:fail, "no_session", "tmux refused the line for #{session}"}
    end
  end

  defp tmux(%Env{tmux: {module, opts}}, args, stdin), do: module.run(opts, args, stdin)

  defp pane(session), do: "=" <> session <> ":"
end
