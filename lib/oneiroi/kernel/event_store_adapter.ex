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
  def append_to_stream(meta, stream_uuid, expected_version, events, opts) do
    {events, side_writes} = Enum.map_reduce(events, [], &prepare_append/2)

    case side_writes do
      [] ->
        Inner.append_to_stream(meta, stream_uuid, expected_version, events, opts)

      writes ->
        atomically(meta, opts, Enum.reverse(writes), fn conn ->
          Inner.append_to_stream(
            meta,
            stream_uuid,
            expected_version,
            events,
            Keyword.put(opts, :conn, conn)
          )
        end)
    end
  end

  # An event with dependent rows supplies a write for the same connection
  # as its append, and a serializable event without the write's inputs.
  defp prepare_append(event, writes) do
    module = event.data.__struct__

    if function_exported?(module, :prepare_append, 1) do
      {data, write} = module.prepare_append(event.data)
      {%{event | data: data}, if(write, do: [write | writes], else: writes)}
    else
      {event, writes}
    end
  end

  defp atomically(meta, opts, writes, append) do
    conn = Keyword.fetch!(EventStore.Config.lookup(meta.name), :conn)

    transaction = fn connection -> write_and_append(connection, writes, append) end

    case Postgrex.transaction(conn, transaction, Keyword.take(opts, [:timeout])) do
      {:ok, :ok} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp write_and_append(conn, writes, append) do
    with :ok <- write_all(writes, conn),
         :ok <- append.(conn) do
      :ok
    else
      {:error, reason} -> Postgrex.rollback(conn, reason)
    end
  end

  defp write_all(writes, conn) do
    Enum.reduce_while(writes, :ok, fn write, :ok ->
      case write.(conn) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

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
