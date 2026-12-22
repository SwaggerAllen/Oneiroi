defmodule Oneiroi.ContentCache do
  @moduledoc """
  Values held under their content's key (apsu#79): a repository blob by
  its sha, a parse of one by the blob's sha. The key is the content, so
  a hit is never stale and nothing is invalidated; and the key carries
  its tenant (the repository, the resident), so no value is served to
  another tenant even when two contents' keys agree.

  Memory only, lost on restart. Bounded by `APSU_CONTENT_CACHE_BYTES`,
  counted as values go in: past it the least recently read entries go
  until it is under nine tenths, and a single value larger than a
  sixteenth of it is never held. Zero turns it off.
  """
  use GenServer

  alias Oneiroi.Config

  @table :oneiroi_content_cache
  @held :oneiroi_content_cache_bytes

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: :apsu_content_cache)

  @impl GenServer
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@held, [:named_table, :public, :set, write_concurrency: true])
    :ets.insert(@held, {:bytes, 0})
    {:ok, nil}
  end

  @doc "The value held under `namespace`, `tenant` and `digest`, or nil."
  @spec get(atom(), term(), String.t()) :: term() | nil
  def get(namespace, tenant, digest) do
    id = {namespace, tenant, digest}

    with true <- on?(),
         [{^id, value, _bytes, _read}] <- :ets.lookup(@table, id) do
      :ets.update_element(@table, id, {4, now()})
      value
    else
      _miss -> nil
    end
  end

  @doc "Holds `value` under its key, unless it alone is past the entry bound."
  @spec put(atom(), term(), String.t(), term()) :: :ok
  def put(namespace, tenant, digest, value) do
    bytes = size_of(value)
    cap = bound()

    if on?() and bytes <= div(cap, 16) and
         :ets.insert_new(@table, {{namespace, tenant, digest}, value, bytes, now()}) do
      if :ets.update_counter(@held, :bytes, bytes) > cap, do: shed(trunc(cap * 0.9))
    end

    :ok
  end

  @doc "The value under its key, or `fill.()`'s, held when it answers `{:ok, value}`."
  @spec fetch(atom(), term(), String.t(), (-> {:ok, term()} | term())) :: {:ok, term()} | term()
  def fetch(namespace, tenant, digest, fill) do
    case get(namespace, tenant, digest) do
      nil ->
        with {:ok, value} <- fill.() do
          put(namespace, tenant, digest, value)
          {:ok, value}
        end

      value ->
        {:ok, value}
    end
  end

  @doc """
  Many values, `digest => value`: the held ones, and `fill.(missing)`'s
  answer (`digest => value`) for the rest, which is held.
  """
  @spec many(atom(), term(), [String.t()], ([String.t()] -> map())) :: map()
  def many(namespace, tenant, digests, fill) do
    {hits, misses} =
      digests
      |> Enum.uniq()
      |> Enum.reduce({%{}, []}, fn digest, {hits, misses} ->
        case get(namespace, tenant, digest) do
          nil -> {hits, [digest | misses]}
          value -> {Map.put(hits, digest, value), misses}
        end
      end)

    filled = if misses == [], do: %{}, else: fill.(Enum.reverse(misses))
    Enum.each(filled, fn {digest, value} -> put(namespace, tenant, digest, value) end)
    Map.merge(hits, filled)
  end

  @doc "Whether the cache is on: started, and its bound above zero."
  @spec on?() :: boolean()
  def on?, do: :ets.whereis(@table) != :undefined and bound() > 0

  @doc "The bytes held, as counted on the way in."
  @spec held() :: non_neg_integer()
  def held do
    case :ets.whereis(@held) != :undefined and :ets.lookup(@held, :bytes) do
      [{:bytes, n}] -> n
      _none -> 0
    end
  end

  # The least recently read first, until under `target`.
  defp shed(target) do
    _ =
      @table
      |> :ets.select([{{:"$1", :_, :"$2", :"$3"}, [], [{{:"$3", :"$1", :"$2"}}]}])
      |> Enum.sort()
      |> Enum.reduce_while(held(), fn {_read, id, _bytes}, held ->
        if held <= target, do: {:halt, held}, else: {:cont, drop(id, held)}
      end)

    :ok
  end

  defp drop(id, held) do
    case :ets.take(@table, id) do
      [{^id, _value, bytes, _read}] -> :ets.update_counter(@held, :bytes, -bytes)
      [] -> held
    end
  end

  defp size_of(value) when is_binary(value), do: byte_size(value)
  defp size_of(value), do: :erlang.external_size(value)
  defp bound, do: Config.fetch!(:apsu, :content_cache_bytes)
  defp now, do: System.monotonic_time(:millisecond)
end
