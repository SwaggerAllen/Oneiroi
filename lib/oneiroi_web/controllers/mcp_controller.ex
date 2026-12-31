defmodule OneiroiWeb.MCPController do
  @moduledoc """
  Memory tools over MCP (spec §8, interface 1): a streamable-HTTP MCP
  server at `/mcp`, JSON-RPC 2.0 over POST, answering `initialize`,
  `ping`, `tools/list` and `tools/call` with the brain's own tool table,
  for a bearer token naming a resident and the brain role or the
  runner's (brain#155). Coding adapters get the resident's ordinary
  tools (dioscuri#21). Hands roles get no tools in this phase.

  This controller is the transport alone: the JSON-RPC envelope, the
  bearer token, the request's id as the call's identity (brain#225) and
  the run's `x-oneiroi-turn` header (brain#172). Which turn a call lands
  on (kumbukumbu#41), the safe word's brake, the turn check and the run
  are the brain's, one export each for a call and a listing
  (`Oneiroi.Brain.mcp_call/5`, `Oneiroi.Brain.mcp_list/3`). Responses
  are plain JSON rather than an event stream, which the streamable-HTTP
  transport allows for a request that needs no server-initiated messages.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.Brain

  @protocol "2025-06-18"

  plug(:brain_adapter)

  operation(:rpc, false)

  def rpc(conn, %{"jsonrpc" => "2.0", "method" => method} = request) do
    id = Map.get(request, "id")
    params = Map.get(request, "params", %{})

    case {method, id} do
      {"notifications/" <> _, _} -> send_resp(conn, 202, "")
      {_, nil} -> send_resp(conn, 202, "")
      _ -> json(conn, response(id, dispatch(method, params, id, adapter(conn), pinned(conn))))
    end
  end

  def rpc(conn, _params) do
    conn
    |> put_status(400)
    |> json(%{
      jsonrpc: "2.0",
      id: nil,
      error: %{code: -32_600, message: "not a JSON-RPC 2.0 request"}
    })
  end

  # A tool call carries its request's id as the call's own identity
  # (brain#225): a retry of the request sends the same id, each new call
  # its own.
  defp dispatch("tools/call", %{"name" => name} = params, id, adapter, pinned)
       when is_binary(name),
       do: Brain.mcp_call(adapter, name, params, rpc_id(id), pinned)

  defp dispatch(method, params, _id, adapter, pinned), do: handle(method, params, adapter, pinned)

  defp rpc_id(id) when is_binary(id) or is_number(id), do: "rpc:#{id}"
  defp rpc_id(_id), do: nil

  # The answer names the token's adapter (dioscuri#23), so a writing
  # room's setup can refuse a token that is not the room's.
  defp handle("initialize", _params, %AdapterPrincipal{adapter: name}, _pinned) do
    {:ok,
     %{
       protocolVersion: @protocol,
       capabilities: %{tools: %{listChanged: false}},
       serverInfo: %{name: "oneiroi", version: "0.1.0"},
       _meta: %{"oneiroi/adapter" => name}
     }}
  end

  defp handle("ping", _params, _adapter, _pinned), do: {:ok, %{}}

  defp handle("tools/list", params, adapter, pinned) do
    case Brain.mcp_list(adapter, params, pinned) do
      {:ok, tools} -> {:ok, %{tools: tools}}
      {:refused, message} -> {:error, -32_602, message}
    end
  end

  defp handle("tools/call", _params, _adapter, _pinned),
    do: {:error, -32_602, "tools/call needs a name"}

  defp handle(method, _params, _adapter, _pinned), do: {:error, -32_601, "no method " <> method}

  defp response(id, {:ok, result}), do: %{jsonrpc: "2.0", id: id, result: result}

  defp response(id, {:error, code, message}),
    do: %{jsonrpc: "2.0", id: id, error: %{code: code, message: message}}

  # The turn a runner's run is pinned to by its own MCP config's header
  # (brain#172), nil when the call carries none.
  defp pinned(conn), do: conn |> get_req_header("x-oneiroi-turn") |> List.first()

  defp brain_adapter(conn, _opts) do
    case adapter(conn) do
      %AdapterPrincipal{role: role} when role in ["brain", "runner"] ->
        conn

      _other ->
        conn
        |> put_status(401)
        |> json(%{
          jsonrpc: "2.0",
          id: nil,
          error: %{code: -32_001, message: "a brain adapter's bearer token is required"}
        })
        |> halt()
    end
  end
end
