defmodule OneiroiWeb.TrussSocket do
  @moduledoc """
  The truss daemon's socket (truss#3, #4), a bare
  `Phoenix.Socket.Transport` at `/truss/websocket`: no Phoenix channel
  protocol, one JSON object per text frame of the contract library's
  closed schema, nothing else. The daemon's token rides the
  `x-oneiroi-truss-token` header, never the URL, and only a token of
  scope `truss` opens it. Everything the socket reads is handled by
  `Oneiroi.Truss.frame/2`; what the platform starts (an answer, a
  revoke) arrives on the `truss:daemons` topic for this token.
  """
  @behaviour Phoenix.Socket.Transport

  require Logger

  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Truss
  alias Oneiroi.TrussContract

  @header "x-oneiroi-truss-token"

  @impl true
  def child_spec(_opts),
    do: %{id: __MODULE__, start: {Task, :start_link, [fn -> :ok end]}, restart: :transient}

  @impl true
  def connect(%{connect_info: info}) do
    raw =
      info
      |> Map.get(:x_headers, [])
      |> Enum.find_value(fn {name, value} -> if String.downcase(name) == @header, do: value end)

    Truss.authenticate(raw)
  end

  @impl true
  def init(link) do
    :ok = PubSub.subscribe(:truss, :daemons)
    :ok = Truss.connected(link)
    {:ok, link}
  end

  @impl true
  def handle_in({text, opcode: :text}, link) do
    {frames, link, action} = Truss.frame(text, link)
    Enum.each(frames, &send(self(), {:truss_out, &1}))

    case action do
      :ok -> {:ok, link}
      :close -> {:stop, :normal, link}
    end
  end

  def handle_in({_binary, _opts}, link) do
    Logger.warning("truss: a non-text frame was dropped", component: "truss")
    {:ok, link}
  end

  @impl true
  def handle_info({:truss_out, message}, link),
    do: {:push, {:text, TrussContract.encode(message)}, link}

  def handle_info({:truss_close}, link), do: {:stop, :normal, link}

  # After a hello or an idle state is acknowledged, the coders it
  # reported idle are considered for their held letters (truss#5).
  def handle_info({:truss_idle, coders}, link) do
    Truss.idle(link, coders)
    {:ok, link}
  end

  # After a hello is acknowledged, the wake with no session key is
  # considered once for each resident whose coder it lists (truss#10).
  def handle_info({:truss_hello, coders}, link) do
    Truss.hello(link, coders)
    {:ok, link}
  end

  def handle_info({:oneiroi, _topic, _payload, _trace} = envelope, link) do
    case PubSub.receive(envelope) do
      {:send, hash, message} when hash == link.token_hash ->
        {:push, {:text, TrussContract.encode(message)}, link}

      {:revoke, hash} when hash == link.token_hash ->
        send(self(), {:truss_close})
        {:push, {:text, TrussContract.encode(Truss.revoke_message())}, link}

      _other ->
        {:ok, link}
    end
  end

  def handle_info(_other, link), do: {:ok, link}

  @impl true
  def terminate(_reason, link) do
    Truss.disconnected(link)
    :ok
  end
end
