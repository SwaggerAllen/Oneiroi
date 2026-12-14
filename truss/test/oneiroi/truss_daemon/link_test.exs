defmodule Oneiroi.TrussDaemon.LinkTest do
  @moduledoc "The link against a real websocket on localhost (Bandit)."
  use ExUnit.Case, async: true
  @moduletag :capture_log

  alias Oneiroi.TrussDaemon.Link
  alias Oneiroi.TrussDaemon.Test.WebSocketServer.Endpoint

  setup do
    server =
      start_supervised!(
        {Bandit, plug: {Endpoint, self()}, ip: :loopback, port: 0, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    {:ok, port: port}
  end

  test "connects with the token in a header, carries frames both ways, and reconnects",
       %{port: port} do
    link =
      start_supervised!(
        {Link,
         url: URI.parse("http://localhost:#{port}"),
         token: "secret-token",
         owner: self(),
         backoff_base_ms: 10,
         backoff_cap_ms: 50}
      )

    assert_receive {:server_up, socket, "secret-token", ""}, 2_000
    assert_receive {:truss_link, :up}, 2_000

    Link.send_frame(link, ~s({"type":"x"}))
    assert_receive {:server_got, ~s({"type":"x"})}, 2_000

    send(socket, {:push, ~s({"type":"y"})})
    assert_receive {:truss_link, {:frame, ~s({"type":"y"})}}, 2_000

    send(socket, :close)
    assert_receive {:truss_link, :down}, 2_000
    assert_receive {:server_up, _socket2, "secret-token", ""}, 2_000
    assert_receive {:truss_link, :up}, 2_000

    assert :ok = Link.close(link)
  end

  test "backoff doubles to the cap, jittered down by at most half" do
    for attempt <- 0..10 do
      full = min(60_000, 1_000 * Integer.pow(2, attempt))
      delay = Link.backoff(1_000, 60_000, attempt)
      assert delay >= div(full, 2) and delay <= full
    end
  end
end
