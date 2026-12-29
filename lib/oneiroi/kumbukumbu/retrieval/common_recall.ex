defmodule Oneiroi.Kumbukumbu.Retrieval.CommonRecall do
  @moduledoc """
  The shared, bounded selection over canonical records already admitted by
  room and currency, with no audience decision (kumbukumbu/domains#3). The ranker receives no private plane or unverified source
  words. It neither writes retrieval facts nor learns from them.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Ref.Kinds
  alias Oneiroi.Scope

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
            labels: [map()],
            evidence: [origin()],
            semantic: float() | nil
          }
  end

  # The kinds common recall admits (kumbukumbu#217), as a citation's
  # kind names them: the one rule its admission reads its candidates by
  # (`Oneiroi.Brain.Plugins.Recall`) and the traversal language reaches
  # by (kumbukumbu/traversal#4). Her bookmarks and turns; the records with
  # chunks of their own; noun documents and their parts (her witness's
  # statement parts and quoted candidates among them, kumbukumbu/memory#5);
  # her houses'
  # current records; and her documents, every kind the kind table does
  # not name as something else, in no folder kept to its deliberate
  # surfaces. Repository internals, outside copies, feeds and
  # correspondence keep those surfaces; machine copies without source
  # closure cannot be admitted on a folder label.
  @own ~w(bookmark transcript)
  @chunked ~w(journal scenes position letter)
  @noun_parts ~w(noun observation alias statement candidate)
  @house "house"
  @separate ~w(journal scenes archive mail feeds external correspondence portraits nouns)

  @doc "The kinds with record chunks of their own (kumbukumbu/retrieval#6)."
  @spec chunked_kinds() :: [String.t()]
  def chunked_kinds, do: @chunked

  @doc "A noun document's kinds: the noun and its parts."
  @spec noun_part_kinds() :: [String.t()]
  def noun_part_kinds, do: @noun_parts

  @doc "The folders whose documents keep their deliberate surfaces alone."
  @spec separate_folders() :: [String.t()]
  def separate_folders, do: @separate

  @doc """
  Whether common recall admits records of `kind` (kumbukumbu#217), as a
  citation names it (`journal` for `<slug>:journal/<day>/<n>`).
  """
  @spec admits_kind?(String.t()) :: boolean()
  def admits_kind?(kind) when kind in @own or kind in @chunked or kind in @noun_parts, do: true
  def admits_kind?(@house), do: true

  def admits_kind?(kind) when is_binary(kind),
    do: kind != "" and kind not in @separate and kind not in named_kinds()

  def admits_kind?(_kind), do: false

  defp named_kinds, do: Enum.map(Kinds.all(), & &1.kind)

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
      # Six first opportunities for distinct qualifying kinds: seven
      # cannot fit in six anchors (kumbukumbu/retrieval#12).
      kind_window: 6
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
    |> Enum.flat_map(fn batch ->
      Scope.resident(id, fn -> ConversationStore.recall_labels(batch) end)
    end)
    |> Enum.group_by(&elem(&1, 0), &Domains.scene_facts_label/1)
    |> Map.new(fn {ref, labels} -> {ref, Enum.uniq(labels)} end)
  end

  @doc "A scene's labels by range: `Domains.scene_facts_scene_labels/2`."
  defdelegate scene_labels(id, scenes), to: Domains, as: :scene_facts_scene_labels

  @doc "Each range's bounds: `Domains.scene_facts_scene_bounds/2`."
  defdelegate scene_bounds(id, scenes), to: Domains, as: :scene_facts_scene_bounds

  @doc "The checks whose terms a range covers: `Domains.scene_facts_covered_terms/2`."
  defdelegate covered_terms(id, checks), to: Domains, as: :scene_facts_covered_terms

  @doc """
  One page of her nearest transcript passages past their doors
  (kumbukumbu#247), in today's order, with the cursor of the next page,
  or nil when none is left: the nearest `limit` times
  `KUMBUKUMBU_PASSAGE_OVERFETCH` of her passages, then the doors and
  ordinals of those alone; `{:error, _}` when the read's statement
  timeout cancelled one. `approximate` defaults to whether the index is
  there to use.
  """
  def passage_page(id, vector, limit, cursor, approximate \\ nil),
    do: passage_page(id, vector, limit, cursor, approximate, nil)

  @doc """
  `passage_page/5` past recall's admission too (kumbukumbu/retrieval#5),
  `admitted` the turn's `{admission, recent}`: no passage of a turn the
  room refuses, of a `recent` turn or of a carried one is read.
  """
  def passage_page(id, vector, limit, cursor, approximate, admitted) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    fetch = limit * Config.fetch!(:kumbukumbu, :passage_overfetch)

    Scope.resident(id, fn ->
      approximate = if is_nil(approximate), do: RetrievalStore.passage_index?(), else: approximate
      RetrievalStore.passage_page(id, vector, model, fetch, cursor, approximate, admitted)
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

    Scope.resident(id, fn ->
      RetrievalStore.passage_bounded(ms, RetrievalStore.passage_index?(), fetch, fun)
    end)
  end

  @doc """
  The messages of the turns named outright (a citation, a supplied origin
  or a chunk hit), read in one resident-scoped batch. No turn is found by
  its words (kumbukumbu#236).
  """
  def target_turns(_id, []), do: []

  def target_turns(id, targets),
    do: Scope.resident(id, fn -> ConversationStore.target_turns(id, targets) end)

  @doc """
  The query of the transcript turns named outright that recall may show,
  one row a turn with its words, none of a private session and none of
  the `recent` turns (kumbukumbu/retrieval#5): for `admitted/4` to label
  by the turn and check in the statement. No turn is found by its words
  (kumbukumbu#236).
  """
  def turns_query(id, targets, recent), do: ConversationStore.recall_turns(id, targets, recent)

  @doc """
  What a turn's admission in the query reads (kumbukumbu/retrieval#5):
  the room, the citations the turn carries, and her dyad's persons and
  declared domains, the only labels a housemate's letter keeps
  (kumbukumbu#133). Read once for the turn.
  """
  def admission(id, room, carried) do
    witness =
      case AgathosDaimon.fetch(id) do
        {:ok, %{account_id: account}} when is_binary(account) -> ["account:" <> account]
        _none -> []
      end

    declared =
      for %{person: p, domain: d} <- AgathosDaimon.declared_domains(id),
          do: %{"person" => p, "domain" => d}

    %{
      room: room,
      carried: Enum.to_list(carried),
      persons: ["resident:" <> id | witness],
      declared: declared
    }
  end

  @doc """
  The rows of `base`, an owner's query of her records, that the turn's
  `admission` admits, each with its labels by `rule`: the labels are
  composed and the room checked in the statement, so no row admission
  refuses is read (kumbukumbu/retrieval#5). None for no query.
  """
  def admitted(_id, _rule, nil, _admission), do: []

  def admitted(id, rule, base, admission),
    do: Scope.resident(id, fn -> RetrievalStore.recall_admitted(base, rule, admission) end)

  @doc """
  Her bookmarks among `numbers` the turn's `admission` admits, none
  pinned and none of a `locked` session, each with its labels
  (kumbukumbu/retrieval#5): read admitted, in one statement, for the
  bookmarks some evidence named.
  """
  def bookmarks(_id, [], _locked, _admission), do: []

  def bookmarks(id, numbers, locked, admission),
    do: admitted(id, :bookmark, MemoryStore.bookmarks_recall(id, locked, numbers), admission)

  @doc """
  A sample of `n` of her bookmarks the turn's `admission` admits, none
  pinned and none of a `locked` session, drawn in the statement by
  `seed` (kumbukumbu#54, kumbukumbu/retrieval#5): the exploration's
  draw, with no list of her bookmarks read to shuffle.
  """
  def bookmark_draw(id, locked, admission, seed, n) do
    base = MemoryStore.bookmarks_recall(id, locked)

    Scope.resident(id, fn ->
      RetrievalStore.recall_bounded(
        fn ->
          base
          |> RetrievalStore.recall_admitted_query(:bookmark, admission)
          |> RetrievalStore.recall_sample(seed, n)
        end,
        [],
        "recall's bookmark draw"
      )
    end)
  end

  @doc """
  Her recall's admission (kumbukumbu/domains#3): the room, the current
  domain and the common room (kumbukumbu#72), with a house's units and
  unclassified records reaching every room; nothing private. No audience
  decision, since what she is shown is never a write. A house target is checked against its
  current revision and labels: `house`, the turn's one load of them by
  target (seshat/household#4), or read here when none is given.
  """
  def admit(id, rows, room, house \\ nil) do
    rows = Enum.reject(rows, &private?(&1.labels))
    cached = for %{citation: "house/" <> _ = ref, revision: _} <- rows, do: ref
    current = if is_map(house), do: house, else: metadata_many(id, cached)

    Enum.filter(rows, &(current?(&1, current) and in_reach?(&1, room)))
  end

  # A house unit is no room's (kumbukumbu/retrieval#3); an unclassified
  # label names no domain to scope by, so it is never out of the room.
  defp in_reach?(%{citation: "house/" <> _}, _room), do: true

  defp in_reach?(%{labels: [_ | _] = labels}, room) do
    Enum.all?(labels, fn
      %{"person" => "house/" <> _} -> true
      %{"kind" => "unclassified"} -> true
      label -> in_room?([label], room)
    end)
  end

  defp in_reach?(_unclassified, _room), do: true

  defp current?(%{citation: "house/" <> _ = ref, revision: rev, labels: labels}, current),
    do: match?(%{revision: ^rev, labels: ^labels}, current[ref])

  defp current?(_, _), do: true

  defp private?(labels) when is_list(labels),
    do: Enum.any?(labels, &match?(%{"kind" => "private"}, &1))

  defp private?(:private), do: true
  defp private?(_labels), do: false

  @doc """
  Whether a record with these labels may be embedded for recall by
  meaning (kumbukumbu/retrieval#4): classified or not, so long as none is
  private. The embedding provider is no audience (kumbukumbu/domains#5).
  The query still admits each record per turn.
  """
  def embeddable?(labels), do: not private?(labels)

  def in_room?([_ | _] = labels, room) do
    Enum.all?(labels, fn
      %{"kind" => "common_room"} ->
        true

      %{"person" => p, "domain" => d} when is_binary(p) and is_binary(d) ->
        room == :all or room == %{person: p, domain: d}

      _ ->
        false
    end)
  end

  def in_room?(_, _), do: false

  def inventory(id), do: Scope.resident(id, &RetrievalStore.recall_inventory/0)

  @doc "A target's current retrieval identity and inherited policy: `Domains.ledger_metadata/2`."
  defdelegate metadata(id, target), to: Domains, as: :ledger_metadata

  @doc "`metadata/2` for many targets: `Domains.ledger_metadata_many/2`."
  defdelegate metadata_many(id, targets), to: Domains, as: :ledger_metadata_many

  @doc """
  The keys of `metas` (target => metadata) that `permitted?/3` would allow,
  admitted in one pass rather than one per target.
  """
  def permitted_keys(id, metas, room) do
    {labelled, open} =
      Enum.split_with(metas, fn {_key, meta} -> is_map(meta) and is_map_key(meta, :labels) end)

    sealed = for {key, %{sealed: true}} <- labelled, into: MapSet.new(), do: key

    rows =
      for {key, meta} <- labelled, key not in sealed, do: %{citation: key, labels: meta.labels}

    open
    |> Enum.reject(fn {_key, meta} -> match?(%{sealed: true}, meta) end)
    |> MapSet.new(&elem(&1, 0))
    |> MapSet.union(MapSet.new(admit(id, rows, room), & &1.citation))
  end

  @doc "The record endpoints an evidence route names, for a batched `metadata_many/2`."
  def route_endpoints(evidence), do: evidence |> endpoints() |> Enum.uniq()

  def permitted?(_, %{sealed: true}, _), do: false

  def permitted?(id, %{labels: labels}, room) do
    admit(id, [%{citation: "target", labels: labels}], room) != []
  end

  def permitted?(_, _, _), do: true

  defp reference(%{evidence: %{lineage: lineage}}) when is_binary(lineage),
    do: "lineage:" <> lineage

  defp reference(%{target: target, stage: "used", evidence: %{pin: pin}}) when is_binary(pin),
    do: target <> "@" <> pin

  defp reference(use), do: use.target

  # Every fact her own turn earned is kept at canonical grain: the turn
  # already passed each record's own boundary when it reached it, and every
  # later read rechecks what it shows (`visible/3`, janus/preparation#4).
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

    allowed =
      permitted_keys(id, lookup, Domains.rooms_current(id, key))

    # What the splat tool brought from any domain of hers is kept and
    # teaches: memories in different domains may be connected, and their
    # domains move only to the turn, through its ledger
    # (kumbukumbu/edges#3, kumbukumbu/domains#17).
    everywhere =
      if Enum.any?(uses, &(&1[:via] == "splat")),
        do: permitted_keys(id, lookup, :all),
        else: allowed

    for u <- uses,
        reach = if(u[:via] == "splat", do: everywhere, else: allowed),
        keep?(u, reach, lookup),
        own_account?(u) or Enum.all?(route_endpoints(u[:evidence]), &MapSet.member?(reach, &1)),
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
    keys = Enum.flat_map(rows, &[&1.target | route_endpoints(&1[:evidence])])
    allowed = permitted_keys(id, metadata_many(id, keys), nil)

    Enum.filter(rows, fn row ->
      MapSet.member?(allowed, row.target) and
        Enum.all?(route_endpoints(row[:evidence]), &MapSet.member?(allowed, &1))
    end)
  end

  def visible(_, _, rows), do: rows

  def routes_allowed?(id, evidence, room) do
    case route_endpoints(evidence) do
      [] ->
        true

      keys ->
        allowed = permitted_keys(id, metadata_many(id, keys), room)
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
  def connect(id, slug, rows, seeds),
    do: connect_read(slug, rows, seeds, edges(id, edge_starts(slug, rows, seeds)))

  @doc """
  The stable names learned connections start from (kumbukumbu#236):
  each of `seeds`, a record `rows` holds, by its lineage where it has one.
  """
  def edge_starts(slug, rows, seeds) do
    keys =
      Map.new(rows, fn row ->
        name = String.replace_prefix(row.citation, slug <> ":", "")
        {name, stable(name, row.lineage)}
      end)

    for name <- seeds, do: Map.fetch!(keys, name)
  end

  @doc """
  Her learned connections out of `starts`, in one read, after the
  established cutover; none before it or from no start. A turn reads
  them once for every paragraph's starts (kumbukumbu/retrieval#5).
  """
  def edges(id, starts) do
    if RetrievalStore.edge_tables_refold_swapped?() and starts != [],
      do: Scope.resident(id, fn -> RetrievalStore.record_edges(starts) end),
      else: []
  end

  @doc """
  `connect/4` over connections already read: only those out of this
  selection's own starts link its rows.
  """
  def connect_read(slug, rows, seeds, edges) do
    if RetrievalStore.edge_tables_refold_swapped?() and seeds != [] do
      starts = MapSet.new(edge_starts(slug, rows, seeds))

      links =
        edges
        |> Enum.filter(&MapSet.member?(starts, &1.source))
        |> Enum.group_by(& &1.destination)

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
    lists = Enum.with_index(queries, 1) |> Enum.map(&rank_query/1)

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

    # The draw's sample came from the query (kumbukumbu/retrieval#5);
    # what this turn placed is no draw.
    {explored, _, cost} =
      draw
      |> Enum.reject(&MapSet.member?(seen, &1.citation))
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

  # A paragraph's candidates come one a record, admitted and merged by
  # the statements that read them (kumbukumbu/retrieval#5): ranking is
  # all that is left to do here.
  defp rank_query({{_query, candidates}, n}) do
    candidates
    |> Enum.map(fn c ->
      c = %{c | evidence: c.evidence |> Enum.uniq() |> Enum.sort()}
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
