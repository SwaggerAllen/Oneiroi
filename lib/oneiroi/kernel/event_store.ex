defmodule Oneiroi.EventStore do
  @moduledoc """
  The event log's own store: a dedicated Postgres schema (`eventstore`,
  created by the infrastructure migration), reached only through this
  module and Commanded's API. Nothing reads `eventstore.*` directly
  (conventions §12); the export (`Oneiroi.SimaQian`) reads streams through
  `read_stream_forward/4`, sized first through `sizes/3`.

  Connection settings are assembled at init from the platform's declared
  settings, never re-declared here, so `DATABASE_URL` has exactly two
  readers in the tree: `Oneiroi.Repo.init/2` and this.
  """
  use EventStore, otp_app: :oneiroi

  alias Oneiroi.Config
  alias Oneiroi.Config.Secret

  @schema "eventstore"

  # The events from `from` on in a stream, each by its version and the
  # bytes its data and metadata carry as the store sends them, so a reader
  # can bound a read by its bytes before it reads (sima-qian#101). The
  # store's own SQL, its read's join, through its own connection: the one
  # read of `eventstore.*` outside the library, and it reads sizes alone.
  @sizes """
  SELECT se.stream_version,
         octet_length(e.data::text) + coalesce(octet_length(e.metadata::text), 0)
  FROM #{@schema}.streams s
  INNER JOIN #{@schema}.stream_events se ON se.stream_id = s.stream_id
  INNER JOIN #{@schema}.events e ON e.event_id = se.event_id
  WHERE s.stream_uuid = $1 AND se.stream_version >= $2
  ORDER BY se.stream_version ASC
  LIMIT $3
  """

  @doc """
  The next `count` events of a stream from version `from`, as
  `{version, bytes}` in order, without reading them (sima-qian#101):
  `bytes` is what a read of the event receives and decodes, its data and
  metadata as the store holds them. An absent stream has none.
  """
  @spec sizes(String.t(), non_neg_integer(), pos_integer()) :: [
          {pos_integer(), non_neg_integer()}
        ]
  def sizes(stream_uuid, from, count) do
    conn = EventStore.Config.lookup(__MODULE__) |> Keyword.fetch!(:conn)
    %Postgrex.Result{rows: rows} = Postgrex.query!(conn, @sizes, [stream_uuid, from, count])
    Enum.map(rows, fn [version, bytes] -> {version, bytes} end)
  end

  def init(config) do
    Oneiroi.Boot.load!()

    {:ok,
     config
     |> Keyword.merge(Secret.unwrap(Config.fetch!(:apsu, :database_url)))
     |> Keyword.put(:schema, @schema)
     |> Keyword.put(:column_data_type, "jsonb")
     |> Keyword.put(:pool_size, Config.fetch!(:apsu, :event_store_pool_size))
     # Every subscription catches up through this pool at boot; a request
     # waits its turn rather than being dropped, which crashed every
     # subscription after a fork's burst and kept the app from booting
     # (2026-11-26, sima-qian#71).
     |> Keyword.put(:queue_target, 5_000)
     |> Keyword.put(:queue_interval, 60_000)
     |> Keyword.put(:serializer, Commanded.Serialization.JsonSerializer)
     # A succession's cutover replaces her life's streams in place
     # (sima-qian#68), the one caller of a hard delete; nothing else
     # deletes a stream.
     |> Keyword.put(:enable_hard_deletes, true)}
  end
end
