defmodule Oneiroi.Seshat.Household.Retrieval do
  @moduledoc "The household's source adapter for deliberate search and common recall."
  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.PassageIndex
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.SimaQian.Repos

  def payer(%Actor{kind: :resident, id: id}, _), do: id

  def payer(%Actor{id: account}, w) do
    residents = for m <- w.members, m.kind == "resident", do: m.id
    Enum.find(Gaia.witnessed_residents(account), &(&1 in residents))
  end

  def readable(nil, rows, %{kind: "dyad"}),
    do: Enum.filter(rows, &(&1.state in ["unclassified", "conflicting"]))

  def readable(nil, _, _), do: []

  def readable(id, rows, audience) do
    {classified, others} = Enum.split_with(rows, &(&1.state == "classified"))
    dyad = Audience.audience("dyad", id)
    read = Units.decide(id, classified, dyad)
    readable = MapSet.new(read.allowed)
    classified = Enum.filter(classified, &MapSet.member?(readable, &1.unit))
    decision = if audience == dyad, do: read, else: Units.decide(id, classified, audience)
    allowed = MapSet.new(decision.allowed)

    visible =
      for r <- classified, MapSet.member?(allowed, r.unit), do: Map.put(r, :decision, decision.id)

    if audience.kind == "dyad" and audience.id == id do
      visible ++ for r <- others, r.state != "unresolved", do: Map.put(r, :decision, read.id)
    else
      visible
    end
  end

  def decision(id, audience) do
    case Units.load(Actor.new(:resident, id)) do
      {:ok, _, rows} -> Units.decide(id, rows, audience).id
      _ -> Units.decide(id, [], audience).id
    end
  end

  def available?(id, audience) do
    case Units.load(Actor.new(:resident, id)) do
      {:ok, _, rows} -> admitted(id, rows, audience || Audience.audience("dyad", id)) != []
      _ -> false
    end
  end

  defp admitted(id, rows, audience) do
    dyad = Audience.audience("dyad", id)
    readable = Units.allowed(id, rows, dyad)
    if audience == dyad, do: readable, else: Units.allowed(id, readable, audience)
  end

  def current(actor, id, rows, audience) do
    case Units.load(actor) do
      {:ok, _, live} ->
        keys = MapSet.new(rows, &{&1.house, &1.unit, &1.revision, &1.labels})

        current =
          Enum.filter(live, &MapSet.member?(keys, {&1.house, &1.unit, &1.revision, &1.labels}))

        readable(id, current, audience)

      _ ->
        []
    end
  end

  @empty %{
    house: nil,
    head: nil,
    actor: nil,
    candidates: [],
    status: :ready,
    units: %{},
    lookup: %{}
  }

  @doc """
  The house's part of one turn (seshat#199): its units loaded once, at the
  head they were read at, outside any transaction; the units admitted to
  `audience` as candidates; whether every one the processor may index
  has its vectors (`:degraded` while any waits for the worker); and the
  processor-eligible units and the lookup the turn's passage reads,
  citations and recheck reuse. No provider call and no lock.
  """
  def turn(id, slug, audience) do
    actor = Actor.new(:resident, id)
    audience = audience || Audience.audience("dyad", id)

    case Units.load_head(actor) do
      {:ok, w, rows, head} ->
        allowed = admitted(id, rows, audience)
        eligible = Units.allowed(id, allowed, PassageIndex.processor())
        pairs = pairs(id, slug, allowed, audience)
        status = PassageIndex.status(w, eligible)
        if status == :degraded, do: HouseIndexWorker.queue_house(w)

        %{
          @empty
          | house: w,
            head: head,
            actor: actor,
            candidates: Enum.map(allowed, &candidate(&1, id, allowed, pairs)),
            status: status,
            units: Map.new(eligible, &{&1.unit, &1}),
            lookup: Units.lookup(rows)
        }

      _ ->
        @empty
    end
  end

  @doc "House targets and the meaning status for a receiving audience, as `turn/3` reads them."
  def ambient(id, slug, audience, _query) do
    house = turn(id, slug, audience)
    {house.candidates, house.status}
  end

  @doc """
  The nearest passages to `vector` of the units the turn admitted
  (`admitted`, their citations), as recall hits: the vectors already
  there, read by the stamps of the turn's one load.
  """
  def nearest(%{house: nil}, _vector, _admitted, _limit), do: []

  def nearest(house, vector, admitted, limit) do
    rows = for {_, r} <- house.units, MapSet.member?(admitted, r.citation), do: r

    if rows != [] and PassageIndex.valid?(vector) do
      for {unit, i, distance} <- PassageIndex.nearest(house.house.id, rows, vector, limit),
          r = house.units[unit],
          do: %{
            target: r.citation,
            version: r.revision,
            chunk: i + 1,
            distance: distance,
            text: Enum.at(PassageIndex.chunks(r), i)
          }
    else
      []
    end
  end

  @doc "House targets' metadata from the turn's one load, as `Units.metadata/2` gives it."
  def metadata(%{lookup: lookup}, targets), do: Units.metadata_from(lookup, targets)

  @doc """
  The turn's load, kept while the house's head has not moved; read again
  once if it has. A member who can no longer read the house keeps no
  lookup, so every house target answers unlabelled and is dropped.
  """
  def recheck(%{house: nil} = house), do: house

  def recheck(%{head: head} = house) do
    case Units.head(house.actor) do
      {:ok, ^head} ->
        house

      _ ->
        case Units.load_head(house.actor) do
          {:ok, w, rows, now} -> %{house | house: w, head: now, lookup: Units.lookup(rows)}
          _ -> %{house | lookup: %{}, units: %{}}
        end
    end
  end

  defp candidate(r, id, allowed, pairs) do
    chunks = PassageIndex.chunks(r)

    %Candidate{
      citation: r.citation,
      revision: r.revision,
      labels: r.labels,
      kind: r.kind,
      source: r.text,
      excerpt: String.slice(List.first(chunks, r.text), 0, 320),
      detail: "#{r.author} · #{r.at} · current",
      pair: pairs[r.unit],
      evidence:
        [%{origin: "workspace", unit: r.unit, decision: r.decision, path: []}] ++
          participation(r, id, allowed)
    }
  end

  defp participation(row, id, rows) do
    for r <- rows,
        r.path == row.path and r.author_id == id,
        uniq: true,
        do: %{origin: "authored", path: [], target: r.citation}
  end

  # Her own promoted snapshots, each paired with its source when the
  # source's pinned revision still loads (seshat#192): their pins placed in
  # one batch (seshat#197), the old revision read only for her own.
  defp pairs(id, slug, rows, audience) do
    own =
      for %{kind: "shared", author_id: ^id, source: source} = r <- rows,
          [^slug, rest] <- [String.split(source, ":", parts: 2)],
          [file, pin] <- [String.split(rest, "@", parts: 2)],
          do: {r, file, pin, String.replace_suffix(file, ".md", "") <> "@" <> pin}

    metas =
      if own == [], do: %{}, else: CommonRecall.metadata_many(id, for({_, _, _, k} <- own, do: k))

    for {r, file, pin, key} <- own,
        %{target: target} <- [metas[key]],
        {:ok, tree} <- [Repos.snapshot_at({:resident, id}, pin)],
        text when is_binary(text) <- [Repos.at({:resident, id}, tree, file)],
        into: %{},
        do: {r.unit, {target, audience.kind == "dyad", r.source}}
  end
end
