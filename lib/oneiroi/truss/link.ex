defmodule Oneiroi.Truss.Link do
  @moduledoc """
  One daemon's socket, the platform's side of truss#4: every frame read
  through the contract library's closed schema, every good message
  acknowledged, each `msg_id` handled once (a repeat is acknowledged again
  and the reply it caused re-sent with the same `msg_id`, from a record
  kept `replay_ttl_seconds`), a frame that fails validation dropped,
  logged and, when its `msg_id` can be read, answered malformed.

  The socket process holds a `%Link{}` and calls `frame/2` for each text
  frame; what comes back is the frames to send, in order, and whether to
  close. Messages the platform starts (answers, revoke) reach the socket
  on the `truss:daemons` topic.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Truss.Permissions
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Store.Daemon
  alias Oneiroi.Truss.Store.Received
  alias Oneiroi.Truss.Wakes
  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message

  defstruct [:account_id, :token_hash, :daemon_id]

  @type t :: %__MODULE__{
          account_id: String.t(),
          token_hash: String.t(),
          daemon_id: String.t() | nil
        }
  @type result :: {[struct()], t(), :ok | :close}

  @doc """
  The link for a raw token from the `x-oneiroi-truss-token` header: a
  live Gaia token of scope `truss`, nothing else. `:error` otherwise.
  """
  @spec authenticate(String.t() | nil) :: {:ok, t()} | :error
  def authenticate(raw) when is_binary(raw) and raw != "" do
    case Gaia.authenticate_token(raw) do
      {:ok, %{scope: "truss", account_id: account_id}} ->
        {:ok, %__MODULE__{account_id: account_id, token_hash: hash(raw)}}

      _other ->
        :error
    end
  end

  def authenticate(_raw), do: :error

  @doc "The daemon took the socket: it is online from now."
  @spec connected(t()) :: :ok
  def connected(%__MODULE__{} = link), do: presence(link, true)

  @doc "The daemon's socket closed: offline from now."
  @spec disconnected(t()) :: :ok
  def disconnected(%__MODULE__{} = link), do: presence(link, false)

  @doc "Reads one frame from the daemon and handles it."
  @spec frame(binary(), t()) :: result()
  def frame(text, %__MODULE__{} = link) do
    case TrussContract.decode(text, :to_platform) do
      {:ok, %Message.Ack{} = ack} ->
        acked(ack, link)

      {:ok, message} ->
        once(message, link)

      {:malformed, msg_id, reason} ->
        Logger.warning("truss: a malformed frame was dropped: #{reason}", component: "truss")
        {malformed(msg_id, reason), link, :ok}
    end
  end

  @doc "The frames for a message the platform starts, to send now."
  @spec outgoing(struct()) :: [struct()]
  def outgoing(message), do: [message]

  defp acked(%Message.Ack{msg_id: msg_id, status: status}, link) do
    if status == "malformed",
      do: Logger.warning("truss: the daemon called a message malformed", component: "truss")

    Permissions.acked(link.account_id, link.token_hash, msg_id)
    Wakes.acked(link.account_id, link.token_hash, msg_id)
    {[], link, :ok}
  end

  # Handled once: a repeat is acknowledged again and its recorded reply
  # re-sent; a first is recorded before it is handled, so a crash part
  # way never handles it twice.
  defp once(message, link) do
    msg_id = message.msg_id

    case scoped(link, fn -> Store.received(link.token_hash, msg_id) end) do
      %Received{reply: reply} ->
        {[ack(msg_id) | replayed(reply)], link, :ok}

      nil ->
        {:ok, _} =
          scoped(link, fn ->
            Store.record_received(%Received{
              account_id: link.account_id,
              token_hash: link.token_hash,
              msg_id: msg_id,
              at: Clock.now()
            })
          end)

        {replies, link, action} = handle(message, link)
        keep_reply(link, msg_id, replies)
        {[ack(msg_id) | replies], link, action}
    end
  end

  # The reply is recorded with the message, replayed on its repeat.
  defp keep_reply(_link, _msg_id, []), do: :ok

  defp keep_reply(link, msg_id, [reply | _]),
    do:
      scoped(link, fn ->
        Store.set_reply(link.token_hash, msg_id, TrussContract.encode(reply))
      end)

  defp handle(%Message.Hello{} = hello, link) do
    case scoped(link, fn -> Store.daemon(link.token_hash) end) do
      %Daemon{daemon_id: pinned} when is_binary(pinned) and pinned != hello.daemon_id ->
        Logger.warning("truss: a hello named another daemon id; closed", component: "truss")
        {[], link, :close}

      daemon ->
        pin(daemon, hello, link)
        now = Clock.now()

        scoped(link, fn ->
          Store.replace_coders(link.account_id, link.token_hash, hello.coders, now)
        end)

        link = %{link | daemon_id: hello.daemon_id}
        abandon(link, hello)
        Wakes.supersede_unacked(link.account_id, link.token_hash)
        answers = Permissions.unacked(link.account_id, link.token_hash)
        # Held wakes go out on the topic after the hello's ack, and the
        # wake with no session key is considered once (truss#10).
        send(self(), {:truss_idle, hello.coders})
        send(self(), {:truss_hello, hello.coders})
        {answers, link, :ok}
    end
  end

  defp handle(%Message.State{} = s, link) do
    scoped(link, fn ->
      Store.put_coder(%Store.Coder{
        account_id: link.account_id,
        token_hash: link.token_hash,
        slug: s.slug,
        runtime: s.runtime,
        session_key: s.session_key,
        idle: s.idle,
        seen_at: Clock.now()
      })
    end)

    if s.idle, do: send(self(), {:truss_idle, [s]})
    {[], link, :ok}
  end

  defp handle(%Message.PermissionRequest{} = m, link) do
    case Permissions.request(link.account_id, link.token_hash, m) do
      {:ok, _prompt} ->
        {[], link, :ok}

      {:denied, answer} ->
        {[answer], link, :ok}

      {:error, e} ->
        Logger.warning("truss: a permission prompt was not placed", Oneiroi.Error.metadata(e))
        {[], link, :ok}
    end
  end

  defp handle(%Message.PermissionResult{} = m, link) do
    case Permissions.settle(link.account_id, link.token_hash, m) do
      :ok ->
        :ok

      {:error, e} ->
        Logger.warning("truss: a permission result was not recorded", Oneiroi.Error.metadata(e))
    end

    {[], link, :ok}
  end

  defp handle(%Message.WakeResult{} = m, link) do
    Wakes.answered(link.account_id, link.token_hash, m)
    {[], link, :ok}
  end

  # A delegation the platform shows open on this machine's coders that
  # the hello does not list ended while the daemon was away: recorded
  # `abandoned` (kumbukumbu#170, truss#4), its waiting prompts expired.
  defp abandon(link, hello) do
    listed = MapSet.new(hello.delegations, & &1.delegation_id)
    slugs = MapSet.new(hello.coders, & &1.slug)

    for %{id: resident_id, slug: slug} <- AgathosDaimon.for_witness(link.account_id),
        MapSet.member?(slugs, slug) do
      gone =
        for %{delegation_id: id} <- Kumbukumbu.open_delegations(resident_id),
            not MapSet.member?(listed, id),
            do: id

      if gone != [] do
        :ok =
          Kumbukumbu.mark_abandoned(
            resident_id,
            gone,
            Actor.new(:hands, "truss:" <> link.token_hash)
          )

        Permissions.expire_delegations(link.account_id, gone)
      end
    end

    :ok
  end

  @doc "Considers the held letters of each idle coder a hello or state reported."
  @spec idle(t(), [map()]) :: :ok
  def idle(%__MODULE__{} = link, coders) do
    Wakes.idle(link.account_id, coders)
    :ok
  end

  @doc "A hello's coders: the wake with no session key considered once for each resident (truss#10)."
  @spec hello(t(), [map()]) :: :ok
  def hello(%__MODULE__{} = link, coders), do: Wakes.hello(link.account_id, coders)

  defp pin(nil, hello, link) do
    # A truss token minted through the token route has no row yet: its
    # first hello makes one, under the machine it names.
    scoped(link, fn ->
      Store.insert_daemon!(%Daemon{
        token_hash: link.token_hash,
        account_id: link.account_id,
        machine: hello.machine,
        daemon_id: hello.daemon_id,
        version: hello.version,
        online: true,
        since: Clock.now()
      })
    end)
  end

  defp pin(%Daemon{}, hello, link),
    do:
      scoped(link, fn ->
        Store.update_daemon(link.token_hash, daemon_id: hello.daemon_id, version: hello.version)
      end)

  defp presence(link, online) do
    scoped(link, fn ->
      case Store.daemon(link.token_hash) do
        %Daemon{online: ^online} -> :ok
        %Daemon{} -> Store.update_daemon(link.token_hash, online: online, since: Clock.now())
        nil -> :ok
      end
    end)

    :ok
  end

  defp ack(msg_id), do: %Message.Ack{msg_id: msg_id, status: "ok", reason: nil}

  defp malformed(nil, _reason), do: []

  defp malformed(msg_id, reason),
    do: [%Message.Ack{msg_id: msg_id, status: "malformed", reason: String.slice(reason, 0, 500)}]

  defp replayed(nil), do: []

  defp replayed(reply) do
    case TrussContract.decode(reply, :to_daemon) do
      {:ok, message} -> [message]
      _other -> []
    end
  end

  defp scoped(link, fun), do: Scope.account(link.account_id, fun)

  # Gaia stores a token as the lowercase hex SHA-256 of the raw token
  # (`Oneiroi.Gaia.Accounts.hash/1`); the registry is keyed the same.
  defp hash(raw), do: :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
end
