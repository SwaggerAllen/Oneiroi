defmodule Oneiroi.Kumbukumbu.CommonRecall do
  @moduledoc """
  The shared, bounded selection over canonical records already admitted by the
  current audience. The ranker receives no private plane or unverified source
  words. It neither writes retrieval facts nor learns from them.
  """

  alias Oneiroi.Kumbukumbu.Index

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
    terms = terms(query)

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

  defp score(candidate, query) do
    matches = MapSet.intersection(terms(candidate.excerpt), query)
    lexical = MapSet.size(matches) / max(MapSet.size(query), 1)
    explicit = if Enum.any?(candidate.evidence, &(&1.origin == "cited")), do: 1.0, else: 0.0

    origins =
      if lexical > 0 or is_number(candidate.semantic),
        do: Enum.uniq([%{origin: "similarity", path: []} | candidate.evidence]),
        else: candidate.evidence

    %{
      candidate: candidate,
      score: max(lexical, max(candidate.semantic || 0, explicit)),
      origins: origins
    }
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
        cost = entry.candidate |> line() |> Index.tokens()

        if lines < budget.lines and spent + cost <= budget.tokens,
          do: {[entry | kept], over, spent + cost, lines + 1},
          else: {kept, [entry | over], spent, lines}
      end)

    {Enum.reverse(kept), Enum.reverse(over), spent}
  end
end
