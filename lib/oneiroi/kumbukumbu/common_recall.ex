defmodule Oneiroi.Kumbukumbu.CommonRecall do
  @moduledoc """
  The shared, bounded selection over canonical records already admitted by the
  current audience. The ranker receives no private plane or unverified source
  words. It neither writes retrieval facts nor learns from them.
  """

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.EdgeTables
  alias Oneiroi.Kumbukumbu.Index
  alias Oneiroi.Kumbukumbu.Store
  alias Oneiroi.Scope

  defmodule Candidate do
    @moduledoc false
    @enforce_keys [:citation, :kind, :excerpt, :revision, :labels]
    defstruct @enforce_keys ++ [evidence: [], semantic: nil]

    @type origin :: %{origin: String.t(), path: [map()] | nil}

    @type t :: %__MODULE__{
            citation: String.t(),
            kind: String.t(),
            excerpt: String.t(),
            revision: term(),
            labels: term(),
            evidence: [origin()],
            semantic: float() | nil
          }
  end

  @doc "Join owner-resolved aliases and topic evidence only onto currently admitted canonical rows."
  def supplied(rows, origins) do
    Enum.map(rows, fn row ->
      added =
        for %{target: t, origin: origin} = route <- origins,
            t == row.citation,
            origin in ["topic", "workspace", "people", "authored"],
            do: Map.drop(route, [:target])

      %{row | evidence: Enum.uniq(row.evidence ++ added)}
    end)
  end

  @doc "Bounded guesses within the existing ranked allocation (kumbukumbu#179)."
  def limits do
    %{
      ranked: %{
        lines:
          min(
            Config.fetch!(:kumbukumbu, :common_memory_lines),
            Config.fetch!(:kumbukumbu, :index_lines)
          ),
        tokens:
          min(
            Config.fetch!(:kumbukumbu, :common_memory_tokens),
            Config.fetch!(:kumbukumbu, :index_tokens)
          )
      },
      explored: %{
        lines: Config.fetch!(:kumbukumbu, :explore_lines),
        tokens: Config.fetch!(:kumbukumbu, :explore_tokens)
      },
      min_score: Config.fetch!(:kumbukumbu, :common_memory_relevance_threshold) / 100,
      kind_window: 7
    }
  end

  @doc "Source turns, with no texts, read in one resident-scoped batch."
  def labels(id, refs) do
    Scope.resident(id, fn ->
      Store.recall_labels(Enum.uniq(refs -- [nil]) |> Enum.reject(&is_nil/1))
    end)
    |> Enum.group_by(&elem(&1, 0), &label/1)
    |> Map.new(fn {ref, labels} -> {ref, Enum.uniq(labels)} end)
  end

  @doc "A scene inherits every turn in its range. Unresolved ranges receive no labels."
  def scene_labels(id, scenes) do
    pairs = Enum.uniq(for s <- scenes, do: {s.from_turn, s.to_turn})

    Scope.resident(id, fn -> Store.scene_labels(pairs) end)
    |> Enum.group_by(fn [a, b | _] -> {a, b} end, fn [_, _, key, account, sealed, person, domain] ->
      label({nil, key, account, sealed, person, domain, nil})
    end)
    |> Map.new(fn {range, labels} -> {range, Enum.uniq(labels)} end)
  end

  defp label({_, _, account, sealed, _, _, _}) when is_nil(account) or sealed,
    do: %{"kind" => "private"}

  defp label({_, _, _, _, nil, nil, _}), do: %{"kind" => "common_room"}
  defp label({_, _, _, _, person, domain, _}), do: %{"domain" => domain, "person" => person}

  @doc "Reject missing labels and out-of-room words before ranking. Recheck all sources against the receiving audience."
  def admit(id, rows, room, audience) do
    rows = Enum.filter(rows, &in_room?(&1.labels, room))
    inputs = for row <- rows, do: %{id: row.citation, labels: audience_labels(row.labels)}
    allowed = Audience.decide_for(id, inputs, audience, :hard).allowed |> MapSet.new()
    Enum.filter(rows, &MapSet.member?(allowed, &1.citation))
  end

  def in_room?([_ | _] = labels, room) do
    Enum.all?(labels, fn
      %{"kind" => "common_room"} ->
        true

      %{"person" => p, "domain" => d} when is_binary(p) and is_binary(d) ->
        room == %{person: p, domain: d}

      _ ->
        false
    end)
  end

  def in_room?(_, _), do: false

  defp audience_labels(labels) do
    case for(%{"person" => p, "domain" => d} <- labels, do: %{person: p, domain: d}) do
      [] -> :common_room
      pairs -> pairs
    end
  end

  @doc "Read only learned connections between admitted endpoints, after the established cutover."
  def connect(id, slug, rows, seeds) do
    if EdgeTables.refold_swapped?() and seeds != [] do
      edges = Scope.resident(id, fn -> Store.record_edges(seeds) end)
      links = Enum.group_by(edges, & &1.destination)

      Enum.map(rows, &linked(&1, slug, links))
    else
      rows
    end
  end

  defp linked(row, slug, links) do
    target = String.replace_prefix(row.citation, slug <> ":", "")

    paths =
      for edge <- Map.get(links, target, []),
          do: %{
            origin: "learned",
            weight: edge.w,
            path: [
              %{
                "type" => "memory",
                "label" => "learned",
                "from" => edge.source,
                "to" => target
              }
            ]
          }

    %{row | evidence: row.evidence ++ paths}
  end

  @type budget :: %{lines: non_neg_integer(), tokens: non_neg_integer()}
  @type limits :: %{
          ranked: budget(),
          explored: budget(),
          min_score: float(),
          kind_window: pos_integer()
        }

  @doc """
  Select from audience-approved canonical candidates and a drawn list.
  Draws do not receive a rank or a consideration solely by being drawn.
  """
  @spec select(String.t(), [Candidate.t()], [Candidate.t()], MapSet.t(), limits()) :: map()
  def select(query, candidates, draw, carried, limits) do
    terms = {terms(query), String.downcase(String.trim(query))}

    scored =
      candidates
      |> eligible(carried)
      |> Enum.map(&score(&1, terms))
      |> Enum.sort_by(&{-&1.score, &1.candidate.citation})

    {above, below} = Enum.split_with(scored, &(&1.score >= limits.min_score))
    {ranked, over, ranked_tokens} = take(opportunities(above, limits.kind_window), limits.ranked)

    already = MapSet.union(carried, MapSet.new(ranked, & &1.candidate.citation))

    {explored, _over, explore_tokens} =
      draw
      |> eligible(already)
      |> Enum.map(&%{candidate: &1, score: nil, origins: [%{origin: "random", path: []}]})
      |> take(limits.explored)

    explored_targets = MapSet.new(explored, & &1.candidate.citation)

    near_misses =
      (Enum.map(below, &Map.put(&1, :reason, :below_threshold)) ++
         Enum.map(over, &Map.put(&1, :reason, :budget)))
      |> Enum.reject(&MapSet.member?(explored_targets, &1.candidate.citation))

    %{
      ranked: ranked,
      explored: explored,
      near_misses: near_misses,
      considered: Enum.map(scored, & &1.candidate.citation),
      ranked_tokens: ranked_tokens,
      explore_tokens: explore_tokens,
      semantic?: Enum.any?(scored, &is_number(&1.candidate.semantic))
    }
  end

  @doc "The full costed line; an excerpt cannot forge a second ranked line."
  @spec line(Candidate.t()) :: String.t()
  def line(%Candidate{} = candidate) do
    excerpt = String.replace(candidate.excerpt, ~r/\s+/u, " ")
    "#{candidate.kind} #{candidate.citation} — #{excerpt}"
  end

  defp eligible(candidates, excluded) do
    available = Enum.reject(candidates, &MapSet.member?(excluded, &1.citation))
    by_citation = Enum.group_by(available, & &1.citation)

    available
    |> Enum.uniq_by(& &1.citation)
    |> Enum.map(&combine(Map.fetch!(by_citation, &1.citation)))
  end

  defp combine(matches) do
    canonical = Enum.min_by(matches, &{&1.kind, &1.revision, &1.excerpt})
    evidence = matches |> Enum.flat_map(& &1.evidence) |> Enum.uniq() |> Enum.sort()

    semantic =
      matches |> Enum.map(& &1.semantic) |> Enum.reject(&is_nil/1) |> Enum.max(fn -> nil end)

    %{canonical | evidence: evidence, semantic: semantic}
  end

  defp score(candidate, {query, phrase}) do
    matches = MapSet.intersection(terms(candidate.excerpt), query)
    coverage = MapSet.size(matches) / max(MapSet.size(query), 1)

    lexical =
      if coverage == 1 and not String.contains?(String.downcase(candidate.excerpt), phrase),
        do: 0.95,
        else: coverage

    explicit =
      Enum.reduce(candidate.evidence, 0.0, fn
        %{origin: "cited"}, _ ->
          1.0

        %{origin: "topic", score: score}, best when is_number(score) and score <= 1 ->
          max(score, best)

        _, best ->
          best
      end)

    origins =
      if lexical > 0 or is_number(candidate.semantic),
        do: Enum.uniq([%{origin: "similarity", path: []} | candidate.evidence]),
        else: candidate.evidence

    %{
      candidate: candidate,
      score: max(lexical, max(candidate.semantic || 0, explicit)) + pull(candidate.evidence),
      origins: origins
    }
  end

  defp pull(evidence) do
    case for(%{weight: w} <- evidence, do: w) do
      [] -> 0.0
      weights -> Enum.sum(weights) * Config.fetch!(:kumbukumbu, :edge_lambda_percent) / 100
    end
  end

  defp terms(text) do
    ~r/[\p{L}\p{N}]{2,}/u
    |> Regex.scan(String.downcase(text))
    |> MapSet.new(&hd/1)
  end

  # Give a bounded share of the first opportunities to distinct kinds
  # that cleared the same relevance bar. The rest stay in score order.
  defp opportunities(above, window) do
    firsts = above |> Enum.uniq_by(& &1.candidate.kind) |> Enum.take(window)
    firsts ++ (above -- firsts)
  end

  defp take(scored, budget) do
    {kept, over, spent, _lines} =
      Enum.reduce(scored, {[], [], 0, 0}, fn entry, {kept, over, spent, lines} ->
        cost = Index.tokens(line(entry.candidate) <> if(lines == 0, do: "", else: "\n"))

        if lines < budget.lines and spent + cost <= budget.tokens,
          do: {[entry | kept], over, spent + cost, lines + 1},
          else: {kept, [entry | over], spent, lines}
      end)

    {Enum.reverse(kept), Enum.reverse(over), spent}
  end
end
