defmodule Oneiroi.TrussDaemon.CoreTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussDaemon.{Core, Handled, Paths, Wake}

  alias Oneiroi.TrussDaemon.Test.{
    FakeAppServer,
    FakeProc,
    FakeTmux,
    FakeTransport,
    Fixture,
    Platform
  }

  @nonce "0123456789abcdef0123456789abcdef"
  @coder "coder:0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"

  setup do
    base =
      Fixture.base([
        %{"slug" => "lily", "resident" => "r1", "runtime" => "codex"},
        %{"slug" => "lily", "resident" => "r1", "runtime" => "claude-code"}
      ])

    Fixture.session(base, "lily", "codex", "sess-1", "key-1")
    Fixture.launcher_pid(base, "lily", "codex", 5000)
    Fixture.open_turn(base, "lily", "claude-code", "sess-cc")
    Fixture.session(base, "lily", "claude-code", "sess-cc", "key-cc")
    test = self()

    script = fn
      ["display", "-p", "-t", _, ~S(#{pane_pid})] -> {"5000\n", 0}
      ["display" | _] -> {"0\n", 0}
      _ -> {"", 0}
    end

    wake_env = %Wake.Env{
      base: base,
      home: base,
      tmux: {FakeTmux, %{owner: test, script: script}},
      app_server: {FakeAppServer, %{owner: test, script: &codex/2}},
      proc: FakeProc,
      sleep: fn _ms -> :ok end
    }

    opts = [
      config: Fixture.config(base),
      transport: {FakeTransport, test},
      wake_env: wake_env,
      proc: FakeProc,
      watch_ms: nil,
      on_revoke: fn -> send(test, :revoked) end
    ]

    core = start_supervised!({Core, opts})
    send(core, {:truss_link, :up})
    hello = Platform.next()
    {:ok, base: base, core: core, hello: hello, opts: opts}
  end

  defp wake(overrides \\ %{}) do
    Map.merge(
      %{
        "type" => "wake",
        "msg_id" => Platform.id(),
        "wake_id" => Platform.id(),
        "coder" => @coder,
        "slug" => "lily",
        "runtime" => "codex",
        "session_key" => "key-1",
        "letter" => 3,
        "nonce" => @nonce
      },
      overrides
    )
  end

  # Codex's app server with lily's bound thread `key-1` loaded and idle.
  defp codex(method, params) do
    case method do
      "initialize" -> {:ok, %{}}
      "thread/loaded/list" -> {:ok, %{"data" => ["key-1"], "nextCursor" => nil}}
      "thread/read" -> {:ok, %{"thread" => %{"id" => "key-1", "status" => %{"type" => "idle"}}}}
      "thread/resume" -> {:ok, %{"thread" => %{"id" => params["threadId"]}}}
      "turn/start" -> {:ok, %{"turn" => %{"id" => "turn-1"}}}
    end
  end

  defp flush_tmux do
    receive do
      {:tmux, _args, _stdin} -> flush_tmux()
      {:app_server, _method, _params} -> flush_tmux()
    after
      0 -> :ok
    end
  end

  test "hello on connect: the daemon, and each coder with its session key and idleness",
       %{hello: hello} do
    assert hello["type"] == "hello"
    assert hello["daemon_id"] == Fixture.daemon_id()
    assert hello["machine"] == "andre-pc"
    assert hello["version"] == Oneiroi.TrussDaemon.version()

    assert hello["coders"] == [
             %{"slug" => "lily", "runtime" => "codex", "session_key" => "key-1", "idle" => true},
             %{
               "slug" => "lily",
               "runtime" => "claude-code",
               "session_key" => "key-cc",
               "idle" => false
             }
           ]

    assert hello["delegations"] == []
  end

  test "a wake is acked, typed, and its result kept until acked and re-sent after a reconnect",
       %{core: core, hello: hello} do
    w = wake()
    Platform.deliver(core, w)
    assert %{"type" => "ack", "msg_id" => msg_id, "status" => "ok"} = Platform.next()
    assert msg_id == w["msg_id"]

    result = Platform.next()
    assert %{"type" => "wake_result", "outcome" => "typed"} = result
    assert result["wake_id"] == w["wake_id"]
    assert_received {:app_server, "turn/start", _}

    # Not acked: after a reconnect it is sent again, after a fresh hello.
    send(core, {:truss_link, :down})
    send(core, {:truss_link, :up})
    assert [%{"type" => "hello"} = hello2, %{"type" => "wake_result"} = again] = Platform.drain()
    assert again["msg_id"] == result["msg_id"]
    assert hello2["msg_id"] != hello["msg_id"]

    # Acked: gone from the outbox.
    for m <- [hello2, again] do
      Platform.deliver(core, %{
        "type" => "ack",
        "msg_id" => m["msg_id"],
        "status" => "ok",
        "reason" => nil
      })
    end

    send(core, {:truss_link, :up})
    assert [%{"type" => "hello"}] = Platform.drain()
  end

  test "a repeated msg_id is acked again and given the same reply, never handled twice",
       %{core: core} do
    w = wake()
    Platform.deliver(core, w)
    assert %{"type" => "ack"} = Platform.next()
    first = Platform.next()
    assert first["type"] == "wake_result"
    _ = Platform.drain()
    flush_tmux()

    Platform.deliver(core, w)
    assert [%{"type" => "ack", "msg_id" => ack_id, "status" => "ok"}, repeat] = Platform.drain()
    assert ack_id == w["msg_id"]
    assert repeat == first
    refute_received {:tmux, _, _}
    refute_received {:app_server, _, _}
  end

  test "the handled-once record survives a restart: a repeat after it is not handled again",
       %{core: core, base: base, opts: opts} do
    w = wake()
    Platform.deliver(core, w)
    assert %{"type" => "ack"} = Platform.next()
    first = Platform.next()
    assert first["type"] == "wake_result"
    _ = Platform.drain()
    flush_tmux()

    answer = %{
      "type" => "permission_answer",
      "msg_id" => Platform.id(),
      "request_id" => Platform.id(),
      "nonce" => @nonce,
      "decision" => "allow",
      "answered_by" => "witness",
      "reason" => nil
    }

    Platform.deliver(core, answer)
    assert [%{"type" => "ack"}, %{"outcome" => "no_such_request"} = no_such] = Platform.drain()

    file = Paths.handled_file(base)
    assert %File.Stat{mode: mode} = File.stat!(file)
    assert Bitwise.band(mode, 0o777) == 0o600

    stop_supervised!(Core)
    core = start_supervised!({Core, opts})
    send(core, {:truss_link, :up})
    assert %{"type" => "hello"} = Platform.next()
    _ = Platform.drain()

    for {message, reply} <- [{w, first}, {answer, no_such}] do
      Platform.deliver(core, message)
      assert [%{"type" => "ack", "msg_id" => ack_id, "status" => "ok"}, ^reply] = Platform.drain()
      assert ack_id == message["msg_id"]
    end

    refute_received {:tmux, _, _}
    refute_received {:app_server, _, _}
  end

  test "the handled-once record forgets what is older than the replay window, and loads no pending reply",
       %{base: base} do
    file = Paths.handled_file(base)
    now = System.os_time(:second)
    ttl = TrussContract.replay_ttl_seconds()

    :ok =
      Handled.save(file, %{
        "old" => {now - ttl - 1, "{}"},
        "kept" => {now - ttl + 60, "{\"x\":1}"},
        "running" => {now, :pending}
      })

    assert Handled.load(file, now, ttl) == %{
             "kept" => {now - ttl + 60, "{\"x\":1}"},
             "running" => {now, nil}
           }

    File.write!(file, "not json")
    assert Handled.load(file, now, ttl) == %{}
  end

  test "the handled-once record keeps at most its bound, newest first" do
    max = Handled.max_entries()
    seen = Map.new(1..(max + 5), fn i -> {"id-#{i}", {i, nil}} end)
    bounded = Handled.bound(seen)
    assert map_size(bounded) == max
    refute Map.has_key?(bounded, "id-5")
    assert Map.has_key?(bounded, "id-6")
  end

  test "a frame with no readable msg_id is dropped unanswered", %{core: core} do
    Platform.deliver(core, "not json")
    Platform.deliver(core, %{"type" => "wake"})
    assert Platform.drain() == []
  end

  test "a malformed frame with a msg_id is acked malformed", %{core: core} do
    m = Platform.id()
    Platform.deliver(core, %{"type" => "revoke", "msg_id" => m, "extra" => 1})

    assert [%{"type" => "ack", "msg_id" => ^m, "status" => "malformed", "reason" => reason}] =
             Platform.drain()

    assert reason =~ "extra"
    refute_received :revoked
  end

  test "a malformed wake with a readable wake_id also gets wake_result malformed, once",
       %{core: core} do
    w = wake(%{"letter" => "seven"})
    Platform.deliver(core, w)
    assert [%{"type" => "ack", "status" => "malformed"}, result] = Platform.drain()
    assert %{"type" => "wake_result", "outcome" => "malformed"} = result
    assert result["wake_id"] == w["wake_id"]

    Platform.deliver(core, w)
    assert [%{"type" => "ack", "status" => "malformed"}, ^result] = Platform.drain()
  end

  test "a wake naming no primary of this machine is malformed and types nothing", %{core: core} do
    w = wake(%{"slug" => "scarlett"})
    Platform.deliver(core, w)
    assert [%{"type" => "ack", "status" => "malformed"}, result] = Platform.drain()
    assert result["outcome"] == "malformed"
    refute_received {:tmux, _, _}
    refute_received {:app_server, _, _}
  end

  test "an unknown permission answer is no_such_request", %{core: core} do
    answer = %{
      "type" => "permission_answer",
      "msg_id" => Platform.id(),
      "request_id" => Platform.id(),
      "nonce" => @nonce,
      "decision" => "allow",
      "answered_by" => "witness",
      "reason" => nil
    }

    Platform.deliver(core, answer)

    assert [%{"type" => "ack"}, %{"type" => "permission_result", "outcome" => "no_such_request"}] =
             Platform.drain()
  end

  test "the watch reports a turn opening and closing as state", %{core: core, base: base} do
    Fixture.open_turn(base, "lily", "codex", "sess-1")
    send(core, :watch)

    assert [
             %{
               "type" => "state",
               "slug" => "lily",
               "runtime" => "codex",
               "session_key" => "key-1",
               "idle" => false
             }
           ] =
             Platform.drain()

    Fixture.close_turns(base, "lily", "codex")
    send(core, :watch)
    assert [%{"type" => "state", "idle" => true}] = Platform.drain()
    send(core, :watch)
    assert Platform.drain() == []
  end

  test "revoke: acked, the socket closed, the daemon stopped", %{core: core} do
    m = Platform.id()
    Platform.deliver(core, %{"type" => "revoke", "msg_id" => m})
    assert %{"type" => "ack", "msg_id" => ^m, "status" => "ok"} = Platform.next()
    assert_receive :transport_closed
    assert_receive :revoked
  end

  test "nothing is sent while the link is down; the outbox holds it", %{core: core, base: base} do
    send(core, {:truss_link, :down})
    Fixture.open_turn(base, "lily", "codex", "sess-1")
    send(core, :watch)
    assert Platform.drain() == []
    send(core, {:truss_link, :up})
    assert [%{"type" => "hello"}, %{"type" => "state", "idle" => false}] = Platform.drain()
  end
end
