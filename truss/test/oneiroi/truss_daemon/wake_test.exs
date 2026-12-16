defmodule Oneiroi.TrussDaemon.WakeTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussDaemon.{Paths, Wake}

  alias Oneiroi.TrussDaemon.Test.{
    FailingLauncher,
    FakeAppServer,
    FakeLauncher,
    FakeProc,
    FakeTmux,
    Fixture,
    GoneProc,
    OtherProc,
    SilentLauncher
  }

  @now 1_800_000_000
  @wake_id "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  @nonce "0123456789abcdef0123456789abcdef"
  @target "=oneiroi-lily-claude-code:"
  @line "Oneiroi: letter #7 waits for this conversation."

  setup do
    base = Fixture.base()
    Fixture.session(base, "lily", "claude-code", "sess-1", "key-1")
    Fixture.session(base, "lily", "codex", "thr-1", "key-1")
    Fixture.launcher_pid(base, "lily", "claude-code", 5000)
    {:ok, base: base}
  end

  defp wake(runtime, session_key) do
    %Message.Wake{
      msg_id: "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d",
      wake_id: @wake_id,
      coder: "coder:0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      slug: "lily",
      runtime: runtime,
      session_key: session_key,
      letter: 7,
      nonce: @nonce
    }
  end

  # A tmux where the session exists, its pane runs pid 5001 (a child of
  # the launcher's 5000), and the last input was 60 s ago, unless `over`
  # answers otherwise.
  defp env(base, over \\ fn _args -> nil end, launcher \\ FakeLauncher) do
    owner = self()

    script = fn args ->
      over.(args) ||
        case args do
          ["display", "-p", "-t", _, ~S(#{pane_pid})] -> {"5001\n", 0}
          ["display", "-p", "-t", _, ~S(#{window_activity})] -> {"#{@now - 60}\n", 0}
          ["list-clients" | _] -> {"#{@now - 120}\n", 0}
          _ -> {"", 0}
        end
    end

    %Wake.Env{
      base: base,
      home: base,
      tmux: {FakeTmux, %{owner: owner, script: script}},
      app_server: {FakeAppServer, %{owner: owner, script: codex()}},
      proc: FakeProc,
      launcher: launcher,
      launcher_dir: base,
      now: fn -> @now end,
      sleep: fn ms -> send(owner, {:slept, ms}) && :ok end,
      start_timeout_ms: 50,
      start_poll_ms: 10
    }
  end

  # A Codex app server where `loaded` threads are loaded and idle, every
  # call succeeds, and `over` answers first when it returns non-nil.
  defp codex(loaded \\ ["thr-1"], over \\ fn _method, _params -> nil end) do
    fn method, params ->
      over.(method, params) ||
        case method do
          "initialize" ->
            {:ok, %{"userAgent" => "codex/0.177.4"}}

          "thread/loaded/list" ->
            {:ok, %{"data" => loaded, "nextCursor" => nil}}

          "thread/read" ->
            {:ok, %{"thread" => %{"id" => params["threadId"], "status" => %{"type" => "idle"}}}}

          "thread/resume" ->
            {:ok, %{"thread" => %{"id" => params["threadId"]}}}

          "thread/start" ->
            {:ok, %{"thread" => %{"id" => "thr-new", "status" => %{"type" => "idle"}}}}

          "turn/start" ->
            {:ok, %{"turn" => %{"id" => "turn-1", "status" => "inProgress"}}}
        end
    end
  end

  defp with_codex(env, script, extra \\ %{}),
    do: %{env | app_server: {FakeAppServer, Map.merge(%{owner: self(), script: script}, extra)}}

  defp calls do
    receive do
      {:tmux, args, stdin} -> [{args, stdin} | calls()]
      {:slept, ms} -> [{:slept, ms} | calls()]
      {:app_server, method, params} -> [{:app_server, method, params} | calls()]
    after
      0 -> []
    end
  end

  defp tmux_calls, do: Enum.reject(calls(), &match?({:app_server, _, _}, &1))

  defp app_server_methods(calls),
    do: for({:app_server, method, _} <- calls, is_binary(method), do: method)

  defp wake_file(base, runtime, id), do: Path.join(Paths.wake_dir(base, "lily", runtime), id)

  # -- Claude Code, keyed: typed into its tmux hold -------------------------

  test "Claude Code: all checks pass: writes the wake file, then pastes the line and submits after a pause",
       %{base: base} do
    assert Wake.run(wake("claude-code", "key-1"), env(base)) == "typed"

    path = wake_file(base, "claude-code", "sess-1")
    assert {:ok, body} = File.read(path)
    assert JSON.decode!(body) == %{"wake_id" => @wake_id, "letter" => 7, "nonce" => @nonce}
    assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600

    line = TrussContract.wake_line(7)
    buffer = "oneiroi-wake-" <> @wake_id

    assert [
             {["has-session", "-t", "=oneiroi-lily-claude-code"], nil},
             {["display", "-p", "-t", @target, ~S(#{pane_pid})], nil},
             {["list-clients", "-t", "=oneiroi-lily-claude-code", "-F", ~S(#{client_activity})],
              nil},
             {["display", "-p", "-t", @target, ~S(#{window_activity})], nil},
             {["load-buffer", "-b", ^buffer, "-"], ^line},
             {["paste-buffer", "-p", "-d", "-b", ^buffer, "-t", @target], nil},
             {:slept, 1_000},
             {["send-keys", "-t", @target, "Enter"], nil}
           ] = calls()

    assert line == @line
  end

  test "the default clock is the wall clock in seconds" do
    assert_in_delta %Wake.Env{base: "b"}.now.(), System.os_time(:second), 2
  end

  test "Claude Code: no tmux session: no_session, nothing typed", %{base: base} do
    env =
      env(base, fn
        ["has-session" | _] -> {"can't find session", 1}
        _ -> nil
      end)

    assert Wake.run(wake("claude-code", "key-1"), env) == "no_session"
    refute File.exists?(wake_file(base, "claude-code", "sess-1"))
    refute Enum.any?(tmux_calls(), &match?({["paste-buffer" | _], _}, &1))
  end

  test "Claude Code: the pane does not run the launched process: wrong_target", %{base: base} do
    env =
      env(base, fn
        ["display", _, _, _, ~S(#{pane_pid})] -> {"42\n", 0}
        _ -> nil
      end)

    assert Wake.run(wake("claude-code", "key-1"), env) == "wrong_target"
    refute File.exists?(wake_file(base, "claude-code", "sess-1"))
  end

  test "Claude Code: no launcher pid file: wrong_target", %{base: base} do
    File.rm!(Paths.pid_file(base, "lily", "claude-code"))
    assert Wake.run(wake("claude-code", "key-1"), env(base)) == "wrong_target"
  end

  test "Claude Code: the running session is another: wrong_target", %{base: base} do
    assert Wake.run(wake("claude-code", "key-other"), env(base)) == "wrong_target"
    refute File.exists?(wake_file(base, "claude-code", "sess-1"))
  end

  test "Claude Code: a turn is open: busy", %{base: base} do
    Fixture.open_turn(base, "lily", "claude-code", "sess-1")
    assert Wake.run(wake("claude-code", "key-1"), env(base)) == "busy"
    refute File.exists?(wake_file(base, "claude-code", "sess-1"))
  end

  test "Claude Code: input in the last 10 seconds: typing", %{base: base} do
    env =
      env(base, fn
        ["list-clients" | _] -> {"#{@now - 3}\n", 0}
        _ -> nil
      end)

    assert Wake.run(wake("claude-code", "key-1"), env) == "typing"
    refute File.exists?(wake_file(base, "claude-code", "sess-1"))

    env =
      env(base, fn
        ["display", _, _, _, ~S(#{window_activity})] -> {"#{@now - 9}\n", 0}
        _ -> nil
      end)

    assert Wake.run(wake("claude-code", "key-1"), env) == "typing"
  end

  test "Claude Code: the checks answer in order: the target before idle before typing",
       %{base: base} do
    Fixture.open_turn(base, "lily", "claude-code", "sess-1")

    typing = fn
      ["list-clients" | _] -> {"#{@now}\n", 0}
      _ -> nil
    end

    assert Wake.run(wake("claude-code", "key-other"), env(base, typing)) == "wrong_target"
    assert Wake.run(wake("claude-code", "key-1"), env(base, typing)) == "busy"
    Fixture.close_turns(base, "lily", "claude-code")
    assert Wake.run(wake("claude-code", "key-1"), env(base, typing)) == "typing"
  end

  test "Claude Code: tmux refusing the paste removes the wake file", %{base: base} do
    env =
      env(base, fn
        ["paste-buffer" | _] -> {"no", 1}
        _ -> nil
      end)

    assert Wake.run(wake("claude-code", "key-1"), env) == "no_session"
    refute File.exists?(wake_file(base, "claude-code", "sess-1"))
  end

  # -- Codex, keyed: through the app server (truss#9) ------------------------

  test "Codex: the bound thread loaded and idle: wake file, resume, then a turn whose only input is the line: typed",
       %{base: base} do
    test = self()
    path = wake_file(base, "codex", "thr-1")

    script =
      codex(["other", "thr-1"], fn
        "turn/start", _ -> send(test, {:wake_file_at_turn, File.exists?(path)}) && nil
        _, _ -> nil
      end)

    assert Wake.run(wake("codex", "key-1"), with_codex(env(base), script)) == "typed"
    assert_received {:wake_file_at_turn, true}
    refute File.exists?(wake_file(base, "codex", "key-1"))

    assert JSON.decode!(File.read!(path)) == %{
             "wake_id" => @wake_id,
             "letter" => 7,
             "nonce" => @nonce
           }

    assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600

    calls = calls()

    socket =
      Path.join([base, ".codex-lily-code", "app-server-control", "app-server-control.sock"])

    assert {:app_server, :connect, ^socket} = hd(calls)

    assert app_server_methods(calls) == [
             "initialize",
             "initialized",
             "thread/loaded/list",
             "thread/read",
             "thread/resume",
             "turn/start"
           ]

    assert {:app_server, "thread/read", %{"threadId" => "thr-1", "includeTurns" => false}} in calls

    assert {:app_server, "turn/start",
            %{"threadId" => "thr-1", "input" => [%{"type" => "text", "text" => @line}]}} in calls

    assert List.last(calls) == {:app_server, :close, nil}
    refute Enum.any?(calls, &match?({[_ | _], _}, &1)), "Codex runs no tmux command"
  end

  test "Codex: the socket unreachable: no_session, no tmux, no wake file", %{base: base} do
    env = with_codex(env(base), codex(), %{connect: {:error, :enoent}})
    assert Wake.run(wake("codex", "key-1"), env) == "no_session"
    refute File.exists?(wake_file(base, "codex", "thr-1"))
    assert [{:app_server, :connect, _}] = calls()
  end

  test "Codex: nothing loaded: no_session; threads loaded but not the bound one: wrong_target",
       %{base: base} do
    assert Wake.run(wake("codex", "key-1"), with_codex(env(base), codex([]))) == "no_session"

    assert Wake.run(wake("codex", "key-1"), with_codex(env(base), codex(["other"]))) ==
             "wrong_target"

    refute File.exists?(wake_file(base, "codex", "thr-1"))
    refute "turn/start" in app_server_methods(calls())
  end

  test "Codex: the thread active, or a turn open: busy, no turn started", %{base: base} do
    active =
      codex(["thr-1"], fn
        "thread/read", _ ->
          {:ok, %{"thread" => %{"id" => "thr-1", "status" => %{"type" => "active"}}}}

        _, _ ->
          nil
      end)

    assert Wake.run(wake("codex", "key-1"), with_codex(env(base), active)) == "busy"

    Fixture.open_turn(base, "lily", "codex", "thr-1")
    assert Wake.run(wake("codex", "key-1"), with_codex(env(base), codex())) == "busy"

    refute File.exists?(wake_file(base, "codex", "thr-1"))
    refute "turn/start" in app_server_methods(calls())
  end

  test "Codex: an answer the driver does not recognise: no_session, never a guess",
       %{base: base} do
    for {method, answer} <- [
          {"initialize", {:ok, "hello"}},
          {"thread/loaded/list", {:ok, %{"threads" => ["thr-1"]}}},
          {"thread/read",
           {:ok, %{"thread" => %{"id" => "thr-1", "status" => %{"type" => "systemError"}}}}},
          {"thread/read", {:error, {:rpc, %{"code" => -32_600}}}},
          {"thread/loaded/list", {:error, :timeout}}
        ] do
      script = codex(["thr-1"], fn m, _ -> if m == method, do: answer end)
      assert Wake.run(wake("codex", "key-1"), with_codex(env(base), script)) == "no_session"
    end

    refute File.exists?(wake_file(base, "codex", "thr-1"))
    refute "turn/start" in app_server_methods(calls())
  end

  test "Codex: resume or turn/start failing after the wake file is written removes it",
       %{base: base} do
    for {method, answer} <- [
          {"thread/resume", {:error, {:rpc, %{"code" => -1}}}},
          {"thread/resume", {:ok, %{"thread" => %{"id" => "other"}}}},
          {"turn/start", {:error, :closed}},
          {"turn/start", {:ok, %{"nope" => true}}}
        ] do
      script = codex(["thr-1"], fn m, _ -> if m == method, do: answer end)
      assert Wake.run(wake("codex", "key-1"), with_codex(env(base), script)) == "no_session"
      refute File.exists?(wake_file(base, "codex", "thr-1"))
    end
  end

  test "a loaded native thread with another platform binding is never woken", %{base: base} do
    Fixture.session(base, "lily", "codex", "thr-1", "key-2")
    env = with_codex(env(base), codex(["thr-1", "key-1"]))

    assert Wake.run(wake("codex", "key-1"), env) == "wrong_target"
    refute File.exists?(wake_file(base, "codex", "thr-1"))
    refute File.exists?(wake_file(base, "codex", "key-1"))
    refute "thread/resume" in app_server_methods(calls())
    refute "turn/start" in app_server_methods(calls())
  end

  # -- no session key: the started path (truss#10) -------------------------

  test "Claude Code, no key: the wake file first, then the launcher with --session-id and --wake; started when the session file names it",
       %{base: base} do
    File.rm!(Paths.session_file(base, "lily", "claude-code"))

    env =
      env(base, fn
        ["has-session" | _] -> {"no", 1}
        _ -> nil
      end)

    assert Wake.run(wake("claude-code", nil), env) == "started"
    assert_received {:launched, "lily", "claude-code", session_id, 7, true}

    assert session_id =~
             ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

    assert JSON.decode!(File.read!(wake_file(base, "claude-code", session_id))) == %{
             "wake_id" => @wake_id,
             "letter" => 7,
             "nonce" => @nonce
           }

    calls = calls()
    assert [{["has-session", "-t", "=oneiroi-lily-claude-code"], nil}] = calls
  end

  test "Claude Code, no key: its tmux hold running already: busy, nothing started",
       %{base: base} do
    assert Wake.run(wake("claude-code", nil), env(base)) == "busy"
    refute_received {:launched, _, _, _, _, _}
    refute File.exists?(Paths.wake_dir(base, "lily", "claude-code"))
  end

  test "Claude Code, no key: no session in time, or the launcher failing: no_session, the wake file removed",
       %{base: base} do
    not_running = fn
      ["has-session" | _] -> {"no", 1}
      _ -> nil
    end

    for launcher <- [SilentLauncher, FailingLauncher] do
      assert Wake.run(wake("claude-code", nil), env(base, not_running, launcher)) == "no_session"
      assert_received {:launched, "lily", "claude-code", session_id, 7, _}
      refute File.exists?(wake_file(base, "claude-code", session_id))
    end

    refute Enum.any?(tmux_calls(), &match?({["paste-buffer" | _], _}, &1))
  end

  test "Codex, no key: no live codex: a thread in the coder's folder, its wake file, then the line's turn: started",
       %{base: base} do
    folder = Path.join(base, "work")
    File.mkdir_p!(folder)
    Fixture.coder_folder(base, "lily", folder)
    test = self()
    path = wake_file(base, "codex", "thr-new")

    script =
      codex([], fn
        "turn/start", _ -> send(test, {:wake_file_at_turn, File.exists?(path)}) && nil
        _, _ -> nil
      end)

    assert Wake.run(wake("codex", nil), with_codex(env(base), script)) == "started"
    assert_received {:wake_file_at_turn, true}
    assert File.exists?(path)

    calls = calls()

    assert app_server_methods(calls) == [
             "initialize",
             "initialized",
             "thread/start",
             "turn/start"
           ]

    assert {:app_server, "thread/start", %{"cwd" => folder}} in calls

    assert {:app_server, "turn/start",
            %{"threadId" => "thr-new", "input" => [%{"type" => "text", "text" => @line}]}} in calls

    refute Enum.any?(calls, &match?({[_ | _], _}, &1)), "Codex runs no tmux command"
  end

  test "Codex, no key: codex.pid names a live codex: busy, nothing started, the app server untouched",
       %{base: base} do
    Fixture.coder_folder(base, "lily", base)
    Fixture.launcher_pid(base, "lily", "codex", 6000)
    assert Wake.run(wake("codex", nil), with_codex(env(base), codex(["thr-1"]))) == "busy"
    assert app_server_methods(calls()) == []
    refute File.exists?(wake_file(base, "codex", "thr-new"))
  end

  test "Codex, no key: a lingering idle thread loaded with no live codex.pid: started, a new thread",
       %{base: base} do
    Fixture.coder_folder(base, "lily", base)

    # No pid file at all: the conversation that left the thread loaded
    # ended, and its launcher's record went with it.
    assert Wake.run(wake("codex", nil), with_codex(env(base), codex(["thr-old"]))) == "started"
    assert "thread/start" in app_server_methods(calls())
    assert File.exists?(wake_file(base, "codex", "thr-new"))
    File.rm!(wake_file(base, "codex", "thr-new"))

    # A pid file left behind, its process gone.
    Fixture.launcher_pid(base, "lily", "codex", 6000)
    gone = %{with_codex(env(base), codex(["thr-old"])) | proc: GoneProc}
    assert Wake.run(wake("codex", nil), gone) == "started"
    assert "thread/start" in app_server_methods(calls())
    File.rm!(wake_file(base, "codex", "thr-new"))

    # Its pid reused by a process that is not Codex.
    other = %{with_codex(env(base), codex(["thr-old"])) | proc: OtherProc}
    assert Wake.run(wake("codex", nil), other) == "started"
    assert "thread/start" in app_server_methods(calls())
  end

  test "Codex, no key: unreachable, the start off, no folder, or a failing turn: no_session, never wrong_target",
       %{base: base} do
    unreachable = with_codex(env(base), codex([]), %{connect: {:error, :enoent}})
    assert Wake.run(wake("codex", nil), unreachable) == "no_session"

    off = %{with_codex(env(base), codex([])) | codex_start: false}
    assert Wake.run(wake("codex", nil), off) == "no_session"
    refute "thread/start" in app_server_methods(calls())

    assert Wake.run(wake("codex", nil), with_codex(env(base), codex([]))) == "no_session"
    refute "thread/start" in app_server_methods(calls())

    Fixture.coder_folder(base, "lily", base)
    failing = codex([], fn m, _ -> if m == "turn/start", do: {:error, :closed} end)
    assert Wake.run(wake("codex", nil), with_codex(env(base), failing)) == "no_session"
    refute File.exists?(wake_file(base, "codex", "thr-new"))

    unwritable =
      codex([], fn m, _ -> if m == "thread/start", do: {:ok, %{"thread" => %{"id" => "../x"}}} end)

    assert Wake.run(wake("codex", nil), with_codex(env(base), unwritable)) == "no_session"
  end
end
