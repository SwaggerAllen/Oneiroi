defmodule Oneiroi.TrussDaemon.LocalSocketTest do
  @moduledoc "Delegation registration, over a real local socket."
  use ExUnit.Case, async: true
  @moduletag :capture_log

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussDaemon.{Core, LocalSocket, Paths}
  alias Oneiroi.TrussDaemon.Test.{FakeTransport, Fixture, Platform}

  setup do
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
         on_revoke: fn -> :ok end}
      )

    path = Paths.socket_file(base)

    start_supervised!({LocalSocket, path: path, core: core})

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

  test "delegations open and close without waiting for a decision", %{path: path} do
    id = Platform.id()

    open = %{
      "type" => "delegation_open",
      "delegation_id" => id,
      "slug" => "lily",
      "runtime" => "codex",
      "worktree" => "/tmp/work",
      "pid" => 4242
    }

    close = %{"type" => "delegation_close", "delegation_id" => id, "outcome" => "limited"}

    for update <- [open, close] do
      assert %{"type" => "ok"} = path |> request(update) |> answer()
    end
  end

  test "retired relay requests are rejected immediately", %{path: path} do
    assert %{"type" => "malformed"} = path |> request(%{"type" => "ask"}) |> answer()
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
end
