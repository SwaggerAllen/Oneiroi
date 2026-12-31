defmodule Oneiroi.Seshat.Household.Retrieval do
  @moduledoc "The household's source adapter for deliberate search and common recall."
  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.PassageIndex
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian

  def payer(%Actor{kind: :resident, id: id}, _), do: id

  def payer(%Actor{id: account}, w) do
    residents = for m <- w.members, m.kind == "resident", do: m.id
    Enum.find(Gaia.witnessed_residents(account), &(&1 in residents))
  end

  @doc """
  Whether the house has a unit for her recall: a member's house is read
  with no audience decision (kumbukumbu/domains#3), so any current,
  citable unit counts, classified or not.
  """
  def available?(id) do
    case Units.load(Actor.new(:resident, id)) do
      {:ok, _, rows} -> Units.reachable(rows) != []
      _ -> false
    end
  end

  @doc "Those of `rows` still current in the house as it stands now: the same unit, revision and labels."
  def current(actor, rows) do
    case Units.load(actor) do
      {:ok, _, live} ->
        keys = MapSet.new(rows, &{&1.house, &1.unit, &1.revision, &1.labels})
        Enum.filter(live, &MapSet.member?(keys, {&1.house, &1.unit, &1.revision, &1.labels}))

      _ ->
        []
    end
  end

  @empty %{
    house: nil,
    head: nil,
    actor: nil,
    id: nil,
    candidates: [],
    status: :ready,
    gone: false
  }

  @doc """
  The house's part of one turn (seshat/household#4, seshat/household#5):
  the house and its head, read outside any transaction; her own
  promoted snapshots as candidates, classified or not, with no audience
  decision (kumbukumbu/retrieval#3), so which of a snapshot and its
  source represents them is decided before any evidence (seshat#192);
  and whether every unit her recall reaches has its vectors (`:degraded`
  while any waits for the worker). Every other unit is read from its
  row where the turn's evidence names it (`named/3`, `nearest/4`,
  `metadata/2`), never the house whole. No provider call and no lock.
  `audience` is the turn's, which decides nothing here but whether her
  own promoted snapshots pair in her dyad.
  """
  def turn(id, slug, audience) do
    actor = Actor.new(:resident, id)

    case Units.space_head(actor) do
      {:ok, %{slug: house_slug} = w, head} when is_binary(house_slug) ->
        own = cited(Workspace.house_units_authored(w.id, id, "shared"), house_slug)
        pairs = pairs(id, slug, own, audience)
        status = PassageIndex.status_reached(w)
        if status == :degraded, do: HouseIndexWorker.queue_house(w)
        mine = Workspace.house_units_authored_at(w.id, id, Enum.uniq(Enum.map(own, & &1.path)))

        %{
          @empty
          | house: w,
            head: head,
            actor: actor,
            id: id,
            candidates:
              Enum.map(own, &candidate(&1, id, cited(mine[&1.path] || [], house_slug), pairs)),
            status: status
        }

      # An unnamed house has no unit her recall reaches; its ledger
      # references still answer.
      {:ok, w, head} ->
        %{@empty | house: w, head: head, actor: actor, id: id}

      _refused ->
        @empty
    end
  end

  defp cited(rows, slug), do: Enum.map(rows, &Workspace.house_unit_cite(&1, slug))

  @doc """
  The units her recall reaches that `targets` name, as candidates with
  their words, past `excluded` (citations): read from their rows
  (seshat/household#5), with her units at the same paths for her
  participation.
  """
  def named(%{house: nil}, _targets, _excluded), do: []
  def named(%{gone: true}, _targets, _excluded), do: []

  def named(%{house: w, id: id}, targets, excluded) do
    skip = MapSet.new(excluded)

    rows =
      for r <- cited(Workspace.house_units_named(w, targets), w.slug),
          r.state != "unresolved" and is_binary(r.citation),
          not MapSet.member?(skip, r.citation),
          do: r

    mine = Workspace.house_units_authored_at(w.id, id, Enum.uniq(Enum.map(rows, & &1.path)))

    for r <- rows do
      %{candidate(r, id, cited(mine[r.path] || [], w.slug), %{}) | words: r.text}
    end
  end

  @doc "House targets and the meaning status for a receiving audience, every unit loaded: a test's view of the house whole."
  def ambient(id, slug, audience, _query) do
    actor = Actor.new(:resident, id)

    case Units.load_head(actor) do
      {:ok, w, rows, _head} ->
        allowed = Units.reachable(rows)
        pairs = pairs(id, slug, allowed, audience)
        {Enum.map(allowed, &candidate(&1, id, allowed, pairs)), PassageIndex.status(w, allowed)}

      _ ->
        {[], :ready}
    end
  end

  @doc """
  The nearest passages to `vector` of the units her recall reaches past
  `excluded` (citations), as recall hits: the vectors already there,
  read by the stamps the unit rows hold (seshat/household#5).
  """
  def nearest(%{house: nil}, _vector, _excluded, _limit), do: []
  def nearest(%{gone: true}, _vector, _excluded, _limit), do: []

  def nearest(%{house: w}, vector, excluded, limit) do
    if PassageIndex.valid?(vector) do
      prefix = "house/#{w.slug}:"

      keys =
        for "house/" <> _ = c <- excluded,
            String.starts_with?(c, prefix),
            do: String.replace_prefix(c, prefix, "")

      found = PassageIndex.nearest_reached(w.id, keys, vector, limit)
      units = Workspace.house_units_by_unit(w.id, Enum.uniq(Enum.map(found, &elem(&1, 0))))

      for {unit, i, distance} <- found,
          r = units[unit],
          r = Workspace.house_unit_cite(r, w.slug),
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

  @doc "House targets' metadata, as `Units.metadata/2` gives it, read from the rows they name."
  def metadata(%{house: nil}, targets), do: Units.metadata_from(%{}, targets)
  def metadata(%{gone: true}, targets), do: Units.metadata_from(%{}, targets)

  def metadata(%{house: w}, targets),
    do:
      Units.metadata_from(
        Units.lookup(cited(Workspace.house_units_named(w, targets), w.slug)),
        targets
      )

  @doc """
  The turn's house, kept while she may still read it; its head moved on
  when the house has. Its rows are read as they stand at each read, so
  nothing is loaded again. A member who can no longer read the house
  keeps nothing, so every house target answers unlabelled and is
  dropped.
  """
  def recheck(%{house: nil} = house), do: house

  def recheck(%{head: head} = house) do
    case Units.head(house.actor) do
      {:ok, ^head} -> house
      {:ok, now} -> %{house | head: now}
      _ -> %{house | gone: true}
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
        [%{origin: "workspace", unit: r.unit, path: []}] ++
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
          {file, pin} when is_binary(pin) <- [Ref.split_pin(rest)],
          do: {r, file, pin, String.replace_suffix(file, ".md", "") <> "@" <> pin}

    metas =
      if own == [],
        do: %{},
        else: Kumbukumbu.common_recall_metadata_many(id, for({_, _, _, k} <- own, do: k))

    for {r, file, pin, key} <- own,
        %{target: target} <- [metas[key]],
        {:ok, tree} <- [SimaQian.repo_snapshot_at({:resident, id}, pin)],
        text when is_binary(text) <- [SimaQian.repo_at({:resident, id}, tree, file)],
        into: %{},
        do: {r.unit, {target, is_nil(audience), r.source}}
  end
end
