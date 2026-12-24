defmodule Oneiroi.SimaQian.Repos.Cache do
  @moduledoc """
  File contents by their blob sha (sima-qian#57): a blob's bytes never
  change, so a hit is never stale and nothing is ever invalidated. A
  thread's trunk and replies are written once, so after the first view a
  shelf costs one tree call and no reads. ETS owned by this process, lost
  on restart (the next read fills it again).

  Bounded twice (sima-qian#90): by entries, and by the bytes it holds,
  `SIMA_QIAN_BLOB_CACHE_BYTES`. Past either, a tenth of it is dropped, and
  again until it is under, so its memory stays capped without a whole
  cold start. A single entry larger than a sixteenth of the byte bound is
  never kept: one resident's transcript must not push the house out.

  A repository's head tree is kept for its head alone (sima-qian#98): a
  new head's tree lets the last head's go, which no listing asks for
  again, so a repository written all night holds one head tree here,
  never one for every commit.
  """
  use GenServer

  alias Oneiroi.Config

  @table :sima_qian_blobs
  @bytes :sima_qian_blob_bytes
  @bound 20_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: :sima_qian_blobs)

  @impl GenServer
  def init(_opts) do
    table = :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@bytes, [:named_table, :public, :set, write_concurrency: true])
    :ets.insert(@bytes, {:held, 0})
    {:ok, table}
  end

  @doc "The bytes of `sha`, or nil."
  def get(sha) do
    case :ets.whereis(@table) != :undefined && :ets.lookup(@table, sha) do
      [{^sha, value, _size}] -> value
      _miss -> nil
    end
  end

  @doc "Keeps `value` under `sha`, unless it alone is too large to keep."
  def put(sha, value) do
    max = max_bytes()
    size = size_of(value)

    if :ets.whereis(@table) != :undefined and size <= div(max, 16),
      do: keep(sha, value, size, max)

    :ok
  end

  @doc """
  Keeps `value` under `key` as what `slot` holds now, letting go of
  what the slot held before it (sima-qian#98): a repository's head tree,
  the last head's dropped once its repository moved on.
  """
  def put_current(slot, key, value) do
    if :ets.whereis(@table) != :undefined do
      case :ets.lookup(@bytes, {:current, slot}) do
        [{_, ^key}] -> :ok
        [{_, previous}] -> drop(previous)
        [] -> :ok
      end

      :ets.insert(@bytes, {{:current, slot}, key})
    end

    put(key, value)
  end

  defp drop(key) do
    case :ets.take(@table, key) do
      [{^key, _value, size}] -> add(-size)
      [] -> :ok
    end
  end

  defp keep(sha, value, size, max) do
    if :ets.insert_new(@table, {sha, value, size}) do
      add(size)
      shed(max)
    end
  end

  @doc "The bytes the cache holds, as counted on the way in."
  def held, do: if(:ets.whereis(@bytes) != :undefined, do: lookup_held(), else: 0)

  @doc "Empties the cache (tests, and nothing else)."
  def clear do
    if :ets.whereis(@table) != :undefined do
      :ets.delete_all_objects(@table)
      :ets.delete_all_objects(@bytes)
      :ets.insert(@bytes, {:held, 0})
    end

    :ok
  end

  defp lookup_held do
    [{:held, n}] = :ets.lookup(@bytes, :held)
    n
  end

  defp add(n), do: :ets.update_counter(@bytes, :held, n)

  defp max_bytes, do: Config.fetch!(:sima_qian, :blob_cache_bytes)

  defp size_of(value) when is_binary(value), do: byte_size(value)
  defp size_of(value), do: :erlang.external_size(value)

  # A tenth of the table at a time, in its own order, never the whole of
  # it (emptied whole, every listing after it read cold at once,
  # 2026-12-13), until it is under both bounds.
  defp shed(max) do
    if :ets.info(@table, :size) > @bound or lookup_held() > max do
      dropped = evict(div(:ets.info(@table, :size), 10) |> max(1))
      if dropped > 0, do: shed(max)
    end
  end

  defp evict(n) do
    @table
    |> :ets.first()
    |> Stream.unfold(fn
      :"$end_of_table" -> nil
      key -> {key, :ets.next(@table, key)}
    end)
    |> Enum.take(n)
    |> Enum.reduce(0, fn key, dropped ->
      case :ets.take(@table, key) do
        [{^key, _value, size}] ->
          add(-size)
          dropped + 1

        [] ->
          dropped
      end
    end)
  end
end
