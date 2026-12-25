defmodule Oneiroi.Kumbukumbu.Retrieval.CommonRecall do
  @moduledoc """
  The shared, bounded selection over canonical records already admitted by the
  current audience. The ranker receives no private plane or unverified source
  words. It neither writes retrieval facts nor learns from them.
  """

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Audience.Domains
  alias Oneiroi.Kumbukumbu.Edges.EdgeTables
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Kumbukumbu.Store
  alias Oneiroi.Scope

  # The scene ranges one statement reads: labels and the restating check
  # are read a bounded batch at a time over a long history.
  @ranges_per_statement 250

  defmodule Candidate do
    @moduledoc false
    @enforce_keys [:citation, :kind, :excerpt, :revision, :labels]
    defstruct @enforce_keys ++
                [
                  evidence: [],
                  semantic: nil,
                  lineage: nil,
                  source: nil,
                  words: nil,
                  path: nil,
                  pair: nil,
                  detail: nil,
                  passages: %{},
                  hits: [],
                  corrections: []
                ]

    @type origin :: %{origin: String.t(), path: [map()] | nil}

    @type t :: %__MODULE__{
            citation: String.t(),
            kind: String.t(),
            excerpt: String.t(),
            source: String.t() | nil,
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

  @doc "Bounded guesses within the existing ranked allocation (kumbukumbu#236)."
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

  # The source turns one label statement names: a turn's records may
  # name thousands, and one IN list of them all grew with her history.
  @refs_per_statement 1_000

  @doc "Source turns, with no texts, read in resident-scoped batches of a bounded size, one row a turn."
  def labels(id, refs) do
    refs
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.chunk_every(@refs_per_statement)
    |> Enum.flat_map(fn batch -> Scope.resident(id, fn -> Store.recall_labels(batch) end) end)
    |> Enum.group_by(&elem(&1, 0), &label/1)
    |> Map.new(fn {ref, labels} -> {ref, Enum.uniq(labels)} end)
  end

  @doc "A scene inherits every turn in its range. Unresolved ranges receive no labels."
  def scene_labels(id, scenes) do
    pairs = Enum.uniq(for s <- scenes, do: {s.from_turn, s.to_turn})

    # A bounded batch of ranges a statement, each its own transaction, so
    # no statement or checkout grows with the resident's whole history.
    pairs
    |> Enum.chunk_every(@ranges_per_statement)
    |> Enum.flat_map(fn batch -> Scope.resident(id, fn -> Store.scene_labels(id, batch) end) end)
    |> Enum.group_by(fn [a, b | _] -> {a, b} end, fn [_, _, key, account, sealed, person, domain] ->
      label({nil, key, account, sealed, person, domain})
    end)
    |> Map.new(fn {range, labels} -> {range, Enum.uniq(labels)} end)
  end

  @doc """
  Each range's bounds, `{from_turn, to_turn} => [session_key, first,
  last]`, read as `scene_labels/2` reads its ranges: a bounded batch a
  statement, each its own transaction. An unresolved range is absent.
  """
  def scene_bounds(id, scenes) do
    for(s <- scenes, do: {s.from_turn, s.to_turn})
    |> Enum.uniq()
    |> Enum.chunk_every(@ranges_per_statement)
    |> Enum.flat_map(fn batch -> Scope.resident(id, fn -> Store.scene_bounds(id, batch) end) end)
    |> Map.new(fn [a, b, key, first, last] -> {{a, b}, [key, first, last]} end)
  end

  @doc """
  The keys of the `{key, from_turn, to_turn, terms}` checks whose every
  term is a word in the range's messages, read in resident-scoped
  queries of a bounded batch of ranges each, returning no words.
  """
  def covered_terms(_id, []), do: MapSet.new()

  def covered_terms(id, checks) do
    checks
    |> Enum.chunk_every(@ranges_per_statement)
    |> Enum.flat_map(fn batch -> Scope.resident(id, fn -> Store.covered_terms(id, batch) end) end)
    |> MapSet.new()
  end

  @doc """
  One page of her nearest transcript passages past their doors
  (kumbukumbu#247), in today's order, with the cursor of the next page,
  or nil when none is left: the nearest `limit` times
  `KUMBUKUMBU_PASSAGE_OVERFETCH` of her passages, then the doors and
  ordinals of those alone; `{:error, _}` when the read's statement
  timeout cancelled one. `approximate` defaults to whether the index is
  there to use.
  """
  def passage_page(id, vector, limit, cursor, approximate \\ nil) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    fetch = limit * Config.fetch!(:kumbukumbu, :passage_overfetch)

    Scope.resident(id, fn ->
      approximate = if is_nil(approximate), do: Store.passage_index?(), else: approximate
      Store.passage_page(id, vector, model, fetch, cursor, approximate)
    end)
  end

  @doc """
  Runs `fun`, a paragraph's whole passage read answering `{:ok, result}`
  or `{:error, _}` (`kumbukumbu_passages_timed_out`), under `KUMBUKUMBU_PASSAGE_TIMEOUT_MS` a
  statement (kumbukumbu#247). A timeout leaves the transaction it joined
  usable, so the turn goes on without transcript passages.
  """
  def bounded_passages(id, limit, fun) do
    ms = Config.fetch!(:kumbukumbu, :passage_timeout_ms)
    fetch = limit * Config.fetch!(:kumbukumbu, :passage_overfetch)
    Scope.resident(id, fn -> Store.passage_bounded(ms, Store.passage_index?(), fetch, fun) end)
  end

  @doc """
  The messages of the turns named outright (a citation, a supplied origin
  or a chunk hit), read in one resident-scoped batch. No turn is found by
  its words (kumbukumbu#236).
  """
  def target_turns(_id, []), do: []
  def target_turns(id, targets), do: Scope.resident(id, fn -> Store.target_turns(id, targets) end)

  defp label({_, _, account, sealed, _, _}) when is_nil(account) or sealed,
    do: %{"kind" => "private"}

  defp label({_, _, _, _, nil, nil}), do: %{"kind" => "common_room"}
  defp label({_, _, _, _, person, domain}), do: %{"domain" => domain, "person" => person}

  @doc """
  Reject missing labels and out-of-room words before ranking. Recheck all
  sources against the receiving audience. A house target is checked
  against its current revision and labels: `house`, the turn's one load
  of them by target (seshat#199), or read here when none is given.
  """
  def admit(id, rows, room, audience, house \\ nil) do
    rows = Enum.filter(rows, &classified?(&1.labels))
    cached = for %{citation: "house/" <> _ = ref, revision: _} <- rows, do: ref
    current = if is_map(house), do: house, else: metadata_many(id, cached)
    rows = Enum.filter(rows, &current?(&1, current))
    inputs = for row <- rows, do: %{id: row.citation, labels: audience_labels(row.labels)}
    authorized(rows, room, Audience.decide_for(id, inputs, audience, :hard))
  end

  defp current?(%{citation: "house/" <> _ = ref, revision: rev, labels: labels}, current),
    do: match?(%{revision: ^rev, labels: ^labels}, current[ref])

  defp current?(_, _), do: true

  defp classified?([_ | _] = labels) do
    Enum.all?(labels, fn
      %{"kind" => "common_room"} -> true
      %{"person" => p, "domain" => d} -> is_binary(p) and is_binary(d)
      _ -> false
    end)
  end

  defp classified?(_), do: false

  @doc """
  Whether a record with these labels may be embedded for recall by
  meaning (kumbukumbu#246): classified, and nothing private, sealed or
  unlabelled among them. The query still admits each record per turn.
  """
  def embeddable?(labels), do: classified?(labels)

  @doc "Keep only allowed rows whose every off-room domain has an explicit grant."
  def authorized(rows, room, decision) do
    allowed = MapSet.new(decision.allowed)

    Enum.filter(rows, fn row ->
      MapSet.member?(allowed, row.citation) and classified?(row.labels) and
        Enum.all?(row.labels, fn label ->
          match?(%{"person" => "house/" <> _}, label) or in_room?([label], room) or
            granted?(label, decision)
        end)
    end)
  end

  defp granted?(%{"person" => p, "domain" => d}, decision),
    do: Audience.explicit_grant?(decision, %{person: p, domain: d})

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
    Enum.map(labels, fn
      %{"kind" => "common_room"} -> %{person: "*", domain: "common-room"}
      %{"person" => p, "domain" => d} -> %{person: p, domain: d}
    end)
  end

  def inventory(id), do: Scope.resident(id, &Store.recall_inventory/0)

  def metadata(id, target) do
    owner = Config.fetch!(:kumbukumbu, :records)

    if Code.ensure_loaded?(owner) and function_exported?(owner, :recall_metadata, 2),
      do: owner.recall_metadata(id, target)
  end

  @doc "`metadata/2` for many targets, keyed by target, in one batch where the owner reads one."
  def metadata_many(_id, []), do: %{}

  def metadata_many(id, targets) do
    owner = Config.fetch!(:kumbukumbu, :records)
    targets = Enum.uniq(targets)

    # Only reads: they share one transaction and set the scope once
    # (apsu#69, kumbukumbu#198). The owner opens that transaction itself,
    # since only it knows which of its reads go to the repository over
    # HTTP and must not be made with a connection held.
    if Code.ensure_loaded?(owner) and function_exported?(owner, :recall_metadata_many, 2),
      do: owner.recall_metadata_many(id, targets),
      else: Scope.batch(fn -> Map.new(targets, &{&1, metadata(id, &1)}) end)
  end

  @doc """
  The keys of `metas` (target => metadata) that `permitted?/4` would allow,
  decided in one audience decision rather than one per target.
  """
  def permitted_keys(id, metas, room, audience) do
    {labelled, open} =
      Enum.split_with(metas, fn {_key, meta} -> is_map(meta) and is_map_key(meta, :labels) end)

    sealed = for {key, %{sealed: true}} <- labelled, into: MapSet.new(), do: key

    rows =
      for {key, meta} <- labelled, key not in sealed, do: %{citation: key, labels: meta.labels}

    open
    |> Enum.reject(fn {_key, meta} -> match?(%{sealed: true}, meta) end)
    |> MapSet.new(&elem(&1, 0))
    |> MapSet.union(MapSet.new(admit(id, rows, room, audience), & &1.citation))
  end

  @doc "The record endpoints an evidence route names, for a batched `metadata_many/2`."
  def route_endpoints(evidence), do: evidence |> endpoints() |> Enum.uniq()

  def permitted?(_, %{sealed: true}, _, _), do: false

  def permitted?(id, %{labels: labels}, room, audience) do
    admit(id, [%{citation: "target", labels: labels}], room, audience) != []
  end

  def permitted?(_, _, _, _), do: true

  defp reference(%{evidence: %{lineage: lineage}}) when is_binary(lineage),
    do: "lineage:" <> lineage

  defp reference(%{target: target, stage: "used", evidence: %{pin: pin}}) when is_binary(pin),
    do: target <> "@" <> pin

  defp reference(use), do: use.target

  # Every fact her own turn earned is kept at canonical grain: the turn
  # already passed each record's own boundary when it reached it, and every
  # later read rechecks what it shows (`visible/3`, janus#151).
  def prepare(id, key, _turn, uses) do
    refs =
      uses
      |> Enum.reject(&(&1.stage == "feedback"))
      |> Enum.map(&reference/1)
      |> Enum.filter(&is_binary/1)

    routes = Enum.flat_map(uses, &route_endpoints(&1[:evidence]))

    # Every record and route endpoint read in one batch and decided in one
    # audience decision (kumbukumbu#198): a fact whose record or route the
    # current policy no longer admits is dropped (case 36). Her own
    # account of use stays, under its own audience (kumbukumbu#220).
    lookup = metadata_many(id, Enum.uniq(refs ++ routes))
    allowed = permitted_keys(id, lookup, Domains.current(id, key), Audience.audience("dyad", id))

    for u <- uses,
        keep?(u, allowed, lookup),
        own_account?(u) or Enum.all?(route_endpoints(u[:evidence]), &MapSet.member?(allowed, &1)),
        meta = Map.get(lookup, reference(u)) || %{} do
      evidence = Map.merge(Map.delete(meta, :target), Map.get(u, :evidence) || %{})
      current = Map.get(meta, :target, u.target)
      target = stable(current, evidence[:lineage])

      evidence =
        if evidence[:lineage],
          do: evidence |> Map.put(:resolved, current) |> Map.put_new(:requested, u.target),
          else: evidence

      u |> Map.put(:target, target) |> Map.put(:evidence, evidence)
    end
  end

  defp keep?(%{target: "house/" <> _, stage: "used"} = u, allowed, _),
    do: admitted?(reference(u), allowed)

  defp keep?(%{target: "house/" <> _ = ref, stage: stage}, allowed, lookup)
       when stage in ["read", "returned"],
       do: admitted?(ref, allowed) or lookup[ref][:state] in ["unclassified", "conflicting"]

  defp keep?(u, allowed, _), do: own_account?(u) or admitted?(reference(u), allowed)

  defp own_account?(%{stage: stage}), do: stage in ["feedback", "used"]
  defp own_account?(_use), do: false

  defp admitted?(ref, allowed) when is_binary(ref), do: MapSet.member?(allowed, ref)
  defp admitted?(_ref, _allowed), do: true

  defp stable(target, nil), do: target
  defp stable(_, lineage), do: "lineage:" <> lineage

  def visible({:account, _}, id, rows) when is_binary(id) do
    audience = Audience.audience("dyad", id)
    keys = Enum.flat_map(rows, &[&1.target | route_endpoints(&1[:evidence])])
    allowed = permitted_keys(id, metadata_many(id, keys), nil, audience)

    Enum.filter(rows, fn row ->
      MapSet.member?(allowed, row.target) and
        Enum.all?(route_endpoints(row[:evidence]), &MapSet.member?(allowed, &1))
    end)
  end

  def visible(_, _, rows), do: rows

  def routes_allowed?(id, evidence, room, audience) do
    case route_endpoints(evidence) do
      [] ->
        true

      keys ->
        allowed = permitted_keys(id, metadata_many(id, keys), room, audience)
        Enum.all?(keys, &MapSet.member?(allowed, &1))
    end
  end

  defp endpoints(rows) when is_list(rows), do: Enum.flat_map(rows, &endpoints/1)

  defp endpoints(row) when is_map(row) and not is_struct(row) do
    Enum.flat_map(row, fn
      {k, target}
      when k in [:from, :to, :source, :target, "from", "to", "source", "target"] and
             is_binary(target) ->
        [target]

      {k, lineage} when k in [:lineage, "lineage"] and is_binary(lineage) ->
        ["lineage:" <> lineage]

      {_, nested} ->
        endpoints(nested)
    end)
  end

  defp endpoints(_), do: []

  def display(id, "lineage:" <> _ = key), do: metadata(id, key)[:target] || key
  def display(id, rows) when is_list(rows), do: Enum.map(rows, &display(id, &1))

  def display(id, row) when is_map(row) and not is_struct(row),
    do: Map.new(row, fn {key, value} -> {display(id, key), display(id, value)} end)

  def display(_, value), do: value

  @doc "Read only learned connections between admitted endpoints, after the established cutover."
  def connect(id, slug, rows, seeds) do
    if EdgeTables.refold_swapped?() and seeds != [] do
      keys =
        Map.new(rows, fn row ->
          name = String.replace_prefix(row.citation, slug <> ":", "")
          {name, stable(name, row.lineage)}
        end)

      starts = for name <- seeds, do: Map.fetch!(keys, name)
      edges = Scope.resident(id, fn -> Store.record_edges(starts) end)
      links = Enum.group_by(edges, & &1.destination)

      Enum.map(rows, &linked(&1, slug, links))
    else
      rows
    end
  end

  defp linked(row, slug, links) do
    target = stable(String.replace_prefix(row.citation, slug <> ":", ""), row.lineage)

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
    select_many([{query, candidates}], draw, carried, limits)
  end

  @doc "Merge the nearest admitted chunks across owners before grouping by record."
  def with_chunks(rows, hits, limit) do
    present = MapSet.new(rows, & &1.citation)

    # A hit counts toward the bound only for a record this selection has.
    grouped =
      hits
      |> Enum.filter(&MapSet.member?(present, &1.target))
      |> Enum.sort_by(&{&1.distance, &1.chunk, &1.target})
      |> Enum.take(limit)
      |> Enum.group_by(& &1.target)

    Enum.map(rows, &attach_chunks(&1, grouped[&1.citation]))
  end

  defp attach_chunks(row, nil), do: row

  defp attach_chunks(row, [best | _] = matches) do
    pairs =
      for hit <- matches,
          do: %{version: hit.version, chunk: hit.chunk, similarity: 1 - hit.distance}

    %{row | semantic: 1 - best.distance, hits: pairs, excerpt: String.slice(best.text, 0, 480)}
  end

  @doc "Rank separately, then spend the one allocation in message order (kumbukumbu#231)."
  def select_many(queries, draw, carried, limits) do
    lists = Enum.with_index(queries, 1) |> Enum.map(&rank_query(&1, carried))

    queues =
      Enum.map(lists, fn entries ->
        entries
        |> Enum.take_while(&(&1.score >= limits.min_score))
        |> opportunities(limits.kind_window)
      end)

    all = List.flatten(lists)
    by_record = Enum.group_by(all, & &1.candidate.citation)
    {placed, seen, spent} = rounds(queues, {[], carried, 0}, limits.ranked)
    ranked = placed |> Enum.reverse() |> Enum.map(&merge_record(&1, by_record))

    {explored, _, cost} =
      draw
      |> eligible(seen)
      |> Enum.map(&%{candidate: &1, score: nil, origins: [%{origin: "random", path: []}]})
      |> take(limits.explored)

    returned = MapSet.union(seen, MapSet.new(explored, & &1.candidate.citation))

    # Considered is what some evidence scored (kumbukumbu#242): a record
    # in the admitted set that nothing reached is no near-miss and no
    # considered fact, or every turn would write one for each record.
    strongest =
      all
      |> Enum.filter(&scored?/1)
      |> Enum.sort_by(&order/1)
      |> Enum.uniq_by(& &1.candidate.citation)

    misses =
      for entry <- strongest, entry.candidate.citation not in returned do
        reason = if entry.score < limits.min_score, do: :below_threshold, else: :budget
        Map.put(merge_record(entry, by_record), :reason, reason)
      end

    %{
      ranked: ranked,
      explored: explored,
      near_misses: misses,
      considered: Enum.map(strongest, & &1.candidate.citation),
      ranked_tokens: spent,
      explore_tokens: cost,
      semantic?: Enum.any?(all, &is_number(&1.candidate.semantic)),
      run: run_record(queries, queues, ranked, strongest, by_record, seen)
    }
  end

  defp rank_query({{_query, candidates}, n}, carried) do
    candidates
    |> eligible(carried)
    |> Enum.map(fn c ->
      pairs = Enum.map(c.hits, &Map.put(&1, :paragraph, n))
      score(c) |> Map.merge(%{paragraph: n, pairs: pairs})
    end)
    |> Enum.sort_by(&order/1)
  end

  defp scored?(e), do: e.score > 0 or e.pairs != []

  defp order(e) do
    chunk =
      case e.pairs do
        [%{chunk: chunk} | _] -> chunk
        _ -> nil
      end

    {-e.score, e.paragraph, chunk, e.candidate.citation}
  end

  defp merge_record(entry, groups) do
    entries = Map.fetch!(groups, entry.candidate.citation)

    %{
      entry
      | pairs: Enum.flat_map(entries, & &1.pairs),
        origins: entries |> Enum.flat_map(& &1.origins) |> Enum.uniq()
    }
  end

  defp rounds(queues, {placed, _, _} = state, budget) do
    {rest, {next, _, _} = result} = Enum.map_reduce(queues, state, &place(&1, &2, budget))

    if length(next) == length(placed) or length(next) == budget.lines,
      do: result,
      else: rounds(rest, result, budget)
  end

  defp place([], state, _), do: {[], state}

  defp place([e | tail], {placed, seen, spent} = state, budget) do
    name = e.candidate.citation
    cost = Index.tokens(line(e.candidate) <> if(placed == [], do: "", else: "\n"))

    cond do
      length(placed) >= budget.lines -> {[], state}
      name in seen or spent + cost > budget.tokens -> place(tail, state, budget)
      true -> {tail, {[e | placed], MapSet.put(seen, name), spent + cost}}
    end
  end

  defp unplaced(entry, seen) do
    target = entry.candidate.citation
    reason = if target in seen, do: "already placed", else: "room full"
    %{target: local_target(entry), score: entry.score, reason: reason}
  end

  # Retrieval evidence uses the resident-local target grammar, so the
  # same policy lookup as a receipt can recheck every name on inspection.
  defp local_target(%{candidate: %{citation: "house/" <> _ = target}}), do: target

  defp local_target(entry) do
    entry.candidate.citation |> String.split(":", parts: 2) |> List.last()
  end

  defp run_record(queries, queues, ranked, strongest, groups, seen) do
    counts = Enum.frequencies_by(ranked, & &1.paragraph)

    paragraphs =
      for {{text, _}, n} <- Enum.with_index(queries, 1),
          do: %{paragraph: n, text: text, placed: Map.get(counts, n, 0)}

    unplaced =
      for {queue, n} <- Enum.with_index(queues, 1), not Map.has_key?(counts, n) do
        %{paragraph: n, candidates: Enum.map(queue, &unplaced(&1, seen))}
      end

    candidates =
      for e <- strongest do
        matches = groups[e.candidate.citation]

        %{
          target: local_target(e),
          lineage: e.candidate.lineage,
          scores: Enum.map(matches, &Map.take(&1, [:paragraph, :score])),
          pairs: Enum.flat_map(matches, & &1.pairs)
        }
      end

    lines =
      for e <- ranked, do: %{target: local_target(e), paragraph: e.paragraph, pairs: e.pairs}

    %{
      query_count: length(queries),
      fallback: false,
      paragraphs: paragraphs,
      candidates: candidates,
      placed: lines,
      unplaced: unplaced
    }
  end

  @doc "The full costed line; an excerpt cannot forge a second ranked line."
  @spec line(Candidate.t()) :: String.t()
  def line(%Candidate{} = candidate) do
    notes = Enum.map_join(candidate.corrections, "", &(" " <> &1.line))
    excerpt = String.replace(candidate.excerpt <> notes, ~r/\s+/u, " ")

    detail =
      if candidate.detail, do: " " <> String.replace(candidate.detail, ~r/\s+/u, " "), else: ""

    "#{candidate.kind} #{candidate.citation}#{detail} — #{excerpt}"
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

  # Relevance is semantic evidence, a direct citation or a supplied
  # topic score, plus the learned pull; no word of the record is matched
  # against the turn's words (kumbukumbu#236).
  defp score(candidate) do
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
      if is_number(candidate.semantic),
        do: Enum.uniq([%{origin: "similarity", path: []} | candidate.evidence]),
        else: candidate.evidence

    relevance = max(candidate.semantic || 0, explicit)

    %{
      candidate: %{candidate | source: nil},
      semantic_won: (candidate.semantic || 0) > explicit,
      score: relevance + pull(candidate.evidence) + participation(candidate, relevance),
      origins: origins
    }
  end

  # A structured link to another admitted record amplifies an existing
  # match once. Neither names in prose nor a self-link supply relevance.
  defp participation(candidate, relevance) do
    linked =
      Enum.any?(candidate.evidence, fn
        %{origin: "authored", target: target} -> target != candidate.citation
        _ -> false
      end)

    if linked, do: pull([%{weight: relevance}]), else: 0.0
  end

  defp pull(evidence) do
    case for(%{weight: w} <- evidence, do: w) do
      [] -> 0.0
      weights -> Enum.sum(weights) * Config.fetch!(:kumbukumbu, :edge_lambda_percent) / 100
    end
  end

  # Give a bounded share of the first opportunities to distinct kinds
  # that cleared the same relevance bar. The rest stay in score order.
  defp opportunities(above, window) do
    firsts = above |> Enum.uniq_by(&family/1) |> Enum.take(window)
    firsts ++ (above -- firsts)
  end

  # User-defined file kinds share the document opportunity.
  defp family(%{candidate: %{lineage: id}}) when is_binary(id), do: :document
  defp family(entry), do: entry.candidate.kind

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
