defmodule Oneiroi.Seshat.Household.HousePassage do
  @moduledoc false
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_passage" do
    field(:house, :string)
    field(:stamp, :string)
    field(:unit, :string)
    field(:revision, :string)
    field(:model, :string)
    field(:labels, {:array, :map})
    field(:position, :integer)
    field(:projection, :integer)
    field(:embedding, Pgvector.Ecto.Vector)
  end
end

defmodule Oneiroi.Seshat.Household.PassageIndex do
  @moduledoc """
  A shared, disposable vector projection of a house's current units,
  classified or not (seshat/household#4). Only the house index worker writes it, off the turn
  (`Oneiroi.Seshat.Household.HouseIndexWorker`), a bounded pass at a time that
  stops at its first failed call; a turn or a search reads only the
  vectors already there, by the stamps of the units it has just loaded
  and admitted, and says degraded while any of them is missing. No
  house-wide lock is held and no provider call is made for house words
  on a turn's path.
  """
  import Ecto.Query
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.HousePassage
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Workspace

  def model, do: Config.fetch!(:kumbukumbu, :embedding_model)
  def chunks(r), do: Workspace.house_unit_chunks(r)

  @doc "A unit's passages' key: its unit, revision, projection, domains, model and chunks (`Workspace.house_unit_stamp/1`, which its row stores)."
  def stamp(r), do: Workspace.house_unit_stamp(r)

  @doc """
  One bounded pass for the house of the resident `id`, who pays it
  (seshat/household#4): the current units with no vectors at their stamp, taken
  while their passages fit `SESHAT_HOUSE_INDEX_PARTS` (the first always),
  each rechecked and recorded before its call. The house is loaded once
  for the pass, and before each call its head alone is read, the units
  loaded again only when it has moved. A unit edited, restricted or
  withheld since the pass began is skipped with no call, and the pass
  goes on and says more waits. No domain policy is read before a unit's
  words are sent: the embedding provider is no audience
  (kumbukumbu/domains#5). `{:ok, %{house:, more:}}` where `more`
  says units still wait; `{:error, :degraded}` at the first failed call,
  every vector already written kept; her refusal when she can no longer
  read the house. A pass that leaves nothing waiting drops the rows no
  eligible unit's stamp names.
  """
  def pass(id) do
    actor = Actor.new(:resident, id)

    with {:ok, w, rows, head} <- Units.load_head(actor) do
      eligible = Units.reachable(rows)
      {batch, rest} = bounded(missing(w.id, eligible))

      case index_all(id, actor, batch, {head, rows}) do
        {:gone, refused} -> refused
        outcome -> finish(outcome, w.id, eligible, rest)
      end
    end
  end

  defp finish(:degraded, _house, _eligible, _rest),
    do: {:error, Error.new(:seshat_index_failed, :seshat_house_index_pass)}

  # A unit skipped as it changed: the next pass reads the house afresh.
  defp finish(:skipped, house, _eligible, _rest), do: {:ok, %{house: house, more: true}}

  defp finish(:ready, house, eligible, rest) do
    if rest == [], do: prune(house, eligible)
    {:ok, %{house: house, more: rest != []}}
  end

  @doc "Passes until none waits: the worker's work done at once, for a rebuild."
  def rebuild(id) do
    case pass(id) do
      {:ok, %{more: true}} -> rebuild(id)
      {:ok, _} -> {%{}, :ready}
      {:error, %{site: :seshat_house_index_pass}} -> {%{}, :degraded}
      _ -> {%{}, :ready}
    end
  end

  defp bounded(missing) do
    parts = Config.fetch!(:seshat, :house_index_parts)

    {taken, _, rest} =
      Enum.reduce(missing, {[], 0, []}, fn row, {taken, used, rest} ->
        n = length(chunks(row))

        if rest == [] and (taken == [] or used + n <= parts),
          do: {[row | taken], used + n, rest},
          else: {taken, used, [row | rest]}
      end)

    {Enum.reverse(taken), Enum.reverse(rest)}
  end

  defp index_all(id, actor, rows, seen) do
    rows
    |> Enum.reduce_while(%{state: :ready, seen: seen}, fn row, acc ->
      case index(id, actor, row, acc.seen) do
        {:ready, seen} -> {:cont, %{acc | seen: seen}}
        {:skipped, seen} -> {:cont, %{state: :skipped, seen: seen}}
        stop -> {:halt, stop}
      end
    end)
    |> case do
      %{state: state} -> state
      stop -> stop
    end
  end

  @doc """
  Whether every one of `rows` (current units) has its vectors: `:ready`, or `:degraded`, a pass then queued for the
  house by the caller. One read of the stamps present; nothing is embedded.
  """
  def status(_house, []), do: :ready

  def status(%{id: house}, rows), do: if(missing(house, rows) == [], do: :ready, else: :degraded)

  @doc """
  `status/2` for every unit her recall reaches in the house, read from
  the unit rows (seshat/household#5) rather than a load of the house.
  """
  def status_reached(%{id: house}) do
    if Workspace.house_units_waiting?(house, &missing(house, &1)),
      do: :degraded,
      else: :ready
  end

  @doc "A deliberate search's meaning half: its query embedded once, searched against the vectors there."
  def search(id, actor, w, rows, query) do
    eligible = Units.reachable(rows)
    status = status(w, eligible)
    {vector, state} = query_vector(id, actor, query, status)
    lookup(w.id, eligible, vector, state)
  end

  defp lookup(house, rows, vector, state) do
    if is_nil(vector) or valid?(vector) do
      # A search she asks for reads exactly (apsu#83): a house is read by
      # its admitted stamps alone, a set the size of its eligible units.
      limit = Config.fetch!(:kumbukumbu, :index_considered)

      scores =
        house
        |> exact(rows, vector, limit)
        |> Enum.reduce(%{}, fn {key, i, d}, acc -> Map.put_new(acc, key, {i, 1 - d}) end)

      {scores, state}
    else
      {%{}, :degraded}
    end
  end

  defp exact(_house, [], _vector, _limit), do: []
  defp exact(_house, _rows, nil, _limit), do: []

  defp exact(house, rows, vector, limit) do
    keys = {Enum.map(rows, &stamp/1), Enum.uniq(Enum.map(rows, & &1.projection))}
    Scope.platform(fn -> passages(house, vector, keys, limit, false) end)
  end

  @doc "Whether `v` is a vector of the platform's width."
  def valid?(v), do: is_list(v) and length(v) == Config.fetch!(:kumbukumbu, :embedding_width)

  defp query_vector(id, actor, {:text, text}, status) do
    case Nisaba.embed(id, model(), [text], actor) do
      {:ok, %{vectors: [v]}} -> {v, status}
      _ -> {nil, :degraded}
    end
  end

  defp query_vector(_, _, nil, _), do: {nil, :degraded}
  defp query_vector(_, _, vector, state), do: {vector, state}

  defp missing(_house, []), do: []

  # A unit with no words has no passages, so nothing waits for it.
  defp missing(house, rows), do: waiting(house, Enum.reject(rows, &(chunks(&1) == [])))

  defp waiting(_house, []), do: []

  defp waiting(house, rows) do
    stamps = Enum.map(rows, &stamp/1)
    projections = Enum.uniq(Enum.map(rows, & &1.projection))

    have =
      Scope.platform(fn ->
        Repo.all(
          from(p in HousePassage,
            where:
              p.house == ^house and p.stamp in ^stamps and p.model == ^model() and
                p.projection in ^projections,
            select: p.stamp,
            distinct: true
          )
        )
      end)
      |> MapSet.new()

    Enum.reject(rows, &MapSet.member?(have, stamp(&1)))
  end

  defp prune(house, rows) do
    stamps = Enum.map(rows, &stamp/1)

    Scope.platform(fn ->
      Repo.delete_all(
        from(p in HousePassage, where: p.house == ^house and p.stamp not in ^stamps)
      )
    end)
  end

  # Each batch rechecks the unit against the house as it stands, and
  # writes its processing record, before its call.
  # `seen` is the pass's one load and the head it was read at.
  defp index(id, actor, row, seen) do
    Library.passage_splitter_batches(
      chunks(row),
      Config.fetch!(:seshat, :embed_batch_inputs),
      Config.fetch!(:seshat, :embed_batch_chars)
    )
    |> Enum.reduce_while({:ok, [], seen}, fn texts, {:ok, acc, seen} ->
      case batch(id, actor, row, texts, seen) do
        {:ok, vectors, seen} -> {:cont, {:ok, acc ++ vectors, seen}}
        stop -> {:halt, stop}
      end
    end)
    |> case do
      {:ok, vectors, seen} -> {write(row, vectors), seen}
      stop -> stop
    end
  end

  defp batch(id, actor, row, texts, seen) do
    with {:ok, {_head, current} = seen} <- recheck(actor, seen) do
      fresh = Enum.filter(current, &(&1.unit == row.unit and stamp(&1) == stamp(row)))

      case Units.reachable(fresh) do
        [admitted] -> embedded(embed(id, actor, admitted, texts), seen)
        _changed -> {:skipped, seen}
      end
    end
  end

  defp embedded({:ok, vectors}, seen), do: {:ok, vectors, seen}
  defp embedded(_failed, _seen), do: :degraded

  # The house's head alone, the units loaded again only when it moved.
  defp recheck(actor, {head, rows}) do
    case Units.head(actor) do
      {:ok, ^head} -> {:ok, {head, rows}}
      {:ok, _moved} -> reload(actor)
      refused -> {:gone, refused}
    end
  end

  defp reload(actor) do
    case Units.load_head(actor) do
      {:ok, _w, rows, head} -> {:ok, {head, rows}}
      refused -> {:gone, refused}
    end
  end

  defp embed(id, actor, row, texts) do
    call = Ecto.UUID.generate()
    price = Nisaba.catalog_model(model())
    tokens = Enum.sum(Enum.map(texts, &Kumbukumbu.index_tokens/1))

    record = %{
      processor: inspect(Config.fetch!(:nisaba, :provider)),
      model: model(),
      purpose: "house passage search and common recall",
      payer: id,
      unit: row.unit,
      revision: row.revision,
      labels: row.labels,
      estimated_tokens: tokens,
      estimated_nanos: if(price, do: price.input_nanos * tokens),
      retention:
        "seshat_house_passage, platform scope. Recheck membership and participants on access. No vector export. Replace on model, revision or label change. Rebuild from house files."
    }

    Scope.platform(fn ->
      Repo.insert_all("seshat_house_processing", [
        %{call: call, house: row.house, at: Clock.now(), record: record}
      ])
    end)

    with {:ok, %{vectors: vs, usage: usage}} <- Nisaba.embed(id, model(), texts, actor) do
      Scope.platform(fn ->
        Repo.update_all(from(p in "seshat_house_processing", where: p.call == ^call),
          set: [cost_nanos: usage.cost_nanos]
        )
      end)

      width = Config.fetch!(:kumbukumbu, :embedding_width)

      if length(vs) == length(texts) and Enum.all?(vs, &(length(&1) == width)),
        do: {:ok, vs},
        else: :degraded
    end
  end

  defp write(row, vectors) do
    base =
      Map.merge(Map.take(row, [:house, :unit, :labels, :revision, :projection]), %{
        stamp: stamp(row),
        model: model()
      })

    entries =
      Enum.with_index(vectors, fn vector, i ->
        Map.merge(base, %{position: i, embedding: Pgvector.new(vector)})
      end)

    Scope.platform(fn ->
      Repo.insert_all(HousePassage, entries,
        on_conflict: :replace_all,
        conflict_target: [:house, :stamp, :position]
      )
    end)

    :ready
  end

  @doc """
  The nearest passages of `rows` to `vector`, `{unit, position, distance}`,
  read from the passage table alone by the stamps the caller admitted,
  through its background index where it may be (apsu#83), bounded on a
  turn's path (`Oneiroi.Apsu.Nearest.bounded/3`).
  """
  def nearest(_house, _rows, nil, _limit), do: []
  def nearest(_house, [], _vector, _limit), do: []

  def nearest(house, rows, vector, limit) do
    stamps = Enum.map(rows, &stamp/1)
    projections = Enum.uniq(Enum.map(rows, & &1.projection))

    Scope.platform(fn ->
      Nearest.bounded(
        fn ->
          Nearest.nearest(
            "seshat_house_passage_hnsw",
            limit,
            &passages(house, vector, {stamps, projections}, limit, &1),
            set: length(stamps)
          )
        end,
        [],
        "house passage read"
      )
    end)
  end

  @doc """
  The nearest passages to `vector` of every unit her recall reaches in
  the house `house` past `excluded` (their cite keys), `{unit,
  position, distance}`: the stamps are the unit rows' own
  (seshat/household#5), read in the statement, never a list the turn
  built from the house whole; bounded as `nearest/4`.
  """
  def nearest_reached(house, excluded, vector, limit) do
    {stored, computed} = Workspace.house_units_stamps(house, excluded)
    set = Workspace.house_units_count(house, excluded)

    Scope.platform(fn ->
      Nearest.bounded(
        fn ->
          Nearest.nearest(
            "seshat_house_passage_hnsw",
            limit,
            &reached(house, vector, {stored, computed}, limit, &1),
            set: set
          )
        end,
        [],
        "house passage read"
      )
    end)
  end

  defp reached(house, vector, {stored, computed}, limit, approximate) do
    candidates =
      from(p in HousePassage,
        where:
          p.house == ^house and p.model == ^model() and p.projection == 1 and
            (p.stamp in subquery(stored) or p.stamp in ^computed),
        select: %{
          unit: p.unit,
          position: p.position,
          distance: cosine_distance(p.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates),
        order_by: [c.distance, c.position, c.unit],
        limit: ^limit,
        select: {c.unit, c.position, c.distance}
      ),
      Nearest.savepoint()
    )
  end

  @doc false
  def passages(house, vector, {stamps, projections}, limit, approximate) do
    candidates =
      from(p in HousePassage,
        where:
          p.house == ^house and p.model == ^model() and p.stamp in ^stamps and
            p.projection in ^projections,
        select: %{
          unit: p.unit,
          position: p.position,
          distance: cosine_distance(p.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates),
        order_by: [c.distance, c.position, c.unit],
        limit: ^limit,
        select: {c.unit, c.position, c.distance}
      ),
      Nearest.savepoint()
    )
  end
end
