defmodule Oneiroi.Derived.Cache do
  @moduledoc """
  The memory layer in front of the derived rows (apsu#79): one entry per
  model and resident, holding the values read so far at the head
  version they were read at. Only ever a copy: a miss reads the rows.

  Bounded by construction:

  - an entry larger than `APSU_DERIVED_ENTRY_BYTES_MAX` is never held;
  - past `APSU_DERIVED_CACHE_BYTES` the sweep (every
    `APSU_DERIVED_SWEEP_MS`) drops the least recently read entries until
    the table is under nine tenths of it;
  - an entry older than `APSU_DERIVED_CACHE_TTL_MS` is a miss, and the
    sweep drops it;
  - a bound of zero turns the layer off: every read goes to the rows.

  A fold's commit leaves a *marker* at its version where the entry was
  (`invalidate/3`), so a reader that loaded before that commit never
  puts its older copy back (`store/5` keeps the higher version).
  """
  use GenServer

  alias Oneiroi.Config

  @table :oneiroi_derived_cache

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: :apsu_derived_cache)

  @impl GenServer
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl GenServer
  def handle_info(:sweep, state) do
    sweep(Config.fetch!(:apsu, :derived_cache_bytes))
    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :sweep, Config.fetch!(:apsu, :derived_sweep_ms))

  @doc "Whether the layer is on: its byte bound above zero."
  @spec on?() :: boolean()
  def on?, do: :ets.whereis(@table) != :undefined and bound() > 0

  @doc """
  The held values among `keys` and the keys still missing. A marker, an
  entry of another model version or one past its TTL holds nothing.
  """
  @spec lookup(String.t(), String.t(), [term()], pos_integer()) :: {map(), [term()]}
  def lookup(model, resident, keys, model_version) do
    with true <- on?(),
         [{id, _version, ^model_version, values, at, _read, _bytes}] when is_map(values) <-
           :ets.lookup(@table, {model, resident}),
         true <- now() - at < ttl() do
      :ets.update_element(@table, id, {6, now()})
      {held, missing} = Enum.split_with(keys, &Map.has_key?(values, &1))
      {Map.take(values, held), missing}
    else
      _miss -> {%{}, keys}
    end
  end

  @doc """
  Puts `values` read at head `version` beside what the entry holds at
  that version. Anything held at a higher version (a marker a later
  commit left included) is kept instead; a lower one is replaced.
  """
  @spec store(String.t(), String.t(), non_neg_integer(), pos_integer(), map()) :: :ok
  def store(_model, _resident, _version, _model_version, values) when values == %{}, do: :ok

  def store(model, resident, version, model_version, values) do
    if on?(), do: put(model, resident, version, model_version, values, 3)
    :ok
  end

  # Compare and set, a few tries: another reader or a commit may write
  # the same entry between the read and the write.
  defp put(_model, _resident, _version, _model_version, _values, 0), do: :ok

  defp put(model, resident, version, model_version, values, tries) do
    id = {model, resident}
    held = :ets.lookup(@table, id)

    case decide(held, version, model_version) do
      :insert ->
        entry = entry(id, version, model_version, values)

        if fits?(entry) and not :ets.insert_new(@table, entry),
          do: put(model, resident, version, model_version, values, tries - 1)

      {:merge, current, old} ->
        swap(current, entry(id, version, model_version, Map.merge(old, values)), tries)

      {:replace, current} ->
        swap(current, entry(id, version, model_version, values), tries)

      :keep ->
        :ok
    end

    :ok
  end

  # What a read at `version` does with what is held: put it in an empty
  # place, merge into a live entry at the same version, replace a lower
  # one (or the marker this read's commit left, or an expired entry),
  # and keep anything higher.
  defp decide([], _version, _mv), do: :insert

  defp decide([{_id, held, mv, old, at, _read, _bytes} = current], version, mv)
       when held == version and is_map(old) do
    if now() - at < ttl(), do: {:merge, current, old}, else: {:replace, current}
  end

  defp decide([{_id, held, _held_mv, _old, _at, _read, _bytes} = current], version, _mv)
       when held <= version,
       do: {:replace, current}

  defp decide(_held, _version, _mv), do: :keep

  defp swap(current, entry, tries) do
    {{model, resident}, version, model_version, values, _, _, _} = entry

    cond do
      not fits?(entry) -> :ets.select_delete(@table, [{current, [], [true]}])
      :ets.select_replace(@table, [{current, [], [{:const, entry}]}]) == 1 -> :ok
      true -> put(model, resident, version, model_version, values, tries - 1)
    end
  end

  defp entry(id, version, model_version, values) do
    {id, version, model_version, values, now(), now(), bytes(values)}
  end

  defp fits?({_id, _v, _mv, _values, _at, _read, bytes}),
    do: bytes <= Config.fetch!(:apsu, :derived_entry_bytes_max)

  @doc """
  What a fold's commit calls: the entry goes, and a marker at `version`
  stays in its place, so no copy read before the commit is put back.
  `:infinity` holds the place against every reader until the TTL.
  """
  @spec invalidate(String.t(), String.t(), non_neg_integer() | :infinity) :: :ok
  def invalidate(model, resident, version) do
    if :ets.whereis(@table) != :undefined do
      id = {model, resident}

      version =
        case :ets.lookup(@table, id) do
          [{^id, held, _, _, _, _, _}] when is_integer(held) and is_integer(version) ->
            max(held, version)

          _ ->
            version
        end

      :ets.insert(@table, {id, version, :marker, nil, now(), now(), 0})
    end

    :ok
  end

  @doc """
  Drops what is past its TTL, then, past `cap` bytes, the least recently
  read entries until the table is under nine tenths of it. A cap of zero
  drops nothing: the layer is off and holds nothing new.
  """
  @spec sweep(non_neg_integer()) :: :ok
  def sweep(cap) do
    if :ets.whereis(@table) != :undefined do
      horizon = now() - ttl()

      :ets.select_delete(@table, [
        {{:_, :_, :_, :_, :"$1", :_, :_}, [{:<, :"$1", horizon}], [true]}
      ])

      if cap > 0 and memory() > cap, do: shed(trunc(cap * 0.9))
    end

    :ok
  end

  defp shed(target) do
    @table
    |> :ets.select([{{:"$1", :_, :_, :_, :_, :"$2", :"$3"}, [], [{{:"$2", :"$1", :"$3"}}]}])
    |> Enum.sort()
    |> Enum.reduce_while(memory(), fn {_read, id, _bytes}, held ->
      if held <= target do
        {:halt, held}
      else
        :ets.delete(@table, id)
        {:cont, memory()}
      end
    end)
  end

  @doc "The bytes the table holds, as ETS counts them."
  @spec memory() :: non_neg_integer()
  def memory do
    case :ets.whereis(@table) do
      :undefined -> 0
      _table -> :ets.info(@table, :memory) * :erlang.system_info(:wordsize)
    end
  end

  @doc "How many entries and markers the table holds."
  @spec size() :: non_neg_integer()
  def size, do: if(:ets.whereis(@table) == :undefined, do: 0, else: :ets.info(@table, :size))

  @doc "The entry held for a model and resident, as stored: tests, and nothing else."
  def entry(model, resident) do
    case :ets.whereis(@table) != :undefined and :ets.lookup(@table, {model, resident}) do
      [entry] -> entry
      _none -> nil
    end
  end

  @doc "Drops a model and resident's entry: tests, and nothing else."
  def forget(model, resident) do
    if :ets.whereis(@table) != :undefined, do: :ets.delete(@table, {model, resident})
    :ok
  end

  defp bytes(values), do: :erts_debug.flat_size(values) * :erlang.system_info(:wordsize)
  defp bound, do: Config.fetch!(:apsu, :derived_cache_bytes)
  defp ttl, do: Config.fetch!(:apsu, :derived_cache_ttl_ms)
  defp now, do: System.monotonic_time(:millisecond)
end
