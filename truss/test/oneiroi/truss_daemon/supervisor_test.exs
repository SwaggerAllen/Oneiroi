defmodule Oneiroi.TrussDaemon.SupervisorTest do
  @moduledoc "The daemon wired whole, against a localhost websocket."
  # async: false — the daemon's registry has one name per VM.
  use ExUnit.Case, async: false
  @moduletag :capture_log

  alias Oneiroi.TrussDaemon.{Paths, Supervisor}
  alias Oneiroi.TrussDaemon.Test.Fixture
  alias Oneiroi.TrussDaemon.Test.WebSocketServer.Endpoint

  test "on start: connects with the token, says hello, listens on the local socket" do
    server =
      start_supervised!(
        {Bandit, plug: {Endpoint, self()}, ip: :loopback, port: 0, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    base = Fixture.base()
    config = %{Fixture.config(base) | url: URI.parse("http://localhost:#{port}")}

    start_supervised!(%{
      id: :daemon,
      start: {Supervisor, :start_link, [config, []]},
      type: :supervisor
    })

    assert_receive {:server_up, _socket, "secret-token", ""}, 2_000
    assert_receive {:server_got, frame}, 2_000
    assert %{"type" => "hello", "machine" => "andre-pc"} = JSON.decode!(frame)

    {:ok, socket} =
      :gen_tcp.connect({:local, Paths.socket_file(base)}, 0, [
        :binary,
        active: false,
        packet: :line
      ])

    :ok =
      :gen_tcp.send(
        socket,
        ~s({"type":"delegation_close","delegation_id":"6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d","outcome":"limited"}\n)
      )

    assert {:ok, ~s({"type":"ok"}\n)} = :gen_tcp.recv(socket, 0, 2_000)
  end
end
