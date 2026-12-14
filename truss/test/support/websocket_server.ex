defmodule Oneiroi.TrussDaemon.Test.WebSocketServer.Endpoint do
  @moduledoc "Upgrades /truss/websocket, handing the token header to the socket."
  def init(test), do: test

  def call(%Plug.Conn{request_path: "/truss/websocket"} = conn, test) do
    token = conn |> Plug.Conn.get_req_header("x-oneiroi-truss-token") |> List.first()
    state = {test, token, conn.query_string}

    conn
    |> WebSockAdapter.upgrade(Oneiroi.TrussDaemon.Test.WebSocketServer.Server, state, [])
    |> Plug.Conn.halt()
  end

  def call(conn, _test), do: Plug.Conn.send_resp(conn, 404, "")
end

defmodule Oneiroi.TrussDaemon.Test.WebSocketServer.Server do
  @moduledoc "Reports the token header and every frame; pushes and closes on request."
  @behaviour WebSock

  @impl WebSock
  def init({test, token, query}) do
    send(test, {:server_up, self(), token, query})
    {:ok, test}
  end

  @impl WebSock
  def handle_in({text, opcode: :text}, test) do
    send(test, {:server_got, text})
    {:ok, test}
  end

  @impl WebSock
  def handle_info({:push, text}, test), do: {:push, {:text, text}, test}
  def handle_info(:close, test), do: {:stop, :normal, test}
end
