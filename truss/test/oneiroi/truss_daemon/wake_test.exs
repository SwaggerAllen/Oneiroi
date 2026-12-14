defmodule Oneiroi.TrussDaemon.WakeTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussDaemon.{Paths, Wake}
  alias Oneiroi.TrussDaemon.Test.{FakeLauncher, FakeProc, FakeTmux, Fixture, SilentLauncher}

  @now 1_800_000_000
  @wake_id "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  @nonce "0123456789abcdef0123456789abcdef"
  @target "=oneiroi-lily-codex:"

  setup do
    base = Fixture.base()
    Fixture.session(base, "lily", "codex", "sess-1", "key-1")
    Fixture.launcher_pid(base, "lily", "codex", 5000)
    {:ok, base: base}
  end

  defp wake(session_key \\ "key-1") do
    %Message.Wake{
      msg_id: "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d",
      wake_id: @wake_id,
      coder: "coder:0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      slug: "lily",
      runtime: "codex",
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
      tmux: {FakeTmux, %{owner: owner, script: script}},
      proc: FakeProc,
      launcher: launcher,
      launcher_dir: base,
      now: fn -> @now end,
      sleep: fn ms -> send(owner, {:slept, ms}) && :ok end,
      start_timeout_ms: 50,
      start_poll_ms: 10
    }
  end

  defp tmux_calls do
    receive do
      {:tmux, args, stdin} -> [{args, stdin} | tmux_calls()]
      {:slept, ms} -> [{:slept, ms} | tmux_calls()]
    after
      0 -> []
    end
  end

  defp wake_file(base), do: Path.join(Paths.wake_dir(base, "lily", "codex"), "sess-1")

  test "all checks pass: writes the wake file, then pastes the line and submits after a pause",
       %{base: base} do
    assert Wake.run(wake(), env(base)) == "typed"

    assert {:ok, body} = File.read(wake_file(base))
    assert JSON.decode!(body) == %{"wake_id" => @wake_id, "letter" => 7, "nonce" => @nonce}
    assert File.stat!(wake_file(base)).mode |> Bitwise.band(0o777) == 0o600

    line = TrussContract.wake_line(7)
    buffer = "oneiroi-wake-" <> @wake_id

    assert [
             {["has-session", "-t", "=oneiroi-lily-codex"], nil},
             {["display", "-p", "-t", @target, ~S(#{pane_pid})], nil},
             {["list-clients", "-t", "=oneiroi-lily-codex", "-F", ~S(#{client_activity})], nil},
             {["display", "-p", "-t", @target, ~S(#{window_activity})], nil},
             {["load-buffer", "-b", ^buffer, "-"], ^line},
             {["paste-buffer", "-p", "-d", "-b", ^buffer, "-t", @target], nil},
             {:slept, 1_000},
             {["send-keys", "-t", @target, "Enter"], nil}
           ] = tmux_calls()

    assert line == "Oneiroi: letter #7 waits for this conversation."
  end

  test "the default clock is the wall clock in seconds" do
    assert_in_delta %Wake.Env{base: "b"}.now.(), System.os_time(:second), 2
  end

  test "no tmux session: no_session, nothing typed", %{base: base} do
    env =
      env(base, fn
        ["has-session" | _] -> {"can't find session", 1}
        _ -> nil
      end)

    assert Wake.run(wake(), env) == "no_session"
    refute File.exists?(wake_file(base))
    refute Enum.any?(tmux_calls(), &match?({["paste-buffer" | _], _}, &1))
  end

  test "the pane does not run the launched process: wrong_target", %{base: base} do
    env =
      env(base, fn
        ["display", _, _, _, ~S(#{pane_pid})] -> {"42\n", 0}
        _ -> nil
      end)

    assert Wake.run(wake(), env) == "wrong_target"
    refute File.exists?(wake_file(base))
  end

  test "no launcher pid file: wrong_target", %{base: base} do
    File.rm!(Paths.pid_file(base, "lily", "codex"))
    assert Wake.run(wake(), env(base)) == "wrong_target"
  end

  test "the running session is another: wrong_target", %{base: base} do
    assert Wake.run(wake("key-other"), env(base)) == "wrong_target"
    refute File.exists?(wake_file(base))
  end

  test "a turn is open: busy", %{base: base} do
    Fixture.open_turn(base, "lily", "codex", "sess-1")
    assert Wake.run(wake(), env(base)) == "busy"
    refute File.exists?(wake_file(base))
  end

  test "input in the last 10 seconds: typing", %{base: base} do
    env =
      env(base, fn
        ["list-clients" | _] -> {"#{@now - 3}\n", 0}
        _ -> nil
      end)

    assert Wake.run(wake(), env) == "typing"
    refute File.exists?(wake_file(base))

    env =
      env(base, fn
        ["display", _, _, _, ~S(#{window_activity})] -> {"#{@now - 9}\n", 0}
        _ -> nil
      end)

    assert Wake.run(wake(), env) == "typing"
  end

  test "the checks answer in order: the target before idle before typing", %{base: base} do
    Fixture.open_turn(base, "lily", "codex", "sess-1")

    typing = fn
      ["list-clients" | _] -> {"#{@now}\n", 0}
      _ -> nil
    end

    assert Wake.run(wake("key-other"), env(base, typing)) == "wrong_target"
    assert Wake.run(wake(), env(base, typing)) == "busy"
    Fixture.close_turns(base, "lily", "codex")
    assert Wake.run(wake(), env(base, typing)) == "typing"
  end

  test "tmux refusing the paste removes the wake file", %{base: base} do
    env =
      env(base, fn
        ["paste-buffer" | _] -> {"no", 1}
        _ -> nil
      end)

    assert Wake.run(wake(), env) == "no_session"
    refute File.exists?(wake_file(base))
  end

  test "no session key: starts the conversation, writes its wake file and types: started",
       %{base: base} do
    File.rm!(Paths.session_file(base, "lily", "codex"))
    env = %{env(base) | now: fn -> System.os_time(:second) end}
    assert Wake.run(wake(nil), env) == "started"
    assert File.exists?(Path.join(Paths.wake_dir(base, "lily", "codex"), "sess-new"))
    calls = tmux_calls()

    assert {["load-buffer", "-b", "oneiroi-wake-" <> @wake_id, "-"], TrussContract.wake_line(7)} in calls

    assert {["send-keys", "-t", @target, "Enter"], nil} in calls
  end

  test "no session key and no new session in time: no_session", %{base: base} do
    env = %{env(base, fn _ -> nil end, SilentLauncher) | now: fn -> System.os_time(:second) end}
    assert Wake.run(wake(nil), env) == "no_session"
    refute Enum.any?(tmux_calls(), &match?({["paste-buffer" | _], _}, &1))
  end
end
