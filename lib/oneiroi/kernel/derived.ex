defmodule Oneiroi.Derived do
  @moduledoc """
  Derived state (apsu#79): a value a turn would otherwise rebuild from a
  resident's whole history, folded once per event by one transform and
  read with its version.

  A *model* adopts this behaviour. It names the inputs it folds
  (`inputs/0`), the keys an input touches (`keys/2`) and its one
  transform (`fold/3`), which answers a key's new value, its deletion,
  or `:recompute`: the value read back from the tables for that key
  alone (`compute/3`, the read a seed and a stale key also take). Every
  sink is fed from that one transform:

  - **durable**: a compact row per resident and key in the model's own
    projection table, under the row policy, read with the resident named;
    beside it the head row (`Oneiroi.Derived.Head`), one per model and
    resident, whose version every write moves;
  - **memory**: a per-node layer (`Oneiroi.Derived.Cache`), bounded in
    bytes, least recently read first out, expired after a TTL that is a
    safety net and never the means of correctness.

  A model folds inside the transaction of a projection that already
  folds its inputs: `use Oneiroi.Projection, derives: [Model]` appends
  `steps/4` to every fold of an input, and a host that must translate
  its event into the model's own input calls `step/4` itself. The
  derived row commits with the host's rows or not at all; the memory
  layer is told after the commit (`committed/1`, from the host's
  `after_update`), before a strong host acknowledges. No subscription is
  added.

  A step that raises rolls back to its own savepoint, marks the
  resident's model dirty (every key reads as stale until a reseed) and
  queues the reseed; the host's event folds as before and is never
  parked for it. An input touching every key of a resident (`:all`)
  marks the model dirty the same way rather than refolding in the
  host's commit.

  `fetch/4` reads memory, then the durable rows, and computes any key
  absent, stale, of an older model version or of a dirty resident by the
  read path it replaces, for those keys alone, queueing a reseed. A read
  never waits on a seed.
  """

  import Ecto.Query, only: [from: 2, join: 5, select_merge: 3]

  require Logger

  alias Ecto.Multi
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Error
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Derived.Cache
  alias Oneiroi.Derived.Head

  @type resident :: String.t()
  @type key :: term()

  @doc "The model's name: its head rows' and its metrics' label."
  @callback name() :: String.t()
  @doc "The shape of its values; a bump makes every older row stale until reseeded."
  @callback model_version() :: pos_integer()
  @doc "Every input struct a host's `steps/4` folds into it."
  @callback inputs() :: [module()]
  @doc "The resident an input or a host's event concerns, or nil: a parked host event marks her dirty."
  @callback resident(struct()) :: resident | nil
  @doc "The keys an input touches, read through `repo` in the host's transaction: never more than an index probe."
  @callback keys(input :: struct(), repo :: module()) ::
              {resident, [key]} | {resident, :all} | :none
  @doc "The one transform: a key's value after `input`."
  @callback fold(state :: term() | nil, input :: struct(), repo :: module()) ::
              {:put, term()} | :delete | :recompute
  @doc "The keys' values read from the tables, each key alone; a key it does not answer is deleted."
  @callback compute(resident, [key], repo :: module()) :: [{key, term()}]
  @doc "The next page of the resident's values from the tables, and the next cursor or :done."
  @callback seed(resident, cursor :: term() | nil, limit :: pos_integer(), repo :: module()) ::
              {[{key, term()}], term() | :done}
  @doc "The durable sink's schema: `resident_id`, the key column, `model_version`."
  @callback table() :: module()
  @doc "The key column of `table/0`."
  @callback key_field() :: atom()
  @callback to_row(resident, key, term()) :: map()
  @callback from_row(struct()) :: {key, term()}
  @doc """
  Where the model's durable values live: `:own` (the default), its own
  rows in `table/0`; `:host`, the host projection's own rows, which
  the host writes in the same commit, so a fold moves only the head and
  a read answers `compute/3` from them. A host model has no rows of its
  own to seed or verify.
  """
  @callback durable() :: :own | :host
  @doc "A host model's read of its values from its host's rows: a query selecting a map per row."
  @callback durable_query(resident, [key]) :: Ecto.Query.t()
  @doc "A host model's values from the rows `durable_query/2` selects."
  @callback from_durable([map()]) :: [{key, term()}]

  @optional_callbacks durable: 0,
                      durable_query: 2,
                      from_durable: 1,
                      table: 0,
                      key_field: 0,
                      to_row: 3,
                      from_row: 1

  @seed_worker Module.concat([Oneiroi, Apsu, DerivedSeedWorker])

  ## Folding

  @doc """
  The host projection's derived steps for `event`: one `step/4` per model
  in `models` whose inputs hold the event's struct. Called by the code
  `Oneiroi.Projection` generates, after the host's own fold.
  """
  @spec steps(Multi.t(), [module()], struct(), map()) :: Multi.t()
  def steps(multi, [], _event, _metadata), do: multi

  def steps(multi, models, %{__struct__: struct} = event, metadata) do
    Enum.reduce(models, multi, fn model, multi ->
      if struct in model.inputs(), do: step(multi, model, event, metadata), else: multi
    end)
  end

  @doc """
  Adds `model`'s fold of `input` to the host's multi, after what is
  already in it. `input` may be a function of the multi's changes so
  far, answering the input or nil, for a host whose row is the input.
  """
  @spec step(Multi.t(), module(), struct() | (map() -> struct() | nil), map()) :: Multi.t()
  def step(multi, model, input, metadata) do
    name = {:oneiroi_derived, model, System.unique_integer([:positive])}

    Multi.run(multi, name, fn repo, changes ->
      input = if is_function(input, 1), do: input.(changes), else: input
      {:ok, run(repo, model, input, metadata)}
    end)
  end

  defp run(_repo, _model, nil, _metadata), do: :none

  defp run(repo, model, input, metadata) do
    started = System.monotonic_time()

    case savepoint(repo, fn -> fold_input(repo, model, input, metadata) end) do
      {:ok, :none} ->
        :none

      {:ok, {kind, resident, version, keys}} ->
        :telemetry.execute(
          [:oneiroi, :derived, :fold],
          %{duration: System.monotonic_time() - started, keys: keys},
          %{model: model.name(), kind: kind}
        )

        {kind, model, resident, version}

      {:error, exception} ->
        failed(repo, model, input, metadata, exception)
    end
  end

  defp fold_input(repo, model, input, metadata) do
    case model.keys(input, repo) do
      :none ->
        :none

      {_resident, []} ->
        :none

      {resident, :all} ->
        {:dirty, resident, mark_dirty(repo, model, resident), 0}

      {resident, keys} ->
        lock(repo, model, resident)
        head = head(repo, model, resident)
        host = Map.get(metadata, :handler_name)
        number = Map.get(metadata, :event_number)

        if seen?(head, host, number) do
          :none
        else
          folded = fold_some(repo, model, resident, Enum.uniq(keys), input)
          version = write_head(repo, model, resident, head, position: {host, number})
          {:folded, resident, version, folded}
        end
    end
  end

  # A host model's rows are its host's, written beside this step: only
  # its head moves.
  defp fold_some(repo, model, resident, keys, input) do
    if host?(model), do: length(keys), else: fold_keys(repo, model, resident, keys, input)
  end

  # A redelivered event, at or below what this host already folded for
  # the model and resident, is passed over (apsu#79).
  defp seen?(%Head{positions: positions}, host, number)
       when is_binary(host) and is_integer(number),
       do: Map.get(positions || %{}, host, -1) >= number

  defp seen?(_head, _host, _number), do: false

  defp fold_keys(repo, model, resident, keys, input) do
    current = rows(repo, model, resident, keys)

    decided =
      Map.new(keys, fn key -> {key, model.fold(Map.get(current, key), input, repo)} end)

    recompute = for {key, :recompute} <- decided, do: key

    computed =
      if recompute == [], do: %{}, else: Map.new(model.compute(resident, recompute, repo))

    entries =
      Map.new(decided, fn
        {key, {:put, value}} -> {key, value}
        {key, :delete} -> {key, :deleted}
        {key, :recompute} -> {key, Map.get(computed, key, :deleted)}
      end)

    write_rows(repo, model, resident, entries)
    map_size(entries)
  end

  @doc false
  # Whether the model's durable values are its host's own rows.
  def host?(model),
    do: function_exported?(model, :durable, 0) and model.durable() == :host

  @doc false
  # The rows of `keys` at the model's version, `key => value`.
  def rows(repo, model, resident, keys) do
    field = model.key_field()
    version = model.model_version()

    repo.all(
      from(r in model.table(),
        where:
          r.resident_id == ^resident and field(r, ^field) in ^keys and
            r.model_version == ^version
      )
    )
    |> Map.new(&model.from_row/1)
  end

  @doc false
  # Upserts every value and deletes every `:deleted`.
  def write_rows(repo, model, resident, entries) do
    field = model.key_field()
    {deleted, kept} = Enum.split_with(entries, fn {_key, value} -> value == :deleted end)
    gone = Enum.map(deleted, &elem(&1, 0))

    if gone != [] do
      repo.delete_all(
        from(r in model.table(), where: r.resident_id == ^resident and field(r, ^field) in ^gone)
      )
    end

    kept
    |> Enum.map(fn {key, value} ->
      resident
      |> model.to_row(key, value)
      |> Map.merge(%{resident_id: resident, model_version: model.model_version()})
    end)
    |> Enum.chunk_every(500)
    |> Enum.each(fn rows ->
      repo.insert_all(model.table(), rows,
        on_conflict: {:replace_all_except, [:resident_id, field]},
        conflict_target: [:resident_id, field]
      )
    end)

    :ok
  end

  @doc false
  # Every writer of a model's rows for a resident takes this first, so a
  # fold and a seed batch never interleave (apsu#79).
  def lock(repo, model, resident) do
    repo.query!("SELECT pg_advisory_xact_lock(hashtext($1), hashtext($2))", [
      model.name(),
      resident
    ])

    :ok
  end

  @doc false
  def head(repo, model, resident) do
    name = model.name()
    repo.one(from(h in Head, where: h.model == ^name and h.resident_id == ^resident))
  end

  @doc false
  # Writes the head under the lock: the version moved by one, and the
  # changes given (`position: {host, number}`, `dirty_at:`, the seed's
  # fields). Answers the new version.
  def write_head(repo, model, resident, head, changes) do
    version = if head, do: head.version + 1, else: 1

    base =
      Map.merge(kept(head), %{
        model: model.name(),
        resident_id: resident,
        module: inspect(model),
        model_version: model.model_version(),
        version: version,
        positions: positions(head, Keyword.get(changes, :position)),
        updated_at: Clock.now()
      })

    row = Map.merge(base, Map.new(Keyword.delete(changes, :position)))

    repo.insert_all(Head, [row],
      on_conflict: {:replace_all_except, [:model, :resident_id]},
      conflict_target: [:model, :resident_id]
    )

    version
  end

  defp kept(nil), do: %{seed_cursor: nil, seed_started_at: nil, seeded_at: nil, dirty_at: nil}
  defp kept(head), do: Map.take(head, [:seed_cursor, :seed_started_at, :seeded_at, :dirty_at])

  defp positions(head, position) do
    held = (head && head.positions) || %{}

    case position do
      {host, number} when is_binary(host) and is_integer(number) -> Map.put(held, host, number)
      _none -> held
    end
  end

  # The step's own savepoint: a raise or a database error inside it rolls
  # back the step's statements alone, and the host's transaction goes on.
  defp savepoint(repo, fun) do
    repo.query!("SAVEPOINT oneiroi_derived")

    try do
      result = fun.()
      repo.query!("RELEASE SAVEPOINT oneiroi_derived")
      {:ok, result}
    rescue
      exception ->
        repo.query!("ROLLBACK TO SAVEPOINT oneiroi_derived")
        {:error, Error.caught(:apsu_derived_failed, :apsu_derived_step_raised, exception)}
    end
  end

  defp failed(repo, model, input, metadata, error) do
    resident = model.resident(input)

    facts = %{
      model: model.name(),
      event_number: Map.get(metadata, :event_number),
      event_type: inspect(input.__struct__),
      stream_id: Map.get(metadata, :stream_id),
      reason: error.cause
    }

    Logger.error(
      "derived model #{facts.model} could not fold event #{facts.event_number} " <>
        "(#{facts.event_type}, stream #{facts.stream_id}); its resident reads as stale " <>
        "until a reseed, and the host's event folded",
      Oneiroi.Error.metadata(error)
    )

    :telemetry.execute([:oneiroi, :derived, :failed], %{count: 1}, facts)

    if is_binary(resident), do: dirty_after(repo, model, resident), else: :none
  end

  defp dirty_after(repo, model, resident) do
    case savepoint(repo, fn -> mark_dirty(repo, model, resident) end) do
      {:ok, version} -> {:failed, model, resident, version}
      {:error, _again} -> {:failed, model, resident, nil}
    end
  end

  defp mark_dirty(repo, model, resident) do
    lock(repo, model, resident)
    write_head(repo, model, resident, head(repo, model, resident), dirty_at: Clock.now())
  end

  ## After the commit

  @doc """
  What the host's `after_update` calls once its transaction has
  committed: the memory layer is told of every derived write, and a
  dirty or failed model's reseed is queued. Never raises.
  """
  @spec committed(term()) :: :ok
  def committed(changes) when is_map(changes) do
    for {{:oneiroi_derived, _model, _n}, result} <- changes, do: after_commit(result)
    :ok
  rescue
    exception ->
      e = Error.caught(:apsu_derived_failed, :apsu_derived_after_commit_raised, exception)

      Logger.warning(
        "derived: the memory layer was not told of a commit",
        Oneiroi.Error.metadata(e)
      )

      :ok
  end

  def committed(_changes), do: :ok

  defp after_commit({:folded, model, resident, version}),
    do: Cache.invalidate(model.name(), resident, version)

  defp after_commit({kind, model, resident, version}) when kind in [:dirty, :failed] do
    Cache.invalidate(model.name(), resident, version || :infinity)
    reseed(model, resident)
  end

  defp after_commit(_none), do: :ok

  @doc """
  A host parked `event` (apsu#21): every model it derives whose resident
  the event names is marked dirty and reseeded, since its rows may now
  be missing the event as the host's are.
  """
  @spec parked([module()], struct() | nil) :: :ok
  def parked(models, event) do
    for model <- models, resident = event && model.resident(event), is_binary(resident) do
      dirty(model, resident)
    end

    :ok
  rescue
    exception ->
      e = Error.caught(:apsu_derived_failed, :apsu_derived_park_raised, exception)

      Logger.warning(
        "derived: a parked event's models were not marked",
        Oneiroi.Error.metadata(e)
      )

      :ok
  end

  @doc "Marks `model` dirty for `resident` in its own transaction, and queues the reseed."
  @spec dirty(module(), resident) :: :ok
  def dirty(model, resident) do
    version = Oneiroi.Scope.platform(fn -> mark_dirty(Oneiroi.Repo, model, resident) end)
    Cache.invalidate(model.name(), resident, version)
    reseed(model, resident)
  end

  @doc "Queues a reseed of `model` for `resident`: one at a time while one waits or runs."
  @spec reseed(module(), resident) :: :ok
  def reseed(model, resident) do
    _ =
      Jobs.enqueue(@seed_worker, %{"model" => inspect(model), "resident_id" => resident},
        unique: [
          period: :infinity,
          keys: [:model, :resident_id],
          states: [:available, :scheduled, :executing, :retryable]
        ]
      )

    :ok
  end

  ## Reading

  @doc """
  The values of `keys` for `resident`, `key => value`: memory first, then
  the durable rows; a key absent, stale, of an older model version or of
  a dirty resident is answered by `fallback` (the read path the model
  replaces, given those keys alone, answering `[{key, value}]`), and a
  reseed is queued. A key `fallback` does not answer is left out.
  """
  @spec fetch(module(), resident, [key], ([key] -> [{key, term()}])) :: %{key => term()}
  def fetch(model, resident, keys, fallback) do
    keys = Enum.uniq(keys)
    name = model.name()
    {hits, missing} = Cache.lookup(name, resident, keys, model.model_version())

    {found, stale} =
      case missing do
        [] -> {%{}, []}
        missing -> durable(model, resident, missing)
      end

    fell = if stale == [], do: %{}, else: Map.new(fallback.(stale))
    if stale != [], do: reseed(model, resident)

    :telemetry.execute(
      [:oneiroi, :derived, :read],
      %{
        hit_memory: map_size(hits),
        hit_durable: map_size(found),
        stale: length(stale),
        fallback: map_size(fell)
      },
      %{model: name}
    )

    hits |> Map.merge(found) |> Map.merge(fell)
  end

  # One resident-scoped transaction: the head, then the keys' rows. A
  # dirty or absent head makes every key stale; a clean one's rows are
  # put in memory at its version.
  defp durable(model, resident, keys) do
    repo = Oneiroi.Repo

    {head, rows} =
      Oneiroi.Scope.resident(resident, fn ->
        if host?(model),
          do: host_read(repo, model, resident, keys),
          else: own_read(repo, model, resident, keys)
      end)

    case head do
      %Head{dirty_at: nil, version: version} ->
        Cache.store(model.name(), resident, version, model.model_version(), rows)
        {rows, Enum.reject(keys, &Map.has_key?(rows, &1))}

      _dirty_or_none ->
        {%{}, keys}
    end
  end

  # The head before the values: a commit between the two reads leaves
  # values newer than the version they are put in memory at, which the
  # commit's own marker then replaces; never values older than it.
  defp own_read(repo, model, resident, keys),
    do: {head(repo, model, resident), rows(repo, model, resident, keys)}

  # A host model's values and its head in one statement, so one snapshot:
  # its host's rows, each carrying the head joined beside it. A resident
  # with no head yet (none of her events folded since the model was
  # added), or with no rows, reads at version 0, below any commit's mark.
  defp host_read(repo, model, resident, keys) do
    name = model.name()

    rows =
      model.durable_query(resident, keys)
      |> join(:left, [], h in Head, on: h.model == ^name and h.resident_id == ^resident)
      |> select_merge([..., h], %{
        oneiroi_head_version: h.version,
        oneiroi_head_dirty_at: h.dirty_at
      })
      |> repo.all()

    head =
      case rows do
        [%{oneiroi_head_version: version, oneiroi_head_dirty_at: dirty_at} | _]
        when is_integer(version) ->
          %Head{version: version, dirty_at: dirty_at}

        _none ->
          %Head{version: 0, dirty_at: nil}
      end

    values =
      rows
      |> Enum.map(&Map.drop(&1, [:oneiroi_head_version, :oneiroi_head_dirty_at]))
      |> model.from_durable()
      |> Map.new()

    {head, values}
  end

  ## Seeding and verifying

  @doc """
  One seed batch of `model` for `resident` in its own transaction, under
  the lock a fold takes: the next page of values read from the tables
  and written over the rows, and the cursor moved. Answers `:more` or
  `:done`. At the end the model is seeded, its older versions' rows go,
  and the dirty mark is cleared unless it was set after this pass
  began, in which case the pass starts over.
  """
  @spec seed_batch(module(), resident, pos_integer()) :: :more | :done
  def seed_batch(model, resident, limit) do
    repo = Oneiroi.Repo
    started = System.monotonic_time()

    {status, version, written} =
      Oneiroi.Scope.platform(fn ->
        lock(repo, model, resident)
        head = head(repo, model, resident)
        fresh? = is_nil(head) or is_nil(head.seed_started_at)
        began = if fresh?, do: Clock.now(), else: head.seed_started_at
        cursor = if fresh?, do: nil, else: decode_cursor(head.seed_cursor)
        {pairs, next} = model.seed(resident, cursor, limit, repo)
        if pairs != [], do: write_rows(repo, model, resident, Map.new(pairs))
        seeded(repo, model, resident, head, began, next, length(pairs))
      end)

    :telemetry.execute(
      [:oneiroi, :derived, :seed],
      %{duration: System.monotonic_time() - started, keys: written},
      %{model: model.name(), done: status == :done}
    )

    Cache.invalidate(model.name(), resident, version)
    status
  end

  defp seeded(repo, model, resident, head, began, :done, written) do
    current = model.model_version()

    unless host?(model) do
      repo.delete_all(
        from(r in model.table(),
          where: r.resident_id == ^resident and r.model_version != ^current
        )
      )
    end

    dirty_at = head && head.dirty_at

    if dirty_at && DateTime.compare(dirty_at, began) == :gt do
      # Dirtied while this pass ran: what it wrote before the mark may
      # predate it, so the pass starts over.
      {:more, write_head(repo, model, resident, head, seed_cursor: nil, seed_started_at: nil),
       written}
    else
      version =
        write_head(repo, model, resident, head,
          seed_cursor: nil,
          seed_started_at: nil,
          seeded_at: Clock.now(),
          dirty_at: nil
        )

      {:done, version, written}
    end
  end

  defp seeded(repo, model, resident, head, began, next, written) do
    version =
      write_head(repo, model, resident, head,
        seed_cursor: Jason.encode!(next),
        seed_started_at: began
      )

    {:more, version, written}
  end

  defp decode_cursor(nil), do: nil
  defp decode_cursor(text), do: Jason.decode!(text)

  @doc """
  Compares one page of the resident's rows with the tables, under the
  lock: `{:ok, next}`, or `{:drift, keys}` naming the keys that differ.
  """
  @spec verify_page(module(), resident, term() | nil, pos_integer()) ::
          {:ok, term() | :done} | {:drift, [key]}
  def verify_page(model, resident, cursor, limit) do
    if host?(model), do: {:ok, :done}, else: verify_own(model, resident, cursor, limit)
  end

  defp verify_own(model, resident, cursor, limit) do
    repo = Oneiroi.Repo

    Oneiroi.Scope.platform(fn ->
      lock(repo, model, resident)
      {pairs, next} = model.seed(resident, cursor, limit, repo)
      expected = Map.new(pairs)
      held = rows(repo, model, resident, Map.keys(expected))
      drift = for {key, value} <- expected, Map.get(held, key) != value, do: key
      if drift == [], do: {:ok, next}, else: {:drift, drift}
    end)
  end

  @doc "The model a head row names, or nil when no such model is loaded."
  @spec model_named(String.t()) :: module() | nil
  def model_named(module) when is_binary(module) do
    # The name is one this module wrote (`inspect(model)` on a head row
    # or a seed job's args), so the atoms it can make are bounded.
    model = Module.concat([module])
    if Code.ensure_loaded?(model) and function_exported?(model, :fold, 3), do: model
  end
end
