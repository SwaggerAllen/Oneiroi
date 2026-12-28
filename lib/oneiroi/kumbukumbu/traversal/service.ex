defmodule Oneiroi.Kumbukumbu.Traversal.Service do
  @moduledoc """
  The traversal subsystem's service behind its facade,
  `Oneiroi.Kumbukumbu.Traversal`: runs, continuations and their readback.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Conversation.Commands
  alias Oneiroi.Kumbukumbu.MemoryStore.{SplatDefault, TraversalRun}
  alias Oneiroi.Kumbukumbu.Traversal.CitationArrivals
  alias Oneiroi.Kumbukumbu.Traversal.{Engine, Expression, Graph, Splat, View}
  alias Oneiroi.Kumbukumbu.Traversal.TraversalRouter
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
    with {:ok, ast} <- Expression.parse(expression),
         %{record: rec} <-
           Engine.run(ast, Graph.for_resident(resident_id, slug(resident_id)), caps()),
         {:ok, number} <-
           record(resident_id, ctx, %{origin: "tool", expression: ast.text, record: rec}) do
      {:ok, %{number: number, view: View.view(rec, MapSet.new(), shown())}}
    else
      {:refused, reason} ->
        _ = record(resident_id, ctx, %{origin: "tool", expression: expression, refused: reason})
        {:refused, reason}

      other ->
        other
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
         {:ok, pending} <- pending(row),
         graph = Graph.for_resident(resident_id, slug(resident_id)),
         {:ok, rec} <- continued(ast, load(row.record), pending, graph, row.number) do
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
    case Scope.resident(resident_id, fn ->
           Repo.get_by(from(x in TraversalRun, where: ^tenant()), number: number)
         end) do
      nil ->
        {:refused, "no run #{number} of yours: a traversal's answer names its run"}

      %{origin: "citation_arrivals"} ->
        {:refused,
         "Use memory with action traverse from a citing bookmark to reach its other citations."}

      # A splat's run is not continued (kumbukumbu/retrieval#11): its cut
      # line names the call that reaches what it left out.
      %{record: record} = row when is_map(record) and is_map_key(record, "splat") ->
        {:refused,
         "run #{row.number} is a splat's run, which continue does not take up: memory_splat with continue: #{row.number} brings what it left out, and teaches as the splat does"}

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

    with %{record: rec} <-
           Engine.from(start, routes, Enum.with_index(ast.hops, 1), ast.defaults, graph, caps()) do
      {:ok,
       Map.merge(rec, %{
         expression: ast.text,
         start_docs: ast.start.docs,
         held_start: rest,
         notices: gone(batch, nodes, n) ++ rec.notices
       })}
    end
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

    with %{record: tail} <-
           Engine.from(
             Enum.map(start, &Map.delete(&1, :conns)),
             routes,
             rest_hops,
             ast.defaults,
             graph,
             caps()
           ) do
      {:ok,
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
       })}
    end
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
  # ones the run saw; a change is said, never silently re-ranked. Each
  # notice is kept as data naming the records behind it, and its words
  # are written for each reader after the projection (kumbukumbu/traversal#3).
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
                 %{
                   kind: "no_longer_passes",
                   run: n,
                   target: hb.target,
                   source: hd(hb.conns).from,
                   connection: label(hd(hb.conns)),
                   block: mblock |> Expression.block_text() |> String.trim()
                 }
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
        %{
          kind: "changed",
          run: n,
          source: s,
          added: now_set |> MapSet.difference(then_set) |> Enum.sort(),
          removed: then_set |> MapSet.difference(now_set) |> Enum.sort()
        }
      end

    # Said only beside a notice the reader is shown (`View.notices/3`).
    fresh =
      if notes != [] or changed != [],
        do: [%{kind: "fresh", expression: rec.expression}],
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
      gone -> [%{kind: "gone", run: n, records: gone}]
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

  @doc """
  Records a run of the splat tool (brain/bookmarks#2,
  kumbukumbu/traversal#6): origin `tool`, on her turn when one is open.
  `{:ok, number}`, nil when not recorded (a trial).
  """
  @spec record_splat(String.t(), ctx(), String.t(), map()) :: {:ok, integer() | nil} | term()
  def record_splat(resident_id, ctx, expression, record),
    do: record(resident_id, ctx, %{origin: "tool", expression: expression, record: record})

  @doc """
  Sets her own default expression for the splat, or clears it back to
  the platform's with nil (brain/bookmarks#2): recorded with who set it
  and when, run from her next turn.
  """
  @spec set_splat_default(String.t(), [String.t()] | nil, Actor.t()) :: :ok | term()
  def set_splat_default(resident_id, branches, %Actor{} = actor) do
    command = %Commands.SetSplatDefault{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      branches: branches
    }

    case TraversalRouter.dispatch_sited(command) do
      {:ok, _events} -> :ok
      other -> other
    end
  end

  @doc "Her own default expression (`%{branches, by, at}`), or nil for the platform's."
  @spec splat_default(String.t()) :: map() | nil
  def splat_default(resident_id),
    do:
      Scope.resident(resident_id, fn ->
        Repo.one(from(d in SplatDefault, where: ^tenant(), select: map(d, [:branches, :by, :at])))
      end)

  @doc "Records default context's authored citation walk beside the index run."
  def record_citation_arrivals(resident_id, key, turn_ref, run, %Actor{} = actor) do
    ctx = %{session_key: key, turn_ref: turn_ref, actor: actor}

    case record(resident_id, ctx, Map.put(run, :origin, CitationArrivals.origin())) do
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
        Repo.all(
          from(r in TraversalRun,
            where: ^tenant(),
            where: r.turn_ref == ^turn_ref,
            order_by: r.number
          )
        )
      end)

  @doc "One run of hers, by number, or nil."
  @spec get(String.t(), integer()) :: TraversalRun.t() | nil
  def get(resident_id, number),
    do:
      Scope.resident(resident_id, fn ->
        Repo.get_by(from(x in TraversalRun, where: ^tenant()), number: number)
      end)

  @doc "A run as she reads it: whole (kumbukumbu#155)."
  @spec her_view(TraversalRun.t()) :: map()
  def her_view(row), do: row_view(row, MapSet.new())

  @doc """
  A run's row rebuilt for a reader from whom `withheld` (citations) is
  withheld (kumbukumbu/traversal#3): a refusal as it stands, a record through
  the one projection. `reader` is `:her` (the default) or `:other`
  (`View.view/4`).
  """
  @spec row_view(TraversalRun.t(), MapSet.t(), View.reader()) :: map()
  def row_view(row, withheld, reader \\ :her)

  def row_view(%{refused: reason} = row, _withheld, _reader) when is_binary(reason),
    do: %{number: row.number, refused: reason, expression: row.expression, row: row}

  def row_view(%{origin: "citation_arrivals"} = row, _withheld, :her),
    do: CitationArrivals.view(row, nil, :her)

  def row_view(row, withheld, reader) do
    if Splat.splat?(row.record) do
      row.record
      |> load_splat()
      |> Splat.view(withheld, shown(), reader)
      |> Map.merge(%{number: row.number, refused: nil, row: row})
    else
      row.record
      |> load()
      |> View.view(withheld, shown(), reader)
      |> Map.merge(%{number: row.number, refused: nil, row: row})
    end
  end

  @doc "A splat run's record with its branches read back with the engine's keys."
  @spec load_splat(map()) :: map()
  def load_splat(rec),
    do: %{
      "splat" => rec["splat"] || rec[:splat],
      "branches" => Enum.map(Splat.branches(rec), &load/1)
    }

  @doc "Every record a run's record names."
  @spec citations(map()) :: [String.t()]
  def citations(nil), do: []

  def citations(%{"splat" => _} = rec),
    do: Enum.uniq(Splat.citations(rec) ++ Enum.flat_map(Splat.branches(load(rec)), &citations/1))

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
       end) ++
       Enum.flat_map(Map.get(rec, :notices) || [], &View.notice_citations/1))
    |> Enum.uniq()
  end

  @doc """
  The records an expression names by citation, read off its words, so a
  refused one too: each bookmark and each turn of hers it cites, and a
  selector naming one session's turns as that session's. A selector
  naming no session (`transcript/*/*`) names no record.
  """
  @spec expression_citations(String.t(), String.t() | nil) :: [String.t()]
  def expression_citations(_slug, nil), do: []

  def expression_citations(slug, text) do
    text
    |> String.split(~r/[\s\[\](){}|,]+/, trim: true)
    |> Enum.filter(fn token ->
      case Graph.parse(slug, token) do
        {:bookmark, _n} -> true
        {:turn, key, _ref} -> not String.contains?(key, "*")
        :none -> false
      end
    end)
    |> Enum.uniq()
  end

  @doc """
  A traversal cited as a place she looked (seshat#140), resolved under
  her own read rights as her run of it would be (#152), and nothing run
  or recorded: `{:ok, %{expression}}`, the expression as the language
  writes it back; `{:refused, reason}` when it does not parse (#151's
  reason); `{:not_hers, expression, term}` when a term's owner is
  neither her slug nor a selector's `*` or `**`; and `{:unresolved,
  expression, citation}` for a literal citation she cannot open (her
  direct read opens every bookmark and turn of hers, so one she cannot
  is not hers or does not exist).
  """
  @spec cited(String.t(), String.t()) ::
          {:ok, %{expression: String.t()}}
          | {:refused, String.t()}
          | {:not_hers, String.t(), String.t()}
          | {:unresolved, String.t(), String.t()}
  def cited(resident_id, text) do
    slug = slug(resident_id)

    with {:ok, ast} <- Expression.parse(text),
         atoms = Enum.flat_map([ast.start | Enum.map(ast.hops, & &1.term)], &atoms/1),
         nil <- Enum.find(atoms, &(not owner_hers?(&1.text, slug))),
         literals = atoms |> Enum.filter(& &1.literal) |> Enum.map(& &1.text) |> Enum.uniq(),
         open = opened(resident_id, slug, literals),
         nil <- Enum.find(literals, &(not Map.has_key?(open, &1))) do
      {:ok, %{expression: ast.text}}
    else
      {:refused, reason} ->
        {:refused, reason}

      %{text: term} ->
        {:not_hers, String.trim(text), term}

      citation when is_binary(citation) ->
        {:unresolved, String.trim(text), citation}
    end
  end

  @doc """
  A splat's run cited as a place she looked (seshat/memory_reports#3),
  resolved under her own read rights and nothing run or recorded: the
  turn's citation (`<slug>:transcript/<conversation>/<turn>`, or nil for
  a run made with no turn open), the run's number and the expression it
  ran. `{:ok, %{turn, number, expression}}` as the run holds them, or
  the check that fired: `{:args, why}` for a turn that is not one
  turn's citation; `{:not_hers, turn}` for a turn of another owner;
  `{:unopened, turn}` for a turn she cannot open; `{:no_run, number}`;
  `{:not_splat, number}` for a run neither default context's nor the
  tool's; `{:other_turn, number}` when the run is not on that turn (or
  was made on one when none is named, or on none when one is); and
  `{:other_expression, number}` when the expression is not the one it
  ran.
  """
  # A splat's run is default context's or the tool's (kumbukumbu/traversal#6).
  @splat_origins ~w(default_context tool)

  @spec run_cited(String.t(), String.t() | nil, pos_integer(), String.t()) ::
          {:ok, %{turn: String.t() | nil, number: pos_integer(), expression: String.t()}}
          | {:args, String.t()}
          | {:not_hers, String.t()}
          | {:unopened, String.t()}
          | {:no_run, pos_integer()}
          | {:not_splat, pos_integer()}
          | {:other_turn, pos_integer()}
          | {:other_expression, pos_integer()}
  def run_cited(resident_id, turn, number, expression) do
    slug = slug(resident_id)

    with {:ok, on} <- cited_turn(resident_id, slug, turn),
         %TraversalRun{} = row <- get(resident_id, number) || {:no_run, number},
         true <- row.origin in @splat_origins || {:not_splat, number},
         true <- on_turn?(row, on) || {:other_turn, number},
         true <- same_expression?(row.expression, expression) || {:other_expression, number} do
      {:ok, %{turn: turn && String.trim(turn), number: number, expression: row.expression}}
    end
  end

  defp cited_turn(_resident_id, _slug, nil), do: {:ok, nil}

  defp cited_turn(resident_id, slug, turn) do
    text = String.trim(turn)

    case Expression.elements(text) do
      [owner, "transcript", key, ref] when owner != slug ->
        if String.contains?(key <> ref, "*"), do: turn_args(text), else: {:not_hers, text}

      [^slug, "transcript", key, ref] ->
        cond do
          String.contains?(key <> ref, "*") -> turn_args(text)
          Map.has_key?(opened(resident_id, slug, [text]), text) -> {:ok, {key, ref}}
          true -> {:unopened, text}
        end

      _other ->
        turn_args(text)
    end
  end

  defp turn_args(text),
    do:
      {:args,
       "a turn is cited as <slug>:transcript/<conversation>/<turn>: #{text} names no single turn"}

  defp on_turn?(row, nil), do: is_nil(row.turn_ref)
  defp on_turn?(row, {key, ref}), do: row.session_key == key and row.turn_ref == ref

  # The expression as she wrote it, or as the language writes it back.
  defp same_expression?(ran, cited) do
    text = String.trim(cited)

    text == ran or
      case Expression.parse(text) do
        {:ok, ast} -> ast.text == ran
        _refused -> false
      end
  end

  defp atoms(%{kind: :atom} = a), do: [a]
  defp atoms(%{kind: :array, members: ms}), do: Enum.flat_map(ms, &atoms(&1.term))

  # A term's owner: hers, or a selector's `*` or `**`, which run under
  # her slug spells hers alone. A term naming no owner is no one's.
  defp owner_hers?(t, slug) do
    case String.split(t, ":", parts: 2) do
      [owner, _rest] -> owner in [slug, "*", "**"]
      [_no_owner] -> false
    end
  end

  defp opened(_resident_id, _slug, []), do: %{}

  defp opened(resident_id, slug, literals),
    do: Graph.for_resident(resident_id, slug).nodes.(literals)

  # ---- a record read back from its row ----

  @keys ~w(expression start start_docs held_start hops revisits reached filtered notices citation kind time term docs items held conns from to type label via score dir member hop source target base continued_hop carry returned rating steps origin then targets run connection block added removed records ordinal occurrence)

  @doc "A record as stored (string keys) read back with the engine's keys."
  @spec load(map() | nil) :: map() | nil
  def load(nil), do: nil
  def load(%{"splat" => _} = rec), do: load_splat(rec)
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
