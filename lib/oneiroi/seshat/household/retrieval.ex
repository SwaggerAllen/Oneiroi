defmodule Oneiroi.Seshat.Household.Retrieval do
  @moduledoc "The household's source adapter for deliberate search and common recall."
  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.CommonRecall.Candidate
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

  def ambient(id, slug, audience, vector) when is_list(vector) or is_nil(vector),
    do: ambient(id, slug, audience, {:paragraphs, [vector]})

  def ambient(id, slug, audience, {:paragraphs, _} = query) do
    actor = Actor.new(:resident, id)

    with {:ok, w, rows} <- Units.load(actor),
         [_ | _] = allowed <- admitted(id, rows, audience) do
      {matches, status} = PassageIndex.search(id, actor, w, allowed, query)

      allowed = current(actor, id, allowed, audience) |> Enum.filter(&(&1.state == "classified"))

      candidates =
        for r <- allowed do
          chunks = PassageIndex.chunks(r)

          %Candidate{
            citation: r.citation,
            revision: r.revision,
            labels: r.labels,
            kind: r.kind,
            source: r.text,
            excerpt: String.slice(List.first(chunks, r.text), 0, 320),
            passages: passages(r, chunks, Map.get(matches, r.unit, [])),
            detail: "#{r.author} · #{r.at} · current",
            pair: pair(id, slug, r, audience),
            evidence:
              [%{origin: "workspace", unit: r.unit, decision: r.decision, path: []}] ++
                participation(r, id, allowed)
          }
        end

      {candidates, status}
    else
      _ -> {[], :ready}
    end
  end

  defp passages(row, chunks, matches) do
    Enum.group_by(matches, &elem(&1, 0), fn {_, i, distance} ->
      %{
        target: row.citation,
        version: row.revision,
        chunk: i + 1,
        distance: distance,
        text: Enum.at(chunks, i)
      }
    end)
  end

  defp participation(row, id, rows) do
    for r <- rows,
        r.path == row.path and r.author_id == id,
        uniq: true,
        do: %{origin: "authored", path: [], target: r.citation}
  end

  defp pair(id, slug, %{kind: "shared", author_id: id, source: source}, audience) do
    with [^slug, rest] <- String.split(source, ":", parts: 2),
         [file, pin] <- String.split(rest, "@", parts: 2),
         %{target: target} <-
           CommonRecall.metadata(id, String.replace_suffix(file, ".md", "") <> "@" <> pin),
         {:ok, tree} <- Repos.snapshot_at({:resident, id}, pin),
         text when is_binary(text) <- Repos.at({:resident, id}, tree, file) do
      {target, audience.kind == "dyad", source}
    else
      _ -> nil
    end
  end

  defp pair(_, _, _, _), do: nil
end
