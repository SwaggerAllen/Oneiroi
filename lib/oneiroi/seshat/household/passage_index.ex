defmodule Oneiroi.Seshat.Store.HousePassage do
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
  A shared, disposable vector projection. The canonical view supplies
  both the text and the allow-list of stamps for every nearest query.
  """
  import Ecto.Query
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Index
  alias Oneiroi.Nisaba
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.PassageSplitter
  alias Oneiroi.Seshat.Store.HousePassage

  def model, do: Config.fetch!(:kumbukumbu, :embedding_model)
  def chunks(r), do: PassageSplitter.chunk(r.text, Config.fetch!(:seshat, :chunk_chars))

  defp stamp(r) do
    :crypto.hash(
      :sha256,
      :erlang.term_to_binary({r.unit, r.revision, r.projection, r.domains, model(), chunks(r)})
    )
    |> Base.encode16(case: :lower)
  end

  def rebuild(id) do
    actor = Actor.new(:resident, id)

    with {:ok, w, rows} <- Units.load(actor) do
      eligible = Units.allowed(id, rows, Audience.audience("dyad", id))
      search(id, actor, w, eligible, :index)
    end
  end

  def search(id, actor, w, rows, query) do
    processor = Audience.audience("processor", model())
    eligible = Units.allowed(id, rows, processor)

    status =
      :global.trans({{__MODULE__, w.id}, self()}, fn ->
        refresh(id, actor, w.id, eligible, {processor, query == :index})
      end)

    {vector, state} = query_vector(id, actor, query, status)
    eligible = Units.allowed(id, eligible, processor)
    lookup(w.id, eligible, vector, state)
  end

  defp lookup(house, rows, {:paragraphs, vectors}, status) do
    results =
      for {vector, n} <- Enum.with_index(vectors, 1),
          valid?(vector),
          {unit, i, distance} <- nearest(house, rows, vector),
          do: {unit, n, i, distance}

    matches = Enum.group_by(results, &elem(&1, 0), fn {_, n, i, d} -> {n, i, d} end)
    {matches, if(Enum.all?(vectors, &valid?/1), do: status, else: :degraded)}
  end

  defp lookup(house, rows, vector, state) do
    if is_nil(vector) or valid?(vector) do
      scores =
        nearest(house, rows, vector)
        |> Enum.reduce(%{}, fn {key, i, d}, acc -> Map.put_new(acc, key, {i, 1 - d}) end)

      {scores, state}
    else
      {%{}, :degraded}
    end
  end

  defp valid?(v), do: is_list(v) and length(v) == Config.fetch!(:kumbukumbu, :embedding_width)

  defp query_vector(id, actor, {:text, text}, status) do
    case Nisaba.embed(id, model(), [text], actor) do
      {:ok, %{vectors: [v]}} -> {v, status}
      _ -> {nil, :degraded}
    end
  end

  defp query_vector(_, _, :index, status), do: {nil, status}
  defp query_vector(_, _, nil, _), do: {nil, :degraded}
  defp query_vector(_, _, vector, state), do: {vector, state}

  defp refresh(id, actor, house, rows, {processor, full?}) do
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

    missing = Enum.reject(rows, &(stamp(&1) in have))
    results = Enum.map(missing, &index(id, actor, &1, processor))

    if :degraded in results do
      :degraded
    else
      units = Enum.map(rows, & &1.unit)

      Scope.platform(fn ->
        Repo.delete_all(
          from(p in HousePassage,
            where: p.house == ^house and (^full? or p.unit in ^units) and p.stamp not in ^stamps
          )
        )
      end)

      :ready
    end
  end

  defp index(id, actor, row, processor) do
    batches =
      PassageSplitter.batches(
        chunks(row),
        Config.fetch!(:seshat, :embed_batch_inputs),
        Config.fetch!(:seshat, :embed_batch_chars)
      )

    result =
      Enum.reduce_while(batches, [], fn texts, acc ->
        with {:ok, _, current} <- Units.load(actor),
             [fresh] <- Enum.filter(current, &(&1.unit == row.unit and stamp(&1) == stamp(row))),
             [_] <- Units.allowed(id, [fresh], processor),
             {:ok, vectors} <- embed(id, actor, row, texts) do
          {:cont, acc ++ vectors}
        else
          _ -> {:halt, :degraded}
        end
      end)

    write(row, result)
  end

  defp embed(id, actor, row, texts) do
    call = Ecto.UUID.generate()
    price = Nisaba.catalog_model(model())
    tokens = Enum.sum(Enum.map(texts, &Index.tokens/1))

    record = %{
      processor: inspect(Config.fetch!(:nisaba, :provider)),
      model: model(),
      purpose: "house passage search and common recall",
      payer: id,
      unit: row.unit,
      revision: row.revision,
      labels: row.labels,
      decision: row.decision,
      estimated_tokens: tokens,
      estimated_nanos: if(price, do: price.input_nanos * tokens),
      retention:
        "seshat_house_passage, platform scope. Recheck membership, participants and policy on access. No vector export. Replace on model, revision or label change. Rebuild from house files."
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

  defp write(_, :degraded), do: :degraded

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

  defp nearest(_, _, nil), do: []

  defp nearest(house, rows, vector) do
    stamps = Enum.map(rows, &stamp/1)
    projections = Enum.uniq(Enum.map(rows, & &1.projection))
    limit = Config.fetch!(:kumbukumbu, :index_considered)

    Scope.platform(fn ->
      Repo.all(
        from(p in HousePassage,
          where:
            p.house == ^house and p.stamp in ^stamps and p.model == ^model() and
              p.projection in ^projections,
          order_by: [asc: cosine_distance(p.embedding, ^vector), asc: p.position, asc: p.unit],
          limit: ^limit,
          select: {p.unit, p.position, cosine_distance(p.embedding, ^vector)}
        )
      )
    end)
  end
end
