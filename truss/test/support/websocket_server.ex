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

defmodule Oneiroi.TrussDaemon.Test.AppServerSocket.Endpoint do
  @moduledoc """
  A stand-in for Codex's app-server control socket: upgrades any path
  to a websocket answering JSON-RPC from a script.
  """
  def init(state), do: state

  def call(conn, state) do
    conn
    |> WebSockAdapter.upgrade(Oneiroi.TrussDaemon.Test.AppServerSocket.Server, state, [])
    |> Plug.Conn.halt()
  end
end

defmodule Oneiroi.TrussDaemon.Test.AppServerSocket.Server do
  @moduledoc """
  Reports every message to the test and answers each request from
  `script.(method, params)`: `{:result, map}`, `{:error, map}` or
  `:silent`. Before each answer it pushes a notification and a request
  of the server's own, as Codex does unasked, which a client skips.
  """
  @behaviour WebSock

  @impl WebSock
  def init({test, script}), do: {:ok, {test, script}}

  @impl WebSock
  def handle_in({text, opcode: :text}, {test, script} = state) do
    message = JSON.decode!(text)
    send(test, {:app_server_got, message})

    case message do
      %{"id" => id, "method" => method} ->
        case script.(method, message["params"]) do
          :silent -> {:ok, state}
          {:result, result} -> {:push, frames(%{"id" => id, "result" => result}), state}
          {:error, error} -> {:push, frames(%{"id" => id, "error" => error}), state}
        end

      _notification ->
        {:ok, state}
    end
  end

  @impl WebSock
  def handle_info(_message, state), do: {:ok, state}

  defp frames(answer) do
    [
      {:text, JSON.encode!(%{"method" => "thread/status/changed", "params" => %{}})},
      {:text, JSON.encode!(%{"id" => 900, "method" => "item/tool/requestUserInput"})},
      {:text, JSON.encode!(answer)}
    ]
  end
end
