defmodule Oneiroi.TrussDaemon.AppServer do
  @moduledoc """
  How the daemon speaks to the app server a Codex primary runs under
  its home (truss#9): connect to the control socket, send JSON-RPC
  requests one at a time and a notification, close. A behaviour so the
  wake is tested against a scripted fake; the wake holds it as
  `{module, opts}` and passes `opts` to `connect/2`.

  The client is threaded through every call, so a failed request still
  hands back what `close/1` needs.
  """

  @type client :: term()

  @callback connect(opts :: term(), socket :: Path.t()) :: {:ok, client()} | {:error, term()}

  @callback request(client(), method :: String.t(), params :: map()) ::
              {:ok, result :: term(), client()} | {:error, reason :: term(), client()}

  @callback notify(client(), method :: String.t(), params :: map()) ::
              {:ok, client()} | {:error, reason :: term(), client()}

  @callback close(client()) :: :ok
end

defmodule Oneiroi.TrussDaemon.AppServer.Socket do
  @moduledoc """
  The real client: WebSocket over the Unix control socket (an HTTP
  upgrade on `/`, then one JSON-RPC 2.0 message a text frame), as
  Codex 0.177.4's app server speaks it. Mint in passive mode, since a
  wake runs synchronously in a task of its own.

  The socket path is a symlink into Codex's own runtime directory; the
  link is resolved first, so a long home path cannot push the address
  past the Unix socket's length bound. A response is matched by its
  `id`; notifications and the server's own requests that arrive between
  are skipped. Every request has a deadline, `:timeout_ms` (5 s unless
  `opts` says otherwise): nothing answering in time is an error, never
  a wait.
  """

  @behaviour Oneiroi.TrussDaemon.AppServer

  defstruct [:conn, :ref, :websocket, :timeout, next_id: 1, inbox: []]

  @type t :: %__MODULE__{}

  @impl true
  def connect(opts, socket) do
    timeout = Keyword.get(opts, :timeout_ms, 5_000)
    deadline = deadline(timeout)

    case Mint.HTTP.connect(:http, {:local, resolve(socket)}, 0,
           hostname: "localhost",
           mode: :passive,
           protocols: [:http1],
           transport_opts: [timeout: timeout]
         ) do
      {:ok, conn} -> upgrade(%__MODULE__{conn: conn, timeout: timeout}, deadline)
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def request(%__MODULE__{} = client, method, params) do
    id = client.next_id
    client = %{client | next_id: id + 1}
    message = %{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params}

    case send_text(client, JSON.encode!(message)) do
      {:ok, client} -> await(client, id, deadline(client.timeout))
      {:error, reason, client} -> {:error, reason, client}
    end
  end

  @impl true
  def notify(%__MODULE__{} = client, method, params) do
    send_text(client, JSON.encode!(%{"jsonrpc" => "2.0", "method" => method, "params" => params}))
  end

  @impl true
  def close(%__MODULE__{conn: nil}), do: :ok

  def close(%__MODULE__{conn: conn}) do
    _ = Mint.HTTP.close(conn)
    :ok
  end

  # -- the upgrade ----------------------------------------------------------

  defp resolve(socket) do
    case File.read_link(socket) do
      {:ok, target} -> Path.expand(target, Path.dirname(socket))
      {:error, _} -> socket
    end
  end

  defp upgrade(client, deadline) do
    case Mint.WebSocket.upgrade(:ws, client.conn, "/", []) do
      {:ok, conn, ref} ->
        await_upgrade(%{client | conn: conn, ref: ref}, %{}, deadline)

      {:error, conn, reason} ->
        close(%{client | conn: conn})
        {:error, reason}
    end
  end

  defp await_upgrade(client, upgrade, deadline) do
    case recv(client, deadline) do
      {:ok, client, responses} ->
        upgrade_responses(client, upgrade, responses, deadline)

      {:error, reason, client} ->
        close(client)
        {:error, reason}
    end
  end

  defp upgrade_responses(client, upgrade, [], deadline),
    do: await_upgrade(client, upgrade, deadline)

  defp upgrade_responses(%{ref: ref} = client, upgrade, [response | rest], deadline) do
    case response do
      {:status, ^ref, status} ->
        upgrade_responses(client, Map.put(upgrade, :status, status), rest, deadline)

      {:headers, ^ref, headers} ->
        upgrade_responses(client, Map.put(upgrade, :headers, headers), rest, deadline)

      {:done, ^ref} ->
        upgraded(client, upgrade, rest)

      _other ->
        upgrade_responses(client, upgrade, rest, deadline)
    end
  end

  defp upgraded(client, upgrade, rest) do
    status = Map.get(upgrade, :status)
    headers = Map.get(upgrade, :headers, [])

    case Mint.WebSocket.new(client.conn, client.ref, status, headers, mode: :passive) do
      {:ok, conn, websocket} ->
        case data(%{client | conn: conn, websocket: websocket}, rest) do
          {:ok, client} -> {:ok, client}
          {:error, reason, client} -> close(client) && {:error, reason}
        end

      {:error, conn, reason} ->
        close(%{client | conn: conn})
        {:error, {:upgrade_refused, status, reason}}
    end
  end

  # -- frames ---------------------------------------------------------------

  defp send_text(client, text) do
    with {:ok, websocket, data} <- Mint.WebSocket.encode(client.websocket, {:text, text}),
         client = %{client | websocket: websocket},
         {:ok, conn} <- Mint.WebSocket.stream_request_body(client.conn, client.ref, data) do
      {:ok, %{client | conn: conn}}
    else
      {:error, %Mint.WebSocket{} = websocket, reason} ->
        {:error, reason, %{client | websocket: websocket}}

      {:error, conn, reason} ->
        {:error, reason, %{client | conn: conn}}
    end
  end

  defp await(client, id, deadline) do
    case take(client, id) do
      {:found, answer} ->
        answer

      {:none, client} ->
        with {:ok, client, responses} <- recv(client, deadline),
             {:ok, client} <- data(client, responses) do
          await(client, id, deadline)
        end
    end
  end

  # The answer to `id` among the messages received so far; the rest of
  # the inbox (notifications, the server's requests) is dropped.
  defp take(%{inbox: []} = client, _id), do: {:none, client}

  defp take(%{inbox: [text | inbox]} = client, id) do
    client = %{client | inbox: inbox}

    case JSON.decode(text) do
      {:ok, %{"id" => ^id, "result" => result}} -> {:found, {:ok, result, client}}
      {:ok, %{"id" => ^id, "error" => error}} -> {:found, {:error, {:rpc, error}, client}}
      _other -> take(client, id)
    end
  end

  defp data(client, []), do: {:ok, client}

  defp data(%{ref: ref} = client, [{:data, ref, bytes} | rest]) do
    case Mint.WebSocket.decode(client.websocket, bytes) do
      {:ok, websocket, frames} ->
        case frames(%{client | websocket: websocket}, frames) do
          {:ok, client} -> data(client, rest)
          {:error, reason, client} -> {:error, reason, client}
        end

      {:error, websocket, reason} ->
        {:error, reason, %{client | websocket: websocket}}
    end
  end

  defp data(client, [_other | rest]), do: data(client, rest)

  defp frames(client, []), do: {:ok, client}

  defp frames(client, [{:text, text} | rest]),
    do: frames(%{client | inbox: client.inbox ++ [text]}, rest)

  defp frames(client, [{:ping, payload} | rest]) do
    with {:ok, websocket, bytes} <- Mint.WebSocket.encode(client.websocket, {:pong, payload}),
         {:ok, conn} <- Mint.WebSocket.stream_request_body(client.conn, client.ref, bytes) do
      frames(%{client | websocket: websocket, conn: conn}, rest)
    else
      {:error, %Mint.WebSocket{} = websocket, reason} ->
        {:error, reason, %{client | websocket: websocket}}

      {:error, conn, reason} ->
        {:error, reason, %{client | conn: conn}}
    end
  end

  defp frames(client, [{:close, code, reason} | _rest]),
    do: {:error, {:closed, code, reason}, client}

  defp frames(client, [{:error, reason} | _rest]), do: {:error, reason, client}
  defp frames(client, [_other | rest]), do: frames(client, rest)

  defp recv(client, deadline) do
    case deadline - System.monotonic_time(:millisecond) do
      left when left > 0 ->
        case Mint.WebSocket.recv(client.conn, 0, left) do
          {:ok, conn, responses} -> {:ok, %{client | conn: conn}, responses}
          {:error, conn, reason, _responses} -> {:error, reason, %{client | conn: conn}}
        end

      _spent ->
        {:error, :timeout, client}
    end
  end

  defp deadline(timeout), do: System.monotonic_time(:millisecond) + timeout
end
