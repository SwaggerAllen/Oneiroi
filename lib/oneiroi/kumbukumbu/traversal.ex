defmodule Oneiroi.Kumbukumbu.Traversal do
  @moduledoc """
  One traversal language for her memory (kumbukumbu#148 to #155): a run
  she writes, its continuation, default context's edge pull, the record
  every run keeps, and each reader's view of it.

  A run she writes is parsed (`Traversal.Expression`), refused before it
  runs when it does not parse, with a diagnostic and nothing else; else
  run over her graph (`Traversal.Graph`) under the caps
  `KUMBUKUMBU_TRAVERSAL_FANOUT` and `KUMBUKUMBU_TRAVERSAL_TOTAL`, and
  recorded on `traversal-<resident_id>`, on her turn when one is open
  and without one when none is (the run still answers, and counts
  nothing: a call outside a turn records no uses, kumbukumbu#43). A
  trial records nothing. It reads only: no bookmark, edge, citation,
  weight, seed count or `used` row comes of it (#153); what it returned
  is counted as returned through the turn's uses, by the tool's answer
  (`Oneiroi.Brain.Uses`), and never learned from.

  Default context's run (#154) is the index's hop out of the seeds to
  the candidates, uncapped, recorded with the turn's context; the index
  reads its arithmetic off what the hop gathered, unchanged
  (`Oneiroi.Kumbukumbu.Ranking.pull/2`).

  Readers (#152, #155): she reads her runs whole; the witness reads each
  projected under his read rights (a turn of a private session she has
  not shared, or a sealed turn, withheld; a bookmark of such a session
  kept, marked and without its words); a delivery past the dyad is
  projected by the audience decision in the hard mode, record by record.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Commands
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Ledger
  alias Oneiroi.Kumbukumbu.Memories
  alias Oneiroi.Kumbukumbu.Store.{Bookmark, Message, TraversalRun}
  alias Oneiroi.Kumbukumbu.Traversal.{Engine, Expression, Graph, View}
  alias Oneiroi.Kumbukumbu.TraversalRouter
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @typedoc "Where a run was called: its turn (nil keys without one), its actor, and whether to record it (a trial does not)."
  @type ctx :: %{
          required(:session_key) => String.t() | nil,
          required(:turn_ref) => String.t() | nil,
          required(:actor) => Actor.t(),
          optional(:record) => boolean()
        }

  @doc "The resident's slug, the owner every citation of hers names."
  @spec slug(String.t()) :: String.t()
  def slug(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: slug}} when is_binary(slug) and slug != "" -> slug
      _none -> resident_id
    end
  end

  @doc "The caps a run she writes keeps (kumbukumbu#150)."
  @spec caps() :: %{fanout: pos_integer(), total: pos_integer()}
  def caps,
    do: %{
      fanout: Config.fetch!(:kumbukumbu, :traversal_fanout),
      total: Config.fetch!(:kumbukumbu, :traversal_total)
    }

  @doc "How many of a record's other routes an answer shows (kumbukumbu#151)."
  @spec shown() :: pos_integer()
  def shown, do: Config.fetch!(:kumbukumbu, :traversal_routes)

  @doc """
  Runs an expression she wrote: `{:ok, %{number, view}}`, or `{:refused,
  reason}`, the refusal kept as a diagnostic (the expression, the reason,
  the caller and the time) and nothing else. `number` is nil when the
  run was not recorded (a trial).
  """
  @spec run(String.t(), String.t(), ctx()) :: {:ok, map()} | {:refused, String.t()}
  def run(resident_id, expression, ctx) do
    case Expression.parse(expression) do
      {:refused, reason} ->
        _ = record(resident_id, ctx, %{origin: "tool", expression: expression, refused: reason})
        {:refused, reason}

      {:ok, ast} ->
        slug = slug(resident_id)
        %{record: rec} = Engine.run(ast, Graph.for_resident(resident_id, slug), caps())

        with {:ok, number} <-
               record(resident_id, ctx, %{origin: "tool", expression: ast.text, record: rec}) do
          {:ok, %{number: number, view: View.view(rec, MapSet.new(), shown())}}
        end
    end
  end

  @doc """
  Continues run `number` (kumbukumbu#151): the held-back records of its
  earliest cut, the next page of that cut in the run's own order, after
  everything already returned and never one of them again; for a cut at
  an intermediate hop, the remaining terms run from them. Rights and
  memory are read again: a record no longer openable is absent, and a
  held-back connection that no longer passes, or a pending source whose
  connections have changed, is said, with a fresh run offered.
  """
  @spec continue(String.t(), integer(), ctx()) :: {:ok, map()} | {:refused, String.t()}
  def continue(resident_id, number, ctx) do
    with {:ok, row} <- fetch(resident_id, number),
         {:ok, ast} <- Expression.parse(row.expression),
         {:ok, pending} <- pending(row) do
      slug = slug(resident_id)
      graph = Graph.for_resident(resident_id, slug)
      rec = continued(ast, load(row.record), pending, graph, row.number)

      with {:ok, n} <-
             record(resident_id, ctx, %{
               origin: "tool",
               expression: ast.text,
               continues: row.number,
               record: rec
             }) do
        {:ok, %{number: n, view: View.view(rec, MapSet.new(), shown())}}
      end
    else
      {:refused, reason} -> {:refused, reason}
    end
  end

  defp fetch(resident_id, number) do
    case Scope.resident(resident_id, fn -> Repo.get_by(TraversalRun, number: number) end) do
      nil ->
        {:refused, "no run #{number} of yours: a traversal's answer names its run"}

      %{refused: reason} when is_binary(reason) ->
        {:refused,
         "run #{number} was refused before it ran (#{reason}), so it has nothing to continue"}

      row ->
        {:ok, row}
    end
  end

  defp pending(row) do
    rec = load(row.record)

    cond do
      match?(%{carry: %{held: [_ | _]}}, rec) ->
        {:ok, {:carry, rec.carry}}

      rec.held_start != [] ->
        {:ok, {:start, rec.held_start}}

      hop = Enum.find(rec.hops, &(&1.held != [])) ->
        {:ok, {:hop, hop}}

      true ->
        {:refused,
         "run #{row.number} has nothing held back: every cut it named is already returned"}
    end
  end

  # The start's total cut: the next T of the start set, then every hop.
  defp continued(ast, _rec, {:start, held}, graph, n) do
    {batch, rest} = Enum.split(held, caps().total)
    nodes = graph.nodes.(batch)

    start =
      for c <- batch,
          Map.has_key?(nodes, c),
          do: Map.merge(%{citation: c}, Map.take(nodes[c], [:kind, :time]))

    routes = Map.new(start, &{&1.citation, %{start: &1.citation, steps: []}})

    %{record: rec} =
      Engine.from(start, routes, Enum.with_index(ast.hops, 1), ast.defaults, graph, caps())

    Map.merge(rec, %{
      expression: ast.text,
      start_docs: ast.start.docs,
      held_start: rest,
      notices: gone(batch, nodes, n) ++ rec.notices
    })
  end

  defp continued(ast, rec, {:hop, hop}, graph, n),
    do:
      pick_up(
        ast,
        rec,
        %{hop: hop.hop, held: hop.held, returned: Enum.map(hop.items, & &1.citation)},
        graph,
        n
      )

  defp continued(ast, rec, {:carry, carry}, graph, n), do: pick_up(ast, rec, carry, graph, n)

  # A cut picked up: every held-back item read again against the memory
  # as the original run saw it (its sources' routes and what passed out
  # of them are carried from continuation to continuation), the ones no
  # longer valid named and dropped, and the next page taken from what is
  # still valid, in the order held.
  defp pick_up(ast, rec, carry, graph, n) do
    h = carry.hop
    hop_ast = Enum.at(ast.hops, h - 1)
    block = Expression.in_force(ast.defaults, hop_ast.block)
    origin = Map.get(carry, :origin) || n
    pending = Enum.reject(carry.held, &(&1.target in carry.returned))

    # The routes the held items were held back on, from the run as she read it.
    source_routes =
      Map.get(carry, :sources) || source_routes(View.view(rec, MapSet.new(), 1_000_000), h)

    then =
      Map.get(carry, :then) || targets_then(Enum.find(rec.hops, &(&1.hop == h)), pending, hop_ast)

    {valid, notices} = revalidate(pending, hop_ast, block, graph, origin, rec, then)
    {batch, rest} = batch(valid, hop_ast, block)

    items =
      batch
      |> Enum.group_by(& &1.target)
      |> Enum.map(fn {t, hs} -> {t, Enum.flat_map(hs, & &1.conns)} end)

    nodes = graph.nodes.(Enum.map(items, &elem(&1, 0)))

    start =
      for {t, conns} <-
            Enum.sort_by(items, fn {t, _} -> Enum.find_index(batch, &(&1.target == t)) end),
          Map.has_key?(nodes, t) do
        %{
          citation: t,
          kind: nodes[t].kind,
          time: nodes[t].time,
          rating: View.rating(conns),
          conns: conns
        }
      end

    base =
      Map.new(start, fn s ->
        routes =
          s.conns
          |> Enum.filter(&Map.has_key?(source_routes, &1.from))
          |> Enum.sort_by(&{-&1.score, &1.label, &1.via || ""})
          |> Enum.map(fn c ->
            r = source_routes[c.from]

            %{
              start: r.start,
              steps: r.steps ++ [Map.take(c, [:from, :to, :type, :label, :via, :score])]
            }
          end)

        {s.citation, routes}
      end)

    start = Enum.filter(start, &(base[&1.citation] != []))
    routes = Map.new(start, &{&1.citation, hd(base[&1.citation])})
    rest_hops = ast.hops |> Enum.with_index(1) |> Enum.drop(h)

    %{record: tail} =
      Engine.from(
        Enum.map(start, &Map.delete(&1, :conns)),
        routes,
        rest_hops,
        ast.defaults,
        graph,
        caps()
      )

    Map.merge(tail, %{
      expression: ast.text,
      start_docs: hop_ast.term.docs,
      base: base,
      continued_hop: h,
      carry: %{
        hop: h,
        held: rest,
        returned: carry.returned ++ Enum.map(start, & &1.citation),
        origin: origin,
        sources: source_routes,
        then: then
      },
      notices: notices ++ gone(Enum.map(items, &elem(&1, 0)), nodes, origin) ++ tail.notices
    })
  end

  # The next page of the cut: per source for a fan-out, per member for
  # `results=`, of the run for the total, in the order held.
  defp batch(held, hop_ast, block) do
    {_counts, batch, rest} =
      Enum.reduce(held, {%{}, [], []}, fn h, {counts, batch, rest} ->
        key = {h.kind, h.source, h.member}
        cap = cap(h, hop_ast, block)
        taken = Map.get(counts, key, 0)

        if taken < cap,
          do: {Map.put(counts, key, taken + 1), batch ++ [h], rest},
          else: {counts, batch, rest ++ [h]}
      end)

    {batch, rest}
  end

  defp cap(%{kind: "fanout"}, _hop, _block), do: caps().fanout
  defp cap(%{kind: "total"}, _hop, _block), do: caps().total

  defp cap(%{kind: "results", member: mi}, %{term: %{kind: :array, members: ms}}, block),
    do: Expression.in_force(block, Enum.at(ms, mi).block)[:results] || caps().total

  defp cap(%{kind: "results"}, _hop, block), do: block[:results] || caps().total

  defp source_routes(view, 1), do: Map.new(view.start, &{&1.citation, &1.route})

  defp source_routes(view, h) do
    case Enum.find(view.hops, &(&1.hop == h - 1)) do
      nil -> Map.new(view.start, &{&1.citation, &1.route})
      hop -> Map.new(hop.items, &{&1.citation, &1.route})
    end
  end

  # The memory read again: each held-back connection must still pass its
  # threshold, and each pending source's passing connections must be the
  # ones the run saw; a change is said, never silently re-ranked.
  defp revalidate(batch, hop_ast, block, graph, n, rec, then) do
    {valid, notes} =
      Enum.reduce(batch, {[], []}, fn hb, {valid, notes} ->
        mblock = member_block(hop_ast, block, hb.member)

        now =
          passing(
            graph,
            Enum.uniq(Enum.map(hb.conns, & &1.from)),
            mblock,
            member_term(hop_ast, hb.member)
          )

        keep = Enum.filter(hb.conns, &MapSet.member?(now.ids, ident(&1)))

        if keep == [],
          do:
            {valid,
             notes ++
               [
                 "#{hb.target} no longer passes since run #{n}: its connection #{label(hd(hb.conns))} from #{hd(hb.conns).from} is not followed under #{Expression.block_text(mblock) |> String.trim()} now."
               ]},
          else: {valid ++ [%{hb | conns: keep}], notes}
      end)

    changed =
      for %{source: s, member: mi, targets: then_targets} <- then,
          mblock = member_block(hop_ast, block, mi),
          then_set = MapSet.new(then_targets),
          now_set = passing(graph, [s], mblock, member_term(hop_ast, mi)).targets,
          then_set != now_set,
          uniq: true do
        added = MapSet.difference(now_set, then_set) |> MapSet.size()
        removed = MapSet.difference(then_set, now_set) |> MapSet.size()

        "The connections out of #{s} have changed since run #{n} (#{added} new, #{removed} gone)."
      end

    fresh =
      if notes != [] or changed != [],
        do: [
          "What is still valid is returned in the original order. For a fresh run: memory_traverse with expression: #{inspect(rec.expression)}."
        ],
        else: []

    {valid, notes ++ changed ++ fresh}
  end

  defp hop_members(%{term: %{kind: :array, members: ms}}), do: Enum.to_list(0..(length(ms) - 1))
  defp hop_members(_hop), do: [0]

  defp member_block(%{term: %{kind: :array, members: ms}}, block, mi) when is_integer(mi),
    do: Expression.in_force(block, Enum.at(ms, mi).block)

  defp member_block(_hop, block, _mi), do: block

  defp member_term(%{term: %{kind: :array, members: ms}}, mi) when is_integer(mi),
    do: Enum.at(ms, mi).term

  defp member_term(%{term: term}, _mi), do: term

  # What passed out of each pending source, per member, when the run
  # read the memory: the measure a continuation's changes are said against.
  defp targets_then(nil, _pending, _hop_ast), do: []

  defp targets_then(hop, pending, hop_ast) do
    sources = pending |> Enum.flat_map(fn hb -> Enum.map(hb.conns, & &1.from) end) |> Enum.uniq()

    for s <- sources, mi <- hop_members(hop_ast) do
      kept = for i <- hop.items, c <- i.conns, c.from == s, Map.get(c, :member, 0) == mi, do: c.to

      held =
        for hb <- hop.held, c <- hb.conns, c.from == s, Map.get(c, :member, 0) == mi, do: c.to

      %{source: s, member: mi, targets: Enum.uniq(kept ++ held)}
    end
  end

  defp passing(graph, sources, block, term) do
    conns = graph.conns.(sources, block.dir)
    nodes = graph.nodes.(conns |> Enum.map(& &1.to) |> Enum.uniq())

    passed =
      conns
      |> Enum.filter(&Map.has_key?(nodes, &1.to))
      |> Enum.group_by(&{&1.from, &1.to, &1.type, if(&1.type == "memory", do: &1.dir)})
      |> Enum.filter(fn {{_f, _t, type, _d}, cs} ->
        Engine.passes?(Enum.sum(Enum.map(cs, & &1.score)), threshold(block, type))
      end)
      |> Enum.flat_map(&elem(&1, 1))
      |> Enum.filter(&term_matches?(term, &1.to))

    %{ids: MapSet.new(passed, &ident/1), targets: MapSet.new(passed, & &1.to)}
  end

  defp threshold(block, "citation"), do: Map.get(block, :citation, :all)
  defp threshold(block, "memory"), do: Map.get(block, :memory, :positive)

  defp term_matches?(%{kind: :atom, elements: els}, c),
    do: Expression.spells?(els, Expression.elements(c))

  defp term_matches?(%{kind: :array, members: ms}, c),
    do: Enum.any?(ms, &term_matches?(&1.term, c))

  defp ident(c), do: {c.from, c.to, c.type, c.label, c.via, c.dir}
  defp label(c), do: if(c.via, do: "#{c.label} #{c.via}", else: c.label)

  defp gone(cits, nodes, n) do
    case Enum.reject(cits, &Map.has_key?(nodes, &1)) do
      [] -> []
      gone -> ["#{length(gone)} held back by run #{n} can no longer be opened, and are left out."]
    end
  end

  # ---- default context (kumbukumbu#154) ----

  @doc """
  Default context's run for one turn: `<seeds> | {citation=all,
  memory=all} [<candidates>]` over her graph, uncapped. Answers the
  expression, the run's record and what the hop gathered out of the
  seeds, which the index scores by today's arithmetic and only so; nil
  when there is no seed.
  """
  @spec default_context(String.t(), [pos_integer()], [pos_integer()]) :: map() | nil
  def default_context(_resident_id, [], _candidates), do: nil

  def default_context(resident_id, seeds, candidates) do
    slug = slug(resident_id)
    cite = &Graph.bookmark(slug, &1)

    start =
      case seeds do
        [one] -> cite.(one)
        many -> "[" <> Enum.map_join(many, ", ", cite) <> "]"
      end

    expression =
      "#{start} | {citation=all, memory=all} [" <> Enum.map_join(candidates, ", ", cite) <> "]"

    {:ok, ast} = Expression.parse(expression)

    %{record: rec, gathered: gathered} =
      Engine.run(ast, Graph.for_resident(resident_id, slug), %{fanout: nil, total: nil})

    %{expression: expression, record: rec, gathered: gathered, slug: slug}
  end

  @doc "Records default context's run on the turn whose context it built (kumbukumbu#154, #155)."
  @spec record_default(String.t(), String.t(), String.t(), map(), Actor.t()) :: :ok
  def record_default(resident_id, key, turn_ref, run, %Actor{} = actor) do
    ctx = %{session_key: key, turn_ref: turn_ref, actor: actor}

    case record(resident_id, ctx, %{
           origin: "default_context",
           expression: run.expression,
           record: run.record
         }) do
      {:ok, _n} -> :ok
      other -> other
    end
  end

  # ---- the record ----

  defp record(_resident_id, %{record: false}, _attrs), do: {:ok, nil}

  defp record(resident_id, ctx, attrs) do
    command = %Commands.RecordTraversal{
      actor: ctx.actor,
      at: Clock.now(),
      id: resident_id,
      session_key: ctx[:turn_ref] && ctx[:session_key],
      turn_ref: ctx[:turn_ref],
      origin: attrs.origin,
      expression: attrs.expression,
      refused: attrs[:refused],
      continues: attrs[:continues],
      record: attrs[:record]
    }

    case TraversalRouter.dispatch_sited(command) do
      {:ok, [%{number: n}]} -> {:ok, n}
      {:ok, _other} -> {:ok, nil}
      other -> other
    end
  end

  @doc "The runs recorded on a turn, oldest first."
  @spec on_turn(String.t(), String.t()) :: [TraversalRun.t()]
  def on_turn(resident_id, turn_ref),
    do:
      Scope.resident(resident_id, fn ->
        Repo.all(from(r in TraversalRun, where: r.turn_ref == ^turn_ref, order_by: r.number))
      end)

  @doc "One run of hers, by number, or nil."
  @spec get(String.t(), integer()) :: TraversalRun.t() | nil
  def get(resident_id, number),
    do: Scope.resident(resident_id, fn -> Repo.get_by(TraversalRun, number: number) end)

  @doc "A run as she reads it: whole (kumbukumbu#155)."
  @spec her_view(TraversalRun.t()) :: map()
  def her_view(row), do: row_view(row, MapSet.new())

  @doc """
  A run as the witness reads it (kumbukumbu#152, #155): under his read
  rights, a turn of a private session she has not shared and a sealed
  turn withheld, and everything recomputed without them. A bookmark made
  in such a session stays, marked, its words withheld (#62).
  """
  @spec witness_view(String.t(), TraversalRun.t()) :: map()
  def witness_view(resident_id, row) do
    withheld = witness_withheld(resident_id, citations(load(row.record)))
    row |> row_view(withheld) |> Map.put(:lines, witness_lines(resident_id, row))
  end

  @doc """
  A run's record delivered past the dyad (kumbukumbu#152): every record
  in it a labelled input to the audience decision in the hard mode, the
  withheld ones projected out, and the generic notice once.
  """
  @spec audience_view(String.t(), map(), map()) :: map()
  def audience_view(resident_id, record, audience) do
    slug = slug(resident_id)
    cits = citations(record)
    inputs = inputs(resident_id, slug, cits)
    project(record, Audience.decide_for(resident_id, inputs, audience, :hard), shown())
  end

  @doc """
  A record projected by an audience decision in the hard mode: every
  input it withheld absent, everything recomputed without it, and the
  generic withheld-by-policy notice with the decision's id, once, never
  per record (kumbukumbu#79, #152).
  """
  @spec project(map(), map(), non_neg_integer()) :: map()
  def project(record, %{mode: :hard} = decision, shown) do
    view = View.view(record, MapSet.new(decision.withheld, & &1.id), shown)

    case decision.withheld do
      [] -> view
      [w | _] -> %{view | notices: view.notices ++ [Audience.told(decision, w)]}
    end
  end

  defp row_view(%{refused: reason} = row, _withheld) when is_binary(reason),
    do: %{number: row.number, refused: reason, expression: row.expression, row: row}

  defp row_view(row, withheld),
    do:
      row.record
      |> load()
      |> View.view(withheld, shown())
      |> Map.merge(%{number: row.number, refused: nil, row: row})

  @doc "Every record a run's record names."
  @spec citations(map()) :: [String.t()]
  def citations(nil), do: []

  def citations(rec) do
    hops = rec.hops

    (Enum.map(rec.start, & &1.citation) ++
       rec.held_start ++
       Enum.flat_map(hops, fn h ->
         Enum.map(h.items, & &1.citation) ++
           Enum.flat_map(h.items, fn i -> Enum.map(i.conns, & &1.from) end) ++
           Enum.map(h.held, & &1.target)
       end) ++
       Enum.flat_map(rec.reached ++ rec.revisits ++ rec.filtered, fn [_n, s, t | _] -> [s, t] end) ++
       Enum.flat_map(Map.get(rec, :base) || %{}, fn {_c, routes} ->
         Enum.flat_map(routes, &View.route_nodes/1)
       end))
    |> Enum.uniq()
  end

  defp witness_withheld(resident_id, cits) do
    slug = slug(resident_id)
    turns = for c <- cits, {:turn, k, r} <- [Graph.parse(slug, c)], do: {c, k, r}
    locked = Memories.locked_sessions(resident_id)

    sealed =
      if turns == [],
        do: MapSet.new(),
        else:
          Scope.resident(resident_id, fn ->
            refs = Enum.map(turns, &elem(&1, 2))

            from(m in Message,
              where: m.turn_ref in ^refs and m.sealed == true,
              select: {m.session_key, m.turn_ref}
            )
            |> Repo.all()
            |> MapSet.new()
          end)

    for {c, k, r} <- turns,
        MapSet.member?(locked, k) or MapSet.member?(sealed, {k, r}),
        into: MapSet.new(),
        do: c
  end

  # Each bookmark's line as his direct read shows it: a private session's
  # marked and without its words.
  defp witness_lines(resident_id, row) do
    slug = slug(resident_id)

    numbers =
      for c <- citations(load(row.record)), {:bookmark, n} <- [Graph.parse(slug, c)], do: n

    rows =
      if numbers == [],
        do: [],
        else:
          Scope.resident(resident_id, fn ->
            Repo.all(from(b in Bookmark, where: b.number in ^numbers))
          end)

    resident_id
    |> Memories.for_witness(rows)
    |> Map.new(&{Graph.bookmark(slug, &1.number), %{line: &1.line, private: &1.private}})
  end

  @doc "Each record as a labelled input (kumbukumbu#79): a bookmark by its anchor's domain, a turn by its own, keyed by its citation."
  @spec inputs(String.t(), String.t(), [String.t()]) :: [map()]
  def inputs(resident_id, slug, cits) do
    parsed = Enum.map(cits, &{&1, Graph.parse(slug, &1)})
    numbers = for {_c, {:bookmark, n}} <- parsed, do: n

    bookmarks =
      if numbers == [],
        do: %{},
        else:
          Scope.resident(resident_id, fn ->
            Repo.all(from(b in Bookmark, where: b.number in ^numbers))
          end)
          |> Map.new(&{&1.number, &1})

    turns =
      for {c, {:turn, k, r}} <- parsed, do: %{citation: c, session_key: k, anchor_ref: r}

    turn_labels =
      resident_id
      |> Domains.attach(turns)
      |> Map.new(&{&1.citation, &1.domain_key})

    Enum.flat_map(parsed, fn
      {c, {:bookmark, n}} ->
        case bookmarks[n] do
          nil -> []
          b -> [%{Ledger.bookmark_input(resident_id, b) | id: c, ref: c}]
        end

      {c, {:turn, _k, _r}} ->
        labels = if pair = turn_labels[c], do: [pair], else: :common_room
        [%{id: c, ref: c, labels: labels}]

      {c, :none} ->
        [%{id: c, ref: c, labels: :unclassified}]
    end)
  end

  @doc """
  A record's document as her direct read gives it: a bookmark's line,
  summary and the transcript of its span (as `bookmark_open`), a turn's
  messages (as a transcript read); nil for one she cannot open.
  """
  @spec document(String.t(), String.t(), String.t()) :: String.t() | nil
  def document(resident_id, slug, citation) do
    case Graph.parse(slug, citation) do
      {:bookmark, n} ->
        case Memories.bookmark(resident_id, n) do
          {:ok, b, messages} ->
            Enum.join(
              [
                "#" <> "#{b.number} #{b.line}",
                b.summary || "",
                "" | Enum.map(messages, &"#{&1.role}: #{&1.content}")
              ],
              "\n"
            )

          _none ->
            nil
        end

      {:turn, key, ref} ->
        case Scope.resident(resident_id, fn ->
               Repo.all(
                 from(m in Message,
                   where: m.session_key == ^key and m.turn_ref == ^ref,
                   order_by: [m.sequence, m.position]
                 )
               )
             end) do
          [] -> nil
          messages -> Enum.map_join(messages, "\n", &"#{&1.role}: #{&1.content}")
        end

      :none ->
        nil
    end
  end

  # ---- a record read back from its row ----

  @keys ~w(expression start start_docs held_start hops revisits reached filtered notices citation kind time term docs items held conns from to type label via score dir member hop source target base continued_hop carry returned rating steps origin then targets)

  @doc "A record as stored (string keys) read back with the engine's keys."
  @spec load(map() | nil) :: map() | nil
  def load(nil), do: nil
  def load(rec), do: atomize(rec)

  defp atomize(%{} = m) do
    Map.new(m, fn
      {"base", v} ->
        {:base, Map.new(v || %{}, fn {c, routes} -> {c, atomize(routes)} end)}

      {"sources", v} ->
        {:sources, Map.new(v || %{}, fn {c, route} -> {c, atomize(route)} end)}

      {k, v} when is_binary(k) ->
        {if(k in @keys, do: String.to_existing_atom(k), else: k), atomize(v)}

      {k, v} ->
        {k, atomize(v)}
    end)
  end

  defp atomize(list) when is_list(list), do: Enum.map(list, &atomize/1)
  defp atomize(v), do: v
end
