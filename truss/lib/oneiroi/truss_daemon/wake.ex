defmodule Oneiroi.TrussDaemon.Wake do
  @moduledoc """
  The wake (truss#5, truss#9, truss#10): the one fixed line,
  `Oneiroi.TrussContract.wake_line/1`, reaches a primary's conversation
  only when it is the right one and idle. No letter's words are ever
  input. A failed check starts nothing and answers with the check that
  failed.

  **Claude Code, with a session key**: typed into its tmux hold
  `oneiroi-<slug>-claude-code`. The checks run in order:

  1. the target: the tmux session exists (else `no_session`); its pane's
     process is (or descends from) the pid the launcher wrote, and
     `<runtime>.session`'s key is the wake's (else `wrong_target`);
  2. local idle: no open-turn marker (else `busy`);
  3. nobody typing: no input in the pane's window and no attached
     client's activity for the typing window, 10 s (else `typing`).

  Then the wake file `claude-code/wake/<session_id>` (`0600`, the nonce
  the turn-start hook reads and deletes) is written, and only then is
  the line loaded into a buffer of its own, pasted bracketed and
  entered a second later: `typed`.

  **Codex, with a session key** (truss#9): never typed. The daemon
  speaks JSON-RPC to the app server Codex runs under its home
  (`AppServer`, the control socket under `~/.codex-<slug>-code`):
  `initialize`, `thread/loaded/list`, the thread id from the local session
  file matching the bound key, `thread/read` for its status, no open-turn marker; then
  the wake file `codex/wake/<thread id>`, `thread/resume` and
  `turn/start` whose only input is the line: `typed`. An unreachable or
  silent socket, an answer the driver does not recognise, or no loaded threads:
  `no_session`; a missing or mismatched binding or an absent bound thread
  while other threads are loaded: `wrong_target`; the thread not idle or a turn open: `busy`.
  The typing check does not apply: nothing is typed, and a half-typed
  draft survives. It never falls back to tmux or to typing.

  **No session key** (truss#10, the started path): any failure answers
  `no_session`, never `wrong_target`.

  - Claude Code: its tmux hold running already answers `busy` and starts
    nothing. Otherwise a fresh session id is chosen, the wake file is
    written for it, and the kit's launcher starts the conversation
    detached with `--session-id <id> --wake <letter>` (the launcher gives
    the line as its first prompt; nothing is typed). `started` once
    `claude-code.session` names that id (60 s at most); else the wake
    file is removed and the answer is `no_session`.
  - Codex: `busy` only when `codex.pid` names a live process running
    `codex`, the record the kit's launcher reads to refuse a second
    `oneiroi-codex`; that conversation's own opening settles the
    bindings. A thread loaded in the app server with no such process (one
    lingering idle after its conversation ended) is nothing running.
    Otherwise, through the app server, `thread/start` in the coder's
    folder, the wake file for the new thread, and `turn/start` with the
    line: `started`; only while `Env`'s `codex_start` is on (see `Env`).

  Every wake file written is removed again when the wake then fails.
  """

  require Logger

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussDaemon
  alias Oneiroi.TrussDaemon.{Coders, Paths}

  defmodule Env do
    @moduledoc """
    What a wake runs against: the base directory and the injected side
    effects. `home` is where the Codex homes live (the user's home when
    nil).

    `codex_start` is the switch for Codex's start with no session key
    (truss#10). Observed working on Codex 0.177.4 under WSL2
    (2026-12-14, task #177's U11, with no terminal attached): a managed
    app-server daemon started for a fresh `CODEX_HOME` without the TUI
    (`codex app-server daemon start`) and made the control socket;
    `thread/start` with nothing loaded answered the new thread `idle`,
    it showed in `thread/loaded/list` from another connection;
    `turn/start` on it fired the
    SessionStart and UserPromptSubmit hooks with `session_id` = the
    thread id. Not observed: the model's reply (no sign-in there) and a
    TUI opened later attaching to that thread. Set it false and the
    Codex start answers `no_session` without trying.
    """
    @enforce_keys [:base]
    defstruct base: nil,
              home: nil,
              tmux: {Oneiroi.TrussDaemon.Tmux.System, []},
              app_server: {Oneiroi.TrussDaemon.AppServer.Socket, []},
              proc: Oneiroi.TrussDaemon.ProcTree.OS,
              launcher: Oneiroi.TrussDaemon.Launcher.System,
              launcher_dir: nil,
              codex_start: true,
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
  def run(%{session_key: nil} = wake, %Env{} = env) do
    case finish(wake, start(wake, env)) do
      outcome when outcome in ["started", "busy"] -> outcome
      _failed -> "no_session"
    end
  end

  def run(%{runtime: "codex"} = wake, %Env{} = env), do: finish(wake, codex_wake(wake, env))
  def run(wake, %Env{} = env), do: finish(wake, type_into_running(wake, env))

  defp start(%{runtime: "codex"} = wake, env), do: codex_start(wake, env)
  defp start(wake, env), do: launch_detached(wake, env)

  defp finish(_wake, outcome) when is_binary(outcome), do: outcome

  defp finish(wake, {:fail, outcome, why}) do
    Logger.info("truss wake #{wake.wake_id}: #{outcome} (#{why})")
    outcome
  end

  # -- Claude Code: typed into the running conversation -------------------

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
    end
  end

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

  # The line is loaded into a buffer of its own from standard input,
  # pasted bracketed, and Enter sent as its own command a pause later.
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
        remove_wake_file(env, wake, session_id)
        {:fail, "no_session", "tmux refused the line for #{session}"}
    end
  end

  defp tmux(%Env{tmux: {module, opts}}, args, stdin), do: module.run(opts, args, stdin)

  defp pane(session), do: "=" <> session <> ":"

  # -- Claude Code: started detached --------------------------------------

  defp launch_detached(wake, env) do
    session = Paths.tmux_session(wake.slug, wake.runtime)
    session_id = TrussDaemon.uuid()

    with :ok <- not_running(env, session),
         :ok <- write_wake_file(env, wake, session_id),
         :ok <- launch(env, wake, session_id),
         :ok <- await_session(env, wake, session_id) do
      "started"
    end
  end

  defp not_running(env, session) do
    case tmux(env, ["has-session", "-t", "=" <> session], nil) do
      {_out, 0} -> {:fail, "busy", "#{session} is running already"}
      _other -> :ok
    end
  end

  defp launch(env, wake, session_id) do
    case env.launcher.launch(env.launcher_dir, wake.slug, wake.runtime, session_id, wake.letter) do
      :ok ->
        :ok

      {:error, reason} ->
        remove_wake_file(env, wake, session_id)
        {:fail, "no_session", reason}
    end
  end

  defp await_session(env, wake, session_id) do
    tries = max(div(env.start_timeout_ms, max(env.start_poll_ms, 1)), 1)
    await_session(env, wake, session_id, tries)
  end

  defp await_session(env, wake, session_id, 0) do
    remove_wake_file(env, wake, session_id)
    {:fail, "no_session", "no session #{session_id} within the start timeout"}
  end

  defp await_session(env, wake, session_id, tries) do
    case Coders.session(env.base, wake.slug, wake.runtime) do
      %{session_id: ^session_id} ->
        :ok

      _other ->
        env.sleep.(env.start_poll_ms)
        await_session(env, wake, session_id, tries - 1)
    end
  end

  # -- Codex: through its app server (truss#9) ----------------------------

  defp codex_wake(wake, env) do
    app_server(env, wake, fn client ->
      with {:ok, loaded, client} <- loaded_threads(env, client),
           {:ok, thread_id, client} <- bound_loaded(env, wake, loaded, client),
           {:ok, _, client} <- thread_idle(env, client, thread_id),
           {:ok, _, client} <- local(locally_idle(env, wake), client),
           {:ok, _, client} <- local(write_wake_file(env, wake, thread_id), client),
           {:ok, _, client} <- resume_and_start_turn(env, client, wake, thread_id) do
        {"typed", client}
      end
    end)
  end

  defp codex_start(wake, env) do
    with :ok <- codex_not_running(env, wake) do
      start_codex_thread(wake, env)
    end
  end

  defp start_codex_thread(wake, env) do
    app_server(env, wake, fn client ->
      with {:ok, _, client} <- codex_start_on(env, client),
           {:ok, folder, client} <- local(coder_folder(env, wake), client),
           {:ok, thread_id, client} <- start_thread(env, client, folder),
           {:ok, _, client} <- local(write_wake_file(env, wake, thread_id), client),
           {:ok, _, client} <- start_turn(env, client, wake, thread_id) do
        {"started", client}
      end
    end)
  end

  # Connects, initializes, runs `steps` and closes, whatever they answer.
  defp app_server(%Env{app_server: {module, opts}} = env, wake, steps) do
    socket = Paths.app_server_socket(Paths.codex_home(env.home || System.user_home!(), wake.slug))

    case module.connect(opts, socket) do
      {:ok, client} ->
        {outcome, client} =
          case initialize(env, client) do
            {:ok, _, client} -> outcome(steps.(client))
            failed -> outcome(failed)
          end

        module.close(client)
        outcome

      {:error, reason} ->
        {:fail, "no_session", "the app server at #{socket} is unreachable (#{inspect(reason)})"}
    end
  end

  defp outcome({outcome, client}) when is_binary(outcome), do: {outcome, client}
  defp outcome({:fail, outcome, why, client}), do: {{:fail, outcome, why}, client}

  defp initialize(env, client) do
    params = %{"clientInfo" => %{"name" => "oneiroi-truss", "version" => TrussDaemon.version()}}

    case rpc(env, client, "initialize", params) do
      {:ok, %{}, client} ->
        case notify(env, client, "initialized") do
          {:ok, client} -> {:ok, nil, client}
          {:error, reason, client} -> unrecognised(client, "initialized", reason)
        end

      {:ok, other, client} ->
        unrecognised(client, "initialize", other)

      failed ->
        failed
    end
  end

  defp loaded_threads(env, client, cursor \\ nil, acc \\ []) do
    case rpc(env, client, "thread/loaded/list", %{"cursor" => cursor}) do
      {:ok, %{"data" => ids} = page, client} when is_list(ids) ->
        cond do
          not Enum.all?(ids, &is_binary/1) ->
            unrecognised(client, "thread/loaded/list", page)

          is_binary(page["nextCursor"]) and page["nextCursor"] != cursor ->
            loaded_threads(env, client, page["nextCursor"], acc ++ ids)

          true ->
            {:ok, acc ++ ids, client}
        end

      {:ok, other, client} ->
        unrecognised(client, "thread/loaded/list", other)

      failed ->
        failed
    end
  end

  defp bound_loaded(_env, _wake, [], client),
    do: {:fail, "no_session", "no thread is loaded", client}

  defp bound_loaded(env, wake, loaded, client) do
    with {:ok, %{session_id: thread_id}, client} <- local(runs_bound_session(env, wake), client) do
      if thread_id in loaded do
        {:ok, thread_id, client}
      else
        {:fail, "wrong_target", "the bound thread is not among the loaded", client}
      end
    end
  end

  # A Codex conversation runs only where the launcher's pid file names a
  # live `codex` process (the kit's own check); a thread the app server
  # still holds loaded counts for nothing without one.
  defp codex_not_running(env, wake) do
    pid = Coders.launcher_pid(env.base, wake.slug, "codex")

    if is_integer(pid) and env.proc.alive?(pid) and codex_command?(env.proc.command(pid)),
      do: {:fail, "busy", "codex.pid names a live codex, pid #{pid}"},
      else: :ok
  end

  defp codex_command?(command) when is_binary(command), do: String.contains?(command, "codex")
  defp codex_command?(_command), do: false

  defp codex_start_on(%Env{codex_start: true}, client), do: {:ok, nil, client}

  defp codex_start_on(_env, client),
    do: {:fail, "no_session", "Codex's start with no key is off", client}

  defp thread_idle(env, client, thread_id) do
    params = %{"threadId" => thread_id, "includeTurns" => false}

    case rpc(env, client, "thread/read", params) do
      {:ok, %{"thread" => %{"id" => ^thread_id, "status" => %{"type" => "idle"}}}, client} ->
        {:ok, nil, client}

      {:ok, %{"thread" => %{"id" => ^thread_id, "status" => %{"type" => "active"}}}, client} ->
        {:fail, "busy", "Codex reads the thread active", client}

      {:ok, other, client} ->
        unrecognised(client, "thread/read", other)

      failed ->
        failed
    end
  end

  defp coder_folder(env, wake) do
    with {:ok, raw} <- File.read(Paths.coder_file(env.base, wake.slug)),
         {:ok, %{"folder" => folder}} when is_binary(folder) and folder != "" <- JSON.decode(raw),
         true <- File.dir?(folder) do
      {:ok, folder}
    else
      _ -> {:fail, "no_session", "coder.json names no folder of #{wake.slug}'s here"}
    end
  end

  defp start_thread(env, client, folder) do
    case rpc(env, client, "thread/start", %{"cwd" => folder}) do
      {:ok, %{"thread" => %{"id" => id}}, client} when is_binary(id) ->
        if Coders.safe_name?(id),
          do: {:ok, id, client},
          else: unrecognised(client, "thread/start", id)

      {:ok, other, client} ->
        unrecognised(client, "thread/start", other)

      failed ->
        failed
    end
  end

  defp resume_and_start_turn(env, client, wake, thread_id) do
    params = %{"threadId" => thread_id, "excludeTurns" => true}

    case rpc(env, client, "thread/resume", params) do
      {:ok, %{"thread" => %{"id" => ^thread_id}}, client} ->
        start_turn(env, client, wake, thread_id)

      {:ok, other, client} ->
        remove_wake_file(env, wake, thread_id)
        unrecognised(client, "thread/resume", other)

      {:fail, outcome, why, client} ->
        remove_wake_file(env, wake, thread_id)
        {:fail, outcome, why, client}
    end
  end

  defp start_turn(env, client, wake, thread_id) do
    input = [%{"type" => "text", "text" => TrussContract.wake_line(wake.letter)}]

    case rpc(env, client, "turn/start", %{"threadId" => thread_id, "input" => input}) do
      {:ok, %{"turn" => %{"id" => id}}, client} when is_binary(id) ->
        {:ok, nil, client}

      {:ok, other, client} ->
        remove_wake_file(env, wake, thread_id)
        unrecognised(client, "turn/start", other)

      {:fail, outcome, why, client} ->
        remove_wake_file(env, wake, thread_id)
        {:fail, outcome, why, client}
    end
  end

  # A request; an error, a timeout or a broken socket is `no_session`.
  defp rpc(%Env{app_server: {module, _opts}}, client, method, params) do
    case module.request(client, method, params) do
      {:ok, result, client} ->
        {:ok, result, client}

      {:error, reason, client} ->
        {:fail, "no_session", "#{method} failed (#{inspect(reason, limit: 5)})", client}
    end
  end

  defp notify(%Env{app_server: {module, _opts}}, client, method),
    do: module.notify(client, method, %{})

  defp unrecognised(client, method, answer) do
    {:fail, "no_session",
     "#{method} answered what the driver does not recognise: #{inspect(answer, limit: 5)}",
     client}
  end

  defp local(:ok, client), do: {:ok, nil, client}
  defp local({:ok, value}, client), do: {:ok, value, client}
  defp local({:fail, outcome, why}, client), do: {:fail, outcome, why, client}

  # -- the wake file ------------------------------------------------------

  defp write_wake_file(env, wake, session_id) do
    dir = Paths.wake_dir(env.base, wake.slug, wake.runtime)
    path = Path.join(dir, session_id)
    tmp = Path.join(dir, ".#{wake.wake_id}.tmp")

    body =
      JSON.encode!(%{"wake_id" => wake.wake_id, "letter" => wake.letter, "nonce" => wake.nonce})

    with true <- Coders.safe_name?(session_id) || {:error, :unsafe_name},
         :ok <- File.mkdir_p(dir),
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

  defp remove_wake_file(env, wake, session_id) do
    File.rm(Path.join(Paths.wake_dir(env.base, wake.slug, wake.runtime), session_id))
    :ok
  end
end
