defmodule Oneiroi.TrussDaemon.RelayTest do
  @moduledoc "The permission relay and the delegations, over a real local socket."
  use ExUnit.Case, async: true
  @moduletag :capture_log

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussDaemon.{Core, LocalSocket, Paths}
  alias Oneiroi.TrussDaemon.Test.{FakeTransport, Fixture, Platform}

  @nonce "0123456789abcdef0123456789abcdef"
  @other_nonce "ffffffffffffffffffffffffffffffff"

  defmodule GoneProc do
    @moduledoc "A process tree where the peer is gone once its connection ends."
    @behaviour Oneiroi.TrussDaemon.ProcTree
    @impl true
    def descends?(_pid, _ancestor), do: false
    @impl true
    def alive?(_pid), do: false
    @impl true
    def command(_pid), do: nil
  end

  defmodule AliveProc do
    @moduledoc "A process tree where the peer outlives a half-close."
    @behaviour Oneiroi.TrussDaemon.ProcTree
    @impl true
    def descends?(_pid, _ancestor), do: false
    @impl true
    def alive?(_pid), do: true
    @impl true
    def command(_pid), do: nil
  end

  setup context do
    base =
      Fixture.base([
        %{"slug" => "lily", "resident" => "r1", "runtime" => "claude-code"},
        %{"slug" => "lily", "resident" => "r1", "runtime" => "codex"}
      ])

    Fixture.session(base, "lily", "claude-code", "sess-cc", "key-cc")
    Fixture.open_turn(base, "lily", "claude-code", "sess-cc")
    test = self()

    core =
      start_supervised!(
        {Core,
         config: Fixture.config(base),
         transport: {FakeTransport, test},
         watch_ms: nil,
         expiry_ms: Map.get(context, :expiry_ms, 60_000),
         on_revoke: fn -> :ok end}
      )

    path = Paths.socket_file(base)

    start_supervised!(
      {LocalSocket,
       path: path, core: core, proc: Map.get(context, :peer_proc, GoneProc), peer_poll_ms: 20}
    )

    send(core, {:truss_link, :up})
    assert %{"type" => "hello"} = Platform.next()
    {:ok, base: base, core: core, path: path}
  end

  defp connect(path) do
    {:ok, socket} =
      :gen_tcp.connect({:local, path}, 0, [:binary, active: false, packet: :line])

    socket
  end

  defp request(path, map) do
    socket = connect(path)
    :ok = :gen_tcp.send(socket, JSON.encode!(map) <> "\n")
    socket
  end

  defp answer(socket) do
    {:ok, line} = :gen_tcp.recv(socket, 0, 2_000)
    assert {:ok, _message} = TrussContract.decode(String.trim_trailing(line), :to_hook)
    assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    JSON.decode!(line)
  end

  defp call(path, map), do: path |> request(map) |> answer()

  defp primary_ask(overrides \\ %{}) do
    Map.merge(
      %{
        "type" => "ask",
        "request_id" => Platform.id(),
        "nonce" => @nonce,
        "runtime" => "claude-code",
        "tool" => "Bash",
        "summary" => "rm -rf build",
        "subject" => %{"role" => "primary", "session_key" => "key-cc", "turn_id" => "turn-1"}
      },
      overrides
    )
  end

  defp secondary_ask(delegation_id) do
    primary_ask(%{
      "runtime" => "codex",
      "subject" => %{
        "role" => "secondary",
        "delegation_id" => delegation_id,
        "worker_session_id" => nil,
        "worker_turn_id" => nil
      }
    })
  end

  defp open_delegation(path, pid) do
    id = Platform.id()

    assert call(path, %{
             "type" => "delegation_open",
             "delegation_id" => id,
             "slug" => "lily",
             "runtime" => "codex",
             "worktree" => "/tmp/wt",
             "pid" => pid
           }) == %{"type" => "ok"}

    id
  end

  defp permission_answer(request_id, nonce, decision \\ "allow") do
    %{
      "type" => "permission_answer",
      "msg_id" => Platform.id(),
      "request_id" => request_id,
      "nonce" => nonce,
      "decision" => decision,
      "answered_by" => "witness",
      "reason" => "go ahead"
    }
  end

  defp forwarded(ask) do
    request = Platform.next()
    assert request["type"] == "permission_request"
    assert request["request_id"] == ask["request_id"]
    assert request["nonce"] == ask["nonce"]
    assert request["subject"] == ask["subject"]
    request
  end

  defp result_of(request_id) do
    frames = Platform.drain()

    results =
      for %{"type" => "permission_result", "request_id" => ^request_id} = r <- frames, do: r

    assert [result] = results
    result["outcome"]
  end

  defp own_pid, do: String.to_integer(System.pid())

  test "a primary's ask is forwarded with its coder's slug; a matching answer is applied",
       %{core: core, path: path} do
    ask = primary_ask()
    socket = request(path, ask)
    request = forwarded(ask)
    assert request["slug"] == "lily"
    assert request["runtime"] == "claude-code"

    Platform.deliver(core, permission_answer(ask["request_id"], @nonce))

    assert answer(socket) == %{
             "type" => "decision",
             "request_id" => ask["request_id"],
             "decision" => "allow",
             "reason" => "go ahead"
           }

    assert result_of(ask["request_id"]) == "applied"
  end

  test "an answer with another nonce is nonce_mismatch and the hook keeps waiting",
       %{core: core, path: path} do
    ask = primary_ask()
    socket = request(path, ask)
    forwarded(ask)

    Platform.deliver(core, permission_answer(ask["request_id"], @other_nonce))
    assert result_of(ask["request_id"]) == "nonce_mismatch"
    assert {:error, :timeout} = :gen_tcp.recv(socket, 0, 100)

    Platform.deliver(core, permission_answer(ask["request_id"], @nonce, "deny"))
    assert %{"decision" => "deny"} = answer(socket)
    assert result_of(ask["request_id"]) == "applied"
  end

  test "an answer once applied is no_such_request the second time (a new msg_id)",
       %{core: core, path: path} do
    ask = primary_ask()
    socket = request(path, ask)
    forwarded(ask)
    Platform.deliver(core, permission_answer(ask["request_id"], @nonce))
    answer(socket)
    assert result_of(ask["request_id"]) == "applied"
    Platform.deliver(core, permission_answer(ask["request_id"], @nonce))
    assert result_of(ask["request_id"]) == "no_such_request"
  end

  @tag expiry_ms: 100
  test "no answer in time: the hook is denied naming the expiry, and expired reported",
       %{path: path} do
    ask = primary_ask()
    socket = request(path, ask)
    forwarded(ask)

    assert %{"decision" => "deny", "reason" => "no answer within 10 minutes; denied"} =
             answer(socket)

    assert result_of(ask["request_id"]) == "expired"
  end

  test "a primary ask for a session no coder here runs is denied at once, nothing forwarded",
       %{path: path} do
    ask =
      primary_ask(%{
        "subject" => %{"role" => "primary", "session_key" => "nope", "turn_id" => "t"}
      })

    assert %{"decision" => "deny", "reason" => reason} = call(path, ask)
    assert reason =~ "no claude-code coder"
    assert Platform.drain() == []
  end

  test "a secondary's ask from a descendant of its delegation's process is forwarded",
       %{path: path} do
    delegation = open_delegation(path, own_pid())
    ask = secondary_ask(delegation)
    _socket = request(path, ask)
    request = forwarded(ask)
    assert request["slug"] == "lily"
    assert request["runtime"] == "codex"
  end

  test "a secondary's ask from a process outside its delegation is denied at once",
       %{path: path} do
    port = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["30"])
    {:os_pid, unrelated} = Port.info(port, :os_pid)
    delegation = open_delegation(path, unrelated)

    assert %{"decision" => "deny", "reason" => reason} = call(path, secondary_ask(delegation))
    assert reason =~ "does not descend"
    assert Platform.drain() == []
    Port.close(port)
  end

  test "a secondary's ask for a delegation not open is denied at once", %{path: path} do
    assert %{"decision" => "deny", "reason" => reason} = call(path, secondary_ask(Platform.id()))
    assert reason =~ "not open"
    assert Platform.drain() == []
  end

  test "a delegation closing with a request waiting: the hook denied, abandoned reported",
       %{path: path, core: core} do
    delegation = open_delegation(path, own_pid())
    ask = secondary_ask(delegation)
    socket = request(path, ask)
    forwarded(ask)

    # The hello after a reconnect lists the delegation with the prompt it waits on.
    send(core, {:truss_link, :up})
    hello = Enum.find(Platform.drain(), &(&1["type"] == "hello"))

    assert hello["delegations"] == [
             %{"delegation_id" => delegation, "waiting" => [ask["request_id"]]}
           ]

    assert call(path, %{
             "type" => "delegation_close",
             "delegation_id" => delegation,
             "outcome" => "done"
           }) ==
             %{"type" => "ok"}

    assert %{"decision" => "deny", "reason" => "the delegated run ended"} = answer(socket)
    assert result_of(ask["request_id"]) == "abandoned"
  end

  test "tool_done closes the oldest waiting primary request of that session and tool",
       %{path: path} do
    first = primary_ask()
    s1 = request(path, first)
    forwarded(first)
    second = primary_ask()
    s2 = request(path, second)
    forwarded(second)

    assert call(path, %{"type" => "tool_done", "session_key" => "key-cc", "tool" => "Bash"}) ==
             %{"type" => "ok"}

    assert %{"decision" => "deny", "reason" => "answered at the machine"} = answer(s1)
    assert result_of(first["request_id"]) == "answered_at_machine"
    assert {:error, :timeout} = :gen_tcp.recv(s2, 0, 100)
  end

  test "tool_done with an input hash closes only the request asked with that hash",
       %{path: path} do
    [h1, h2] = [String.duplicate("a1", 32), String.duplicate("b2", 32)]
    first = primary_ask(%{"input_hash" => h1})
    s1 = request(path, first)
    forwarded(first)
    second = primary_ask(%{"input_hash" => h2})
    s2 = request(path, second)
    forwarded(second)

    done = %{"type" => "tool_done", "session_key" => "key-cc", "tool" => "Bash"}

    # A hash no request was asked with closes nothing.
    assert call(path, Map.put(done, "input_hash", String.duplicate("c3", 32))) ==
             %{"type" => "ok"}

    assert {:error, :timeout} = :gen_tcp.recv(s1, 0, 100)
    assert {:error, :timeout} = :gen_tcp.recv(s2, 0, 100)

    # The second's hash closes the second, though the first is older.
    assert call(path, Map.put(done, "input_hash", h2)) == %{"type" => "ok"}
    assert %{"decision" => "deny", "reason" => "answered at the machine"} = answer(s2)
    assert result_of(second["request_id"]) == "answered_at_machine"
    assert {:error, :timeout} = :gen_tcp.recv(s1, 0, 100)
  end

  test "tool_done with an input hash closes an older hook's unhashed request", %{path: path} do
    old = primary_ask()
    s1 = request(path, old)
    forwarded(old)

    assert call(path, %{
             "type" => "tool_done",
             "session_key" => "key-cc",
             "tool" => "Bash",
             "input_hash" => String.duplicate("a1", 32)
           }) == %{"type" => "ok"}

    assert %{"decision" => "deny", "reason" => "answered at the machine"} = answer(s1)
    assert result_of(old["request_id"]) == "answered_at_machine"
  end

  test "a primary's hook closing while its session runs: answered_at_machine", %{path: path} do
    ask = primary_ask()
    socket = request(path, ask)
    forwarded(ask)
    :gen_tcp.close(socket)
    Process.sleep(150)
    assert result_of(ask["request_id"]) == "answered_at_machine"
  end

  test "a primary's hook closing after its session ended: abandoned", %{path: path, base: base} do
    ask = primary_ask()
    socket = request(path, ask)
    forwarded(ask)
    Fixture.session(base, "lily", "claude-code", "sess-2", "key-2")
    :gen_tcp.close(socket)
    Process.sleep(150)
    assert result_of(ask["request_id"]) == "abandoned"
  end

  test "a secondary's hook closing: abandoned", %{path: path} do
    delegation = open_delegation(path, own_pid())
    ask = secondary_ask(delegation)
    socket = request(path, ask)
    forwarded(ask)
    :gen_tcp.close(socket)
    Process.sleep(150)
    assert result_of(ask["request_id"]) == "abandoned"
  end

  @tag peer_proc: AliveProc
  test "a hook that half-closes (socat at the end of its input) still gets its answer",
       %{path: path, core: core} do
    ask = primary_ask()
    socket = request(path, ask)
    :ok = :gen_tcp.shutdown(socket, :write)
    forwarded(ask)
    Process.sleep(100)
    Platform.deliver(core, permission_answer(ask["request_id"], @nonce))
    assert %{"decision" => "allow"} = answer(socket)
    assert result_of(ask["request_id"]) == "applied"
  end

  test "a primary request waiting when its turn's marker clears: answered_at_machine",
       %{path: path, core: core, base: base} do
    ask = primary_ask()
    socket = request(path, ask)
    forwarded(ask)
    Fixture.close_turns(base, "lily", "claude-code")
    send(core, :watch)
    assert %{"decision" => "deny"} = answer(socket)
    assert result_of(ask["request_id"]) == "answered_at_machine"
  end

  test "an undecodable line is answered malformed", %{path: path} do
    socket = connect(path)
    :ok = :gen_tcp.send(socket, ~s({"type":"ask"}\n))
    assert %{"type" => "malformed", "reason" => _} = answer(socket)
  end

  test "the socket is 0600 in a 0700 directory", %{path: path} do
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    assert Bitwise.band(File.stat!(Path.dirname(path)).mode, 0o777) == 0o700
  end

  if System.find_executable("socat") do
    @tag peer_proc: Oneiroi.TrussDaemon.ProcTree.OS
    test "through socat, as the kit's hook speaks it: answered, then killed hook noticed",
         %{path: path, core: core} do
      ask = primary_ask()
      line = JSON.encode!(ask)
      port = socat(path, line)
      forwarded(ask)
      Platform.deliver(core, permission_answer(ask["request_id"], @nonce))
      assert_receive {^port, {:data, out}}, 2_000
      assert %{"type" => "decision", "decision" => "allow"} = JSON.decode!(out)
      assert result_of(ask["request_id"]) == "applied"

      ask2 = primary_ask()
      port2 = socat(path, JSON.encode!(ask2))
      forwarded(ask2)
      {:os_pid, os_pid} = Port.info(port2, :os_pid)
      System.cmd("kill", ["-TERM", Integer.to_string(os_pid)])
      Process.sleep(1_300)
      assert result_of(ask2["request_id"]) == "answered_at_machine"
    end

    # The hook's way: the line on socat's input, which then ends (a
    # half-close), socat holding the connection for the answer; `exec`,
    # so killing the hook kills socat and the daemon sees its peer gone.
    defp socat(path, line) do
      script = "exec socat -t 30 - UNIX-CONNECT:\"$1\" <<EOF\n#{line}\nEOF\n"

      Port.open({:spawn_executable, System.find_executable("sh")}, [
        :binary,
        :exit_status,
        args: ["-c", script, "sh", path]
      ])
    end
  end
end
