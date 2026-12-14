defmodule Oneiroi.EventStore.Adapter do
  @moduledoc """
  The Commanded adapter over `Oneiroi.EventStore` (apsu#68): Commanded's
  own (`Commanded.EventStore.Adapters.EventStore`) in every call, but
  that a stream is read forward at most `APSU_EVENT_READ_BATCH` events a
  query, whatever the caller asks.

  Commanded loads an aggregate by reading its stream a thousand events a
  query (`AggregateStateBuilder`'s `@read_event_batch_size`, fixed in the
  library), and each query's rows are decoded whole before the first of
  them is applied. On a long conversation, whose events carry every
  turn's context and messages, one such batch was half a gigabyte on the
  aggregate's heap, and the node was killed (2026-12-13). Under this cap
  a load holds one small batch at a time: its memory is bounded by the
  cap times the largest event, never by the stream's length. A caller
  asking for fewer gets fewer.
  """
  @behaviour Commanded.EventStore.Adapter

  alias Commanded.EventStore.Adapters.EventStore, as: Inner

  @impl true
  defdelegate child_spec(application, config), to: Inner

  @impl true
  defdelegate append_to_stream(meta, stream_uuid, expected_version, events, opts), to: Inner

  @impl true
  def stream_forward(meta, stream_uuid, start_version, read_batch_size),
    do: Inner.stream_forward(meta, stream_uuid, start_version, capped(read_batch_size))

  @doc "A read batch no larger than `APSU_EVENT_READ_BATCH`."
  @spec capped(pos_integer()) :: pos_integer()
  def capped(read_batch_size),
    do: min(read_batch_size, Oneiroi.Config.fetch!(:apsu, :event_read_batch))

  @impl true
  defdelegate subscribe(meta, stream_uuid), to: Inner

  @impl true
  defdelegate subscribe_to(meta, stream_uuid, name, subscriber, start_from, opts), to: Inner

  @impl true
  defdelegate ack_event(meta, subscription, event), to: Inner

  @impl true
  defdelegate unsubscribe(meta, subscription), to: Inner

  @impl true
  defdelegate delete_subscription(meta, stream_uuid, name), to: Inner

  @impl true
  defdelegate read_snapshot(meta, source_uuid), to: Inner

  @impl true
  defdelegate record_snapshot(meta, snapshot), to: Inner

  @impl true
  defdelegate delete_snapshot(meta, source_uuid), to: Inner
end
