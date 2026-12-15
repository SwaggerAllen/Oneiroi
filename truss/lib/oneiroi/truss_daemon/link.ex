defmodule Oneiroi.TrussDaemon.Transport do
  @moduledoc """
  How the daemon's core reaches the platform: send one text frame, or
  close for good. The link tells its owner `{:truss_link, :up}`,
  `{:truss_link, :down}` and `{:truss_link, {:frame, binary}}`. A
  behaviour so the core is tested against a fake socket.
  """

  @callback send_frame(server :: GenServer.server(), frame :: binary()) :: :ok
  @callback close(server :: GenServer.server()) :: :ok
end

defmodule Oneiroi.TrussDaemon.Link do
  @moduledoc """
  The daemon's websocket to the platform (truss#3: outbound only, held,
  reconnected with backoff). Mint.WebSocket to
  `wss://<url host>/truss/websocket` (`ws://` for an `http://` URL, local
  development), the token in the `x-oneiroi-truss-token` header and
  never in the URL. A drop reconnects after an exponential backoff,
  1 s doubling to a 60 s cap, each delay jittered down by up to half.

  A frame that arrives is handed to the owner as it is: validation is
  the core's, through the contract library. A frame sent while the
  socket is down is dropped here; the core's outbox sends it again on
  the next `:up`.
  """

  use GenServer

  require Logger

  @behaviour Oneiroi.TrussDaemon.Transport

  @path "/truss/websocket"
  @token_header "x-oneiroi-truss-token"

  @doc """
  Options: `:url` (a `URI`), `:token`, `:owner` (the core), optional
  `:name`, `:backoff_base_ms` (1000), `:backoff_cap_ms` (60_000).
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @impl Oneiroi.TrussDaemon.Transport
  def send_frame(server, frame) when is_binary(frame), do: GenServer.cast(server, {:send, frame})

  @impl Oneiroi.TrussDaemon.Transport
  def close(server), do: GenServer.call(server, :close)

  @doc false
  def child_spec(opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, restart: :transient}
  end

  @impl GenServer
  def init(opts) do
    state = %{
      url: Keyword.fetch!(opts, :url),
      token: Keyword.fetch!(opts, :token),
      owner: Keyword.fetch!(opts, :owner),
      base: Keyword.get(opts, :backoff_base_ms, 1_000),
      cap: Keyword.get(opts, :backoff_cap_ms, 60_000),
      attempt: 0,
      conn: nil,
      ref: nil,
      websocket: nil,
      upgrade: %{},
      status: :down,
      closing: false
    }

    send(self(), :connect)
    {:ok, state}
  end

  @impl GenServer
  def handle_cast({:send, frame}, %{status: :open} = state) do
    case encode_and_send(state, {:text, frame}) do
      {:ok, state} -> {:noreply, state}
      {:error, state, reason} -> {:noreply, down(state, reason)}
    end
  end

  def handle_cast({:send, _frame}, state), do: {:noreply, state}

  @impl GenServer
  def handle_call(:close, _from, state) do
    state = %{state | closing: true}

    if state.status == :open do
      _ = encode_and_send(state, {:close, 1000, "revoked"})
    end

    if state.conn, do: Mint.HTTP.close(state.conn)
    {:stop, :normal, :ok, %{state | conn: nil, status: :down}}
  end

  @impl GenServer
  def handle_info(:connect, %{closing: false} = state), do: {:noreply, connect(state)}
  def handle_info(:connect, state), do: {:noreply, state}

  def handle_info(message, %{conn: conn} = state) when conn != nil do
    case Mint.WebSocket.stream(conn, message) do
      {:ok, conn, responses} ->
        {:noreply, responses(%{state | conn: conn}, responses)}

      {:error, conn, reason, _responses} ->
        {:noreply, down(%{state | conn: conn}, reason)}

      :unknown ->
        {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  # -- connecting ---------------------------------------------------------

  defp connect(state) do
    %URI{scheme: scheme, host: host, port: port} = state.url
    {http, ws} = if scheme == "https", do: {:https, :wss}, else: {:http, :ws}

    with {:ok, conn} <- Mint.HTTP.connect(http, host, port, protocols: [:http1]),
         {:ok, conn, ref} <-
           Mint.WebSocket.upgrade(ws, conn, @path, [{@token_header, state.token}]) do
      %{state | conn: conn, ref: ref, status: :upgrading, upgrade: %{}}
    else
      {:error, reason} -> retry(state, reason)
      {:error, conn, reason} -> retry(%{state | conn: conn}, reason)
    end
  end

  defp responses(state, []), do: state

  defp responses(%{status: :upgrading, ref: ref} = state, [response | rest]) do
    case response do
      {:status, ^ref, status} ->
        responses(%{state | upgrade: Map.put(state.upgrade, :status, status)}, rest)

      {:headers, ^ref, headers} ->
        responses(%{state | upgrade: Map.put(state.upgrade, :headers, headers)}, rest)

      {:done, ^ref} ->
        upgraded(state, rest)

      _other ->
        responses(state, rest)
    end
  end

  defp responses(%{status: :open, ref: ref} = state, [{:data, ref, data} | rest]) do
    case Mint.WebSocket.decode(state.websocket, data) do
      {:ok, websocket, frames} ->
        state = %{state | websocket: websocket}

        case frames(state, frames) do
          {:ok, state} -> responses(state, rest)
          {:down, state, reason} -> down(state, reason)
        end

      {:error, websocket, reason} ->
        down(%{state | websocket: websocket}, reason)
    end
  end

  defp responses(state, [_other | rest]), do: responses(state, rest)

  defp upgraded(state, rest) do
    status = Map.get(state.upgrade, :status)
    headers = Map.get(state.upgrade, :headers, [])

    case Mint.WebSocket.new(state.conn, state.ref, status, headers) do
      {:ok, conn, websocket} ->
        Logger.info("truss link: connected to #{state.url.host}")
        notify(state, :up)
        responses(%{state | conn: conn, websocket: websocket, status: :open, attempt: 0}, rest)

      {:error, conn, reason} ->
        down(%{state | conn: conn}, {:upgrade_refused, status, reason})
    end
  end

  defp frames(state, []), do: {:ok, state}

  defp frames(state, [{:text, text} | rest]) do
    notify(state, {:frame, text})
    frames(state, rest)
  end

  defp frames(state, [{:ping, data} | rest]) do
    case encode_and_send(state, {:pong, data}) do
      {:ok, state} -> frames(state, rest)
      {:error, state, reason} -> {:down, state, reason}
    end
  end

  defp frames(state, [{:close, code, reason} | _rest]),
    do: {:down, state, {:closed, code, reason}}

  defp frames(state, [{:error, reason} | _rest]), do: {:down, state, reason}
  defp frames(state, [_other | rest]), do: frames(state, rest)

  defp encode_and_send(state, frame) do
    with {:ok, websocket, data} <- Mint.WebSocket.encode(state.websocket, frame),
         {:ok, conn} <- Mint.WebSocket.stream_request_body(state.conn, state.ref, data) do
      {:ok, %{state | websocket: websocket, conn: conn}}
    else
      {:error, %Mint.WebSocket{} = websocket, reason} ->
        {:error, %{state | websocket: websocket}, reason}

      {:error, conn, reason} ->
        {:error, %{state | conn: conn}, reason}
    end
  end

  # -- going down and coming back -----------------------------------------

  defp down(state, reason) do
    if state.status == :open, do: notify(state, :down)
    if state.conn, do: Mint.HTTP.close(state.conn)
    retry(%{state | conn: nil, websocket: nil, ref: nil, status: :down}, reason)
  end

  defp retry(state, reason) do
    if state.conn, do: Mint.HTTP.close(state.conn)
    delay = backoff(state.base, state.cap, state.attempt)

    Logger.warning(
      "truss link: not connected (#{inspect(reason, limit: 5)}); retrying in #{delay} ms"
    )

    unless state.closing, do: Process.send_after(self(), :connect, delay)
    %{state | conn: nil, status: :down, attempt: state.attempt + 1}
  end

  @doc "The delay before reconnect `attempt`: doubling from `base` to `cap`, jittered down by up to half."
  @spec backoff(pos_integer(), pos_integer(), non_neg_integer()) :: pos_integer()
  def backoff(base, cap, attempt) do
    full = min(cap, base * Integer.pow(2, min(attempt, 20)))
    half = max(div(full, 2), 1)
    half + :rand.uniform(full - half + 1) - 1
  end

  defp notify(state, event), do: send_to(state.owner, {:truss_link, event})

  defp send_to(owner, message) when is_pid(owner), do: send(owner, message)

  defp send_to(owner, message) do
    case GenServer.whereis(owner) do
      pid when is_pid(pid) -> send(pid, message)
      _ -> :ok
    end
  end
end
