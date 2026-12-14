defmodule Oneiroi.TrussDaemon.Delivery do
  @moduledoc """
  truss#4's delivery, as data. The outbox: every message the daemon sends
  but `ack` is kept, in order, until the platform acks its `msg_id`, and
  is sent again after every reconnect. The record: each `msg_id`
  received is handled once and remembered for
  `Oneiroi.TrussContract.replay_ttl_seconds/0` with the reply it caused
  (a `wake_result` or `permission_result` frame, same `msg_id`), so a
  repeat is acked again and given that same reply, never handled twice.

  The outbox is kept in memory, as the hooks waiting on the daemon are,
  and a restart forgets it. The record is kept on disk as well
  (`Oneiroi.TrussDaemon.Handled`), so a restarted daemon still handles
  each message once; its times are wall-clock seconds.
  """

  defstruct outbox: [], seen: %{}

  @type frame :: binary()
  @type reply :: frame() | :pending | nil
  @type t :: %__MODULE__{
          outbox: [{String.t(), atom(), frame()}],
          seen: %{String.t() => {integer(), reply()}}
        }

  @doc "An empty outbox, and the record `seen` (empty unless loaded)."
  @spec new(%{String.t() => {integer(), reply()}}) :: t()
  def new(seen \\ %{}), do: %__MODULE__{seen: seen}

  @doc "Keeps an outgoing frame until acked."
  @spec push(t(), String.t(), atom(), frame()) :: t()
  def push(%__MODULE__{} = d, msg_id, kind, frame),
    do: %{d | outbox: d.outbox ++ [{msg_id, kind, frame}]}

  @doc """
  Keeps an outgoing frame of `kind` at the head of the outbox, dropping
  any older one of the same kind still unacked: a fresh `hello`
  supersedes a stale one and goes out before everything re-sent.
  """
  @spec replace(t(), String.t(), atom(), frame()) :: t()
  def replace(%__MODULE__{} = d, msg_id, kind, frame) do
    kept = Enum.reject(d.outbox, fn {_id, k, _frame} -> k == kind end)
    %{d | outbox: [{msg_id, kind, frame} | kept]}
  end

  @doc "The platform acked `msg_id`: it leaves the outbox."
  @spec acked(t(), String.t()) :: t()
  def acked(%__MODULE__{} = d, msg_id),
    do: %{d | outbox: Enum.reject(d.outbox, fn {id, _k, _f} -> id == msg_id end)}

  @doc "The frames still unacked, oldest first."
  @spec pending(t()) :: [frame()]
  def pending(%__MODULE__{outbox: outbox}), do: Enum.map(outbox, fn {_id, _k, f} -> f end)

  @doc "Whether `msg_id` was handled already, and with what reply."
  @spec seen(t(), String.t()) :: :new | {:seen, reply()}
  def seen(%__MODULE__{seen: seen}, msg_id) do
    case Map.fetch(seen, msg_id) do
      {:ok, {_at, reply}} -> {:seen, reply}
      :error -> :new
    end
  end

  @doc "Records `msg_id` as handled at `now` (seconds), with its reply so far."
  @spec remember(t(), String.t(), integer(), reply()) :: t()
  def remember(%__MODULE__{} = d, msg_id, now, reply),
    do: %{d | seen: Map.put(d.seen, msg_id, {now, reply})}

  @doc "Sets the reply of a handled `msg_id` (a wake's result arrives later)."
  @spec reply(t(), String.t(), reply()) :: t()
  def reply(%__MODULE__{} = d, msg_id, reply) do
    case Map.fetch(d.seen, msg_id) do
      {:ok, {at, _old}} -> %{d | seen: Map.put(d.seen, msg_id, {at, reply})}
      :error -> d
    end
  end

  @doc "Forgets records older than `ttl` seconds."
  @spec prune(t(), integer(), non_neg_integer()) :: t()
  def prune(%__MODULE__{} = d, now, ttl) do
    %{d | seen: Map.reject(d.seen, fn {_id, {at, _reply}} -> now - at > ttl end)}
  end
end
