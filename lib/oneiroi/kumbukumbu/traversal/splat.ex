defmodule Oneiroi.Kumbukumbu.Traversal.Splat do
  @moduledoc """
  The splat's spread and its reached room (kumbukumbu/retrieval#11,
  kumbukumbu/edges#2, kumbukumbu/traversal#6): one run of the traversal
  language out of the anchors common recall placed, the best of what it
  reached placed in a room of its own, every line saying why it came,
  and the run's record, read back whole by her and projected for anyone
  else by the one projection (`Oneiroi.Kumbukumbu.Traversal.View`).

  The expression is the platform's default unless the caller names
  another: from the anchors, one hop of authored citations both ways,
  co-citations and positive learned connections outward; and two hops
  through nouns, to the noun documents whose observations cite an anchor
  and out to what those observations cite. The second branch runs once
  the language reaches noun documents (until then the parser refuses its
  selector by name, and the splat runs the first alone). The random
  draw's records are citation sources only: one hop of citations out of
  them, no learned connection. A citation scored 0 (a span, a use) is not
  followed by the default. Every branch runs with the engine
  (`Engine.run/3`) over the graph the caller admits
  (`Graph.for_resident/3`), uncapped, under one time bound: past it the
  anchors stand and the room says the spread was cut short by time.

  The reached room: a record already an anchor, a drawn record or
  carried is no candidate (an anchor's or drawn record's routes ride on
  its own return; a carried one records nothing). A share of the lines
  goes first to authored citations out of the sources (anchors in
  placement order, then the draw), in word order, under a per-source
  cap; the rest by the language's rating, then the shorter route, then
  the total order (time, citation); at most a per-anchor count from any
  one anchor, the share and the rest together; within the room's lines
  and tokens. A record whose why-line cannot be produced from its
  recorded route in full is not placed. The cut line names how many each
  anchor had left out and the call that continues them.
  """

  require Logger

  alias Oneiroi.Kumbukumbu.Error

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.Traversal.{Engine, Expression, View}

  @typedoc "An anchor: its citation and why it anchored (`similar`, `cited` or `report`)."
  @type anchor :: %{
          required(:citation) => String.t(),
          required(:why) => String.t(),
          optional(:similarity) => float() | nil,
          optional(:paragraph) => pos_integer() | nil,
          optional(:filing) => term()
        }

  @typedoc """
  The room's limits: `lines`, `tokens` and `per_anchor` for the
  whole room; `share_lines`, `share_tokens` and `per_source` for the
  citation share; `ms` the traversal's time bound.
  """
  @type limits :: %{
          lines: non_neg_integer(),
          tokens: non_neg_integer(),
          per_anchor: pos_integer(),
          share_lines: non_neg_integer(),
          share_tokens: non_neg_integer(),
          per_source: pos_integer(),
          ms: pos_integer()
        }

  # The platform's default (kumbukumbu/retrieval#11), each branch the hops
  # after its start. The first, an array of two members each with its own
  # block: authored citations both ways (a bookmark's of a bookmark is
  # stored both ways, any other kind's from the citing record only, so
  # only `both` reaches a journal row, scene, letter or document citing
  # an anchor) and co-citations; and positive learned connections
  # outward only. Spans and uses (scored 0) are not followed.
  @anchor_branches [
    "[{citation=positive, memory=off, dir=both} **, {citation=off, memory=positive, dir=out} **]",
    "{citation=positive, memory=off, dir=in} *:noun/** | {citation=positive, memory=off, dir=out} **"
  ]
  @draw_branch "{citation=positive, memory=off, dir=out} **"

  @doc "The platform's default expression's branches, after their start (kumbukumbu/retrieval#11)."
  @spec default_branches() :: [String.t()]
  def default_branches, do: @anchor_branches

  @doc """
  The room's limits from the settings (kumbukumbu/retrieval#11,
  kumbukumbu/edges#2).
  """
  @spec limits() :: limits()
  def limits do
    %{
      lines: Config.fetch!(:kumbukumbu, :splat_reached_lines),
      tokens: Config.fetch!(:kumbukumbu, :splat_reached_tokens),
      per_anchor: Config.fetch!(:kumbukumbu, :splat_reached_per_anchor),
      share_lines: Config.fetch!(:kumbukumbu, :citation_lines),
      share_tokens: Config.fetch!(:kumbukumbu, :citation_tokens),
      per_source: Config.fetch!(:kumbukumbu, :citation_per_source),
      ms: Config.fetch!(:kumbukumbu, :splat_traversal_ms)
    }
  end

  @doc """
  Spreads from `anchors` and places the reached room. Options:

  - `graph` (required): the engine's graph, admitted for the caller's
    room (`Graph.for_resident/3`);
  - `slug` (required): her slug, the owner of every citation;
  - `draws`: the random draw's citations, citation sources only;
  - `carried`: citations already carried (pins, today's journal), never
    shown again and recorded for nothing;
  - `lines`: a function from citations to `%{citation => line}`, each
    line its kind's single-line projection; one it gives no line is not
    placed;
  - `name`: a function from a citation to its short name in a why-line
    (`#n` for a bookmark by default); one it names nil leaves the route
    unproducible;
  - `word_order`: a function from a source's citation to the targets
    of its authored citations in word order (the share's walk);
  - `branches`: the expression's branches after their start (the
    platform's default when absent), and `whose` (`"platform"`, or
    `"hers"`);
  - `limits`: `limits/0` when absent.

  Answers `%{placed, cuts, routes, time_cut, text, record, expression}`:
  each placed record with its line, why-line, anchor and every route;
  the cut by limit; `routes` every recorded route into an anchor or a
  drawn record (kept on its own return); the room's text (the reached
  lines, then the cut, nothing-reached or time line); and the run's
  record (kumbukumbu/traversal#6), to which the caller adds the anchors'
  doors and any withheld line.
  """
  @spec spread([anchor()], keyword()) :: map()
  def spread(anchors, opts) do
    draws = Keyword.get(opts, :draws, [])
    limits = Keyword.get_lazy(opts, :limits, &limits/0)
    branches = Keyword.get(opts, :branches, @anchor_branches)
    whose = Keyword.get(opts, :whose, "platform")

    starts = Enum.map(anchors, & &1.citation)
    runnable = Enum.filter(starts, &startable?/1)
    drawn = Enum.filter(draws, &startable?/1)

    ran = for b <- branches, ast = parsed(runnable, b), ast != nil, do: {b, ast}
    draw_plan = for ast <- [parsed(drawn, @draw_branch)], ast != nil, do: {@draw_branch, ast}
    plans = ran ++ draw_plan

    # The expression as it ran: the branches the language reaches now (a
    # branch whose selector it does not reach yet runs once it does).
    expression =
      expression_text(starts, if(ran == [], do: branches, else: Enum.map(ran, &elem(&1, 0))))

    # A turn never fails for a splat (kumbukumbu/retrieval#11): a read
    # that fails, in the traversal or after it, leaves the anchors
    # standing and the room saying the spread failed.
    {result, records} =
      case run(Enum.map(plans, &elem(&1, 1)), Keyword.fetch!(opts, :graph), limits.ms) do
        :timeout ->
          {empty(true, false), []}

        :failed ->
          {empty(false, true), []}

        records ->
          texts = Enum.map(plans, &elem(&1, 0))
          placed_or_failed(records, texts, anchors, draws, limits, opts)
      end

    Map.merge(result, %{
      expression: expression,
      record: record(anchors, draws, result, records, whose, expression)
    })
  end

  @doc """
  The result of a splat whose spread failed before it could place
  anything (kumbukumbu/retrieval#11): the anchors stand, the room says
  the spread failed, and the run's record says so. For a caller whose
  own reads around the spread fail.
  """
  @spec failed([anchor()], keyword()) :: map()
  def failed(anchors, opts) do
    starts = Enum.map(anchors, & &1.citation)
    expression = expression_text(starts, Keyword.get(opts, :branches, @anchor_branches))
    result = empty(false, true)
    draws = Keyword.get(opts, :draws, [])
    whose = Keyword.get(opts, :whose, "platform")

    Map.merge(result, %{
      expression: expression,
      record: record(anchors, draws, result, [], whose, expression)
    })
  end

  defp empty(time_cut, failed) do
    %{
      placed: [],
      cuts: [],
      routes: %{},
      waypoints: [],
      time_cut: time_cut,
      failed: failed,
      text: if(failed, do: failed_line(), else: time_line())
    }
  end

  defp placed_or_failed(records, texts, anchors, draws, limits, opts) do
    case guarded(fn -> placed(records, texts, anchors, draws, limits, opts) end) do
      {:ok, result} -> {result, records}
      :failed -> {empty(false, true), []}
    end
  end

  # A read that raises or exits answers :failed, never the caller's exit.
  defp guarded(fun) do
    {:ok, fun.()}
  rescue
    error -> failed(Error.caught(:kumbukumbu_splat_failed, :kumbukumbu_splat_read, error))
  catch
    :exit, reason ->
      failed(Error.caught(:kumbukumbu_splat_failed, :kumbukumbu_splat_read_exit, reason))
  end

  defp failed(failure) do
    Logger.warning(
      "kumbukumbu: a read of the splat's spread failed; the anchors stand (kumbukumbu/retrieval#11)",
      Oneiroi.Error.metadata(failure)
    )

    :failed
  end

  # The reached room out of what the run's records reached.
  defp placed(records, texts, anchors, draws, limits, opts) do
    slug = Keyword.fetch!(opts, :slug)
    name = Keyword.get(opts, :name, &short(slug, &1))
    carried = MapSet.new(Keyword.get(opts, :carried, []))
    starts = Enum.map(anchors, & &1.citation)
    sources = starts ++ draws
    candidates = gather(records, texts)
    excluded = MapSet.union(MapSet.new(sources), carried)

    own = for {c, cand} <- candidates, c in sources, into: %{}, do: {c, cand.routes}
    order = Map.new(Enum.with_index(sources))

    pool =
      for {c, cand} <- candidates,
          not MapSet.member?(excluded, c),
          why = why(cand, order, name),
          why != nil,
          into: %{},
          do:
            {c,
             Map.merge(cand, %{
               why: why,
               anchor: anchor_of(cand, order),
               branch: best(cand, order).branch
             })}

    word_order = Keyword.get(opts, :word_order, fn _ -> [] end)
    lines = Keyword.fetch!(opts, :lines)
    result = place(pool, sources, word_order, lines, limits)

    Map.merge(result, %{
      routes: own,
      waypoints: waypoints(result.placed, sources),
      time_cut: false,
      failed: false,
      text: text(result, texts, name)
    })
  end

  # Every record a placed record's recorded routes name on the way, its
  # waypoints and the documents a co-citation names, that is not itself
  # an anchor, a drawn record or placed: each joins the turn's ledger
  # under its own labels (kumbukumbu/domains#17).
  defp waypoints(placed, sources) do
    shown = MapSet.new(sources ++ Enum.map(placed, & &1.citation))

    placed
    |> Enum.flat_map(fn p -> Enum.flat_map(p.routes, &route_names/1) end)
    |> Enum.uniq()
    |> Enum.reject(&MapSet.member?(shown, &1))
  end

  @doc "The records a route names past its start: each step's waypoint and any document a co-citation names."
  @spec route_names(map()) :: [String.t()]
  def route_names(%{steps: steps}) do
    {waypoints, _last} = Enum.split(steps, -1)
    Enum.map(waypoints, & &1.to) ++ for(%{via: v} <- steps, is_binary(v), do: v)
  end

  # A literal the language reaches as a start: today bookmarks and turns
  # (kumbukumbu#148); a kind it reaches later starts with no change here.
  defp startable?(citation), do: match?({:ok, _}, Expression.parse(citation))

  defp parsed([], _branch), do: nil

  defp parsed(starts, branch) do
    case Expression.parse(start_term(starts) <> " | " <> branch) do
      {:ok, ast} -> ast
      {:refused, _reason} -> nil
    end
  end

  defp start_term([one]), do: one
  defp start_term(many), do: "[" <> Enum.join(many, ", ") <> "]"

  defp expression_text([], branches), do: Enum.map_join(branches, "\n", &("<anchors> | " <> &1))

  defp expression_text(starts, branches),
    do: Enum.map_join(branches, "\n", &(start_term(starts) <> " | " <> &1))

  defp run([], _graph, _ms), do: []

  # The task's own failure is its answer, so a read that raises inside
  # it never exits the turn's process through the link.
  defp run(plans, graph, ms) do
    task = Task.async(fn -> guarded(fn -> Enum.map(plans, &run_one(&1, graph)) end) end)

    case Task.yield(task, ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, records}} -> records
      {:ok, :failed} -> :failed
      {:exit, _reason} -> :failed
      _late -> :timeout
    end
  end

  defp run_one(ast, graph) do
    %{record: rec} = Engine.run(ast, graph, %{fanout: nil, total: nil})
    rec
  end

  # Every record any branch reached, with every connection into it and
  # every route the run recorded to it: a hop's routes are its source's
  # routes, each extended by the connection, each route marked with the
  # branch it ran on.
  defp gather(records, texts) do
    records
    |> Enum.zip(texts ++ List.duplicate(nil, max(length(records) - length(texts), 0)))
    |> Enum.reduce(%{}, fn {rec, text}, acc -> gather_record(rec, text, acc) end)
    |> Map.new(fn {c, cand} ->
      {c, Map.merge(cand, %{rating: View.rating(cand.conns), length: shortest(cand.routes)})}
    end)
  end

  @doc """
  Every record a splat run's branch records reached, each with every
  route the run recorded into it (kumbukumbu/edges#3), from the stored
  record: what a readback and a turn's retrieval record take their
  paths from, never the display's.
  """
  @spec reached_routes(map()) :: %{String.t() => [map()]}
  def reached_routes(record) do
    s = Map.get(record, "splat") || Map.get(record, :splat) || %{}

    texts =
      s |> Map.get("expression") |> to_string() |> String.split("\n") |> Enum.map(&after_start/1)

    record
    |> branches()
    |> gather(texts)
    |> Map.new(fn {c, cand} -> {c, cand.routes} end)
  end

  defp after_start(line) do
    case String.split(line, " | ", parts: 2) do
      [_start, rest] -> rest
      [only] -> only
    end
  end

  defp gather_record(rec, branch, acc) do
    starts =
      Map.new(rec.start, &{&1.citation, [%{start: &1.citation, steps: [], branch: branch}]})

    {acc, _routes} = Enum.reduce(rec.hops, {acc, starts}, &gather_hop/2)
    acc
  end

  defp gather_hop(hop, {acc, routes}) do
    hop_routes = Map.new(hop.items, &{&1.citation, item_routes(&1, routes)})
    acc = Enum.reduce(hop.items, acc, &gather_item(&1, &2, hop_routes[&1.citation]))
    {acc, Map.merge(routes, hop_routes, fn _k, a, b -> Enum.uniq(a ++ b) end)}
  end

  defp item_routes(item, routes),
    do: for(c <- item.conns, r <- Map.get(routes, c.from, []), do: extend(r, c))

  defp gather_item(item, acc, new) do
    fresh = %{
      citation: item.citation,
      kind: item.kind,
      time: item.time,
      conns: item.conns,
      routes: new
    }

    Map.update(
      acc,
      item.citation,
      fresh,
      &%{&1 | conns: &1.conns ++ item.conns, routes: Enum.uniq(&1.routes ++ new)}
    )
  end

  defp extend(%{start: s, steps: steps} = r, c),
    do: %{
      start: s,
      branch: Map.get(r, :branch),
      steps:
        steps ++
          [%{from: c.from, to: c.to, type: c.type, label: c.label, via: c.via, score: c.score}]
    }

  defp shortest(routes), do: routes |> Enum.map(&length(&1.steps)) |> Enum.min(fn -> 0 end)

  # The best route: the shortest, then the strongest last step, then the
  # sources' order.
  defp best(cand, order) do
    Enum.min_by(cand.routes, fn r ->
      {length(r.steps), -List.last(r.steps).score, Map.get(order, r.start, 0), r.start}
    end)
  end

  defp anchor_of(cand, order), do: best(cand, order).start

  @doc """
  A reached record's why-line from its recorded routes alone
  (kumbukumbu/retrieval#11): `routes` its routes, `order` the sources'
  order (`%{citation => index}`), `name` a citation's short name. Nil
  when any of it cannot be named.
  """
  @spec why_line([map()], map(), (String.t() -> String.t() | nil)) :: String.t() | nil
  def why_line(routes, order, name), do: why(%{routes: routes}, order, name)

  # The why-line, from the recorded route alone (kumbukumbu/retrieval#11):
  # the anchor it came from, each connection crossed with its kind and
  # direction, how many other routes. Nil when any of it cannot be named.
  defp why(%{routes: []}, _order, _name), do: nil

  defp why(cand, order, name) do
    route = best(cand, order)
    others = length(cand.routes) - 1
    from = name.(route.start)
    steps = route.steps |> Enum.with_index(1) |> Enum.map(&step(&1, length(route.steps), name))

    if from == nil or nil in steps do
      nil
    else
      "from #{from} by " <> Enum.join(steps, ", then ") <> others(others)
    end
  end

  defp step({s, i}, last, name) do
    via = if s.via, do: name.(s.via), else: ""
    to = if i == last, do: "", else: name.(s.to)

    if via == nil or to == nil do
      nil
    else
      [s.label, via, to, weight(s)]
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(" ")
    end
  end

  defp weight(%{type: "memory", score: w}), do: :erlang.float_to_binary(w * 1.0, decimals: 2)
  defp weight(_citation), do: ""

  defp others(0), do: ""
  defp others(1), do: " (and 1 other route)"
  defp others(n), do: " (and #{n} other routes)"

  @doc "A citation's short name in a why-line: `#n` for a bookmark, else the citation without her slug."
  @spec short(String.t(), String.t()) :: String.t()
  def short(slug, citation) do
    case String.replace_prefix(citation, slug <> ":", "") do
      "bookmark/" <> n -> "#" <> n
      other -> other
    end
  end

  # ---- the reached room ----

  # Lines are read as the room needs them, in rating order a batch at a
  # time, never for every record reached (kumbukumbu/retrieval#7): a
  # candidate whose line cannot be read is not placed.
  defp place(pool, sources, word_order, lines, limits) do
    ranked =
      pool
      |> Map.values()
      |> Enum.sort_by(&{-&1.rating, &1.length, &1.time, &1.citation})

    state = %{
      placed: [],
      lines: 0,
      tokens: 0,
      per_anchor: %{},
      known: %{},
      order: Enum.map(ranked, & &1.citation),
      read: lines,
      batch: max(limits.lines, 1)
    }

    {state, _share_tokens} = share(pool, sources, word_order, limits, state)
    {state, cuts} = Enum.reduce(ranked, {state, []}, &rest(&1, &2, limits))
    %{placed: Enum.reverse(state.placed), cuts: cuts}
  end

  defp line_of(st, citation) do
    if Map.has_key?(st.known, citation) do
      {st, st.known[citation]}
    else
      batch =
        [citation | Enum.reject(st.order, &(Map.has_key?(st.known, &1) or &1 == citation))]
        |> Enum.take(st.batch)

      got = st.read.(batch)
      known = Enum.reduce(batch, st.known, &Map.put(&2, &1, line_text(got[&1])))
      {%{st | known: known}, known[citation]}
    end
  end

  defp line_text(line) when is_binary(line), do: line
  defp line_text(_none), do: nil

  # The rest of the room, by rating: a candidate placed already stays
  # where it is; one a limit stops is cut, naming the limit.
  defp rest(cand, {st, cuts}, limits) do
    cond do
      placed?(st, cand.citation) ->
        {st, cuts}

      st.lines >= limits.lines ->
        {st, cuts ++ [cut(cand, "lines")]}

      Map.get(st.per_anchor, cand.anchor, 0) >= limits.per_anchor ->
        {st, cuts ++ [cut(cand, "per_anchor")]}

      true ->
        rest_line(line_of(st, cand.citation), cand, cuts, limits)
    end
  end

  defp rest_line({st, nil}, _cand, cuts, _limits), do: {st, cuts}

  defp rest_line({st, line}, cand, cuts, limits) do
    cand = Map.put(cand, :line, line)
    cost = cost(cand, st)

    if st.tokens + cost > limits.tokens,
      do: {st, cuts ++ [cut(cand, "tokens")]},
      else: {put(st, cand, cand.anchor, "rating", cost), cuts}
  end

  # The citation share (kumbukumbu/edges#2): each source's authored
  # citations in word order, at most `per_source` from one, within the
  # share's lines and tokens and the per-anchor limit; one it does not
  # place competes for the rest by rating.
  defp share(pool, sources, word_order, limits, state) do
    Enum.reduce(sources, {state, 0}, fn source, {st, share_tokens} ->
      targets =
        source
        |> word_order.()
        |> Kernel.++(cited_from(pool, source))
        |> Enum.uniq()
        |> Enum.filter(&cites?(pool[&1], source))

      {st, share_tokens, _k} =
        Enum.reduce(targets, {st, share_tokens, 0}, &share_one(pool[&1], source, &2, limits))

      {st, share_tokens}
    end)
  end

  defp share_one(cand, source, {st, used, k}, limits) do
    cond do
      placed?(st, cand.citation) -> {st, used, k}
      k >= limits.per_source -> {st, used, k}
      share_count(st) >= limits.share_lines -> {st, used, k}
      st.lines >= limits.lines -> {st, used, k}
      Map.get(st.per_anchor, source, 0) >= limits.per_anchor -> {st, used, k}
      true -> share_line(cand, source, line_of(st, cand.citation), used, k, limits)
    end
  end

  defp share_line(_cand, _source, {st, nil}, used, k, _limits), do: {st, used, k}

  defp share_line(cand, source, {st, line}, used, k, limits) do
    cand = Map.put(cand, :line, line)
    cost = cost(cand, st)

    if used + cost > limits.share_tokens or st.tokens + cost > limits.tokens,
      do: {st, used, k},
      else: {put(st, cand, source, "share", cost), used + cost, k + 1}
  end

  # A source's authored citations in its own words' order, by the place
  # the graph gives each (`ordinal`, kumbukumbu/edges#2), then by
  # citation where none is known.
  defp cited_from(pool, source) do
    pool
    |> Map.values()
    |> Enum.filter(&cites?(&1, source))
    |> Enum.sort_by(&{ordinal(&1, source), &1.citation})
    |> Enum.map(& &1.citation)
  end

  defp ordinal(cand, source) do
    cand.conns
    |> Enum.filter(&(&1.from == source and &1.label == "cites"))
    |> Enum.map(&Map.get(&1, :ordinal))
    |> Enum.filter(&is_integer/1)
    |> Enum.min(fn -> :none end)
  end

  defp cites?(nil, _source), do: false

  defp cites?(cand, source),
    do:
      Enum.any?(
        cand.routes,
        &match?(%{start: ^source, steps: [%{label: "cites", from: ^source}]}, &1)
      )

  defp share_count(st), do: Enum.count(st.placed, &(&1.by == "share"))

  defp placed?(st, citation), do: Enum.any?(st.placed, &(&1.citation == citation))

  defp cost(cand, st),
    do: Retrieval.index_tokens(line(cand) <> if(st.lines == 0, do: "", else: "\n"))

  defp line(cand), do: cand.line <> " — " <> cand.why

  defp put(st, cand, anchor, by, cost) do
    entry =
      cand
      |> Map.take([:citation, :line, :why, :routes, :rating, :kind])
      |> Map.merge(%{anchor: anchor, by: by})

    %{
      st
      | placed: [entry | st.placed],
        lines: st.lines + 1,
        tokens: st.tokens + cost,
        per_anchor: Map.update(st.per_anchor, anchor, 1, &(&1 + 1))
    }
  end

  defp cut(cand, limit),
    do: %{citation: cand.citation, anchor: cand.anchor, limit: limit, branch: cand.branch}

  # ---- the room's words ----

  defp text(%{placed: [], cuts: []}, _texts, _name), do: nothing_line()

  defp text(%{placed: placed, cuts: cuts}, texts, name) do
    lines = Enum.map(placed, &line/1)
    Enum.join(lines ++ cut_line(cuts, texts, name), "\n")
  end

  @doc "The line a splat that reached nothing past its anchors shows."
  @spec nothing_line() :: String.t()
  def nothing_line, do: "Nothing was reached past the anchors."

  @doc "The line a splat whose traversal passed its time bound shows."
  @spec time_line() :: String.t()
  def time_line, do: "The spread was cut short by time; the anchors stand."

  @doc "The line a splat whose spread failed shows (kumbukumbu/retrieval#11)."
  @spec failed_line() :: String.t()
  def failed_line, do: "The spread failed; the anchors stand."

  defp cut_line([], _texts, _name), do: []

  defp cut_line(cuts, _texts, name) do
    by_anchor = cuts |> Enum.uniq_by(& &1.citation) |> Enum.group_by(& &1.anchor)
    anchors = cuts |> Enum.map(& &1.anchor) |> Enum.uniq()
    total = by_anchor |> Map.values() |> Enum.map(&length/1) |> Enum.sum()

    counts = Enum.map_join(anchors, ", ", &"#{length(by_anchor[&1])} from #{name.(&1)}")

    # The splat's own continuation, from the same anchors by the same
    # expression, which teaches as the splat does (kumbukumbu/edges#3).
    [
      "Left out: #{total} reached (#{counts}). memory (action: splat, continue: 0) continues them."
    ]
  end

  @doc """
  The calls that reach what a splat's cut left out (kumbukumbu#151,
  kumbukumbu/retrieval#11): one a branch that left records out, from the
  anchors it left them out of, in the order the branches ran. `cuts`
  each carry `anchor` and `branch` (atom or string keys); `fallback` is
  the branch a cut that names none came by.
  """
  @spec continuations([map()], String.t()) :: [String.t()]
  def continuations(cuts, fallback) do
    cuts
    |> Enum.map(&{field(&1, :branch) || fallback, field(&1, :anchor)})
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(fn {branch, _} ->
      Enum.find_index(cuts, &((field(&1, :branch) || fallback) == branch))
    end)
    |> Enum.map(fn {branch, anchors} -> start_term(anchors) <> " | " <> branch end)
  end

  defp field(m, k), do: Map.get(m, k) || Map.get(m, to_string(k))

  # ---- the record (kumbukumbu/traversal#6) ----

  defp record(anchors, draws, result, records, whose, expression) do
    %{
      "splat" => %{
        "expression" => expression,
        "whose" => whose,
        "audience" => nil,
        "anchors" => Enum.map(anchors, &wire_anchor/1),
        "draws" => draws,
        "placed" =>
          Enum.map(
            result.placed,
            &%{"citation" => &1.citation, "anchor" => &1.anchor, "by" => &1.by, "labels" => []}
          ),
        "cuts" =>
          Enum.map(
            result.cuts,
            &%{
              "citation" => &1.citation,
              "anchor" => &1.anchor,
              "limit" => &1.limit,
              "branch" => &1.branch
            }
          ),
        "waypoints" =>
          Enum.map(Map.get(result, :waypoints, []), &%{"citation" => &1, "labels" => []}),
        "draw_labels" => Enum.map(draws, &%{"citation" => &1, "labels" => []}),
        "time_cut" => result.time_cut,
        "failed" => Map.get(result, :failed, false),
        "doors" => [],
        "withheld" => []
      },
      "branches" => records
    }
  end

  defp wire_anchor(a),
    do: %{
      "citation" => a.citation,
      "why" => a.why,
      "similarity" => a[:similarity],
      "paragraph" => a[:paragraph],
      "filing" => a[:filing]
    }

  # ---- readback ----

  @doc "Whether a stored run's record is a splat's."
  @spec splat?(map() | nil) :: boolean()
  def splat?(%{"splat" => _}), do: true
  def splat?(%{splat: _}), do: true
  def splat?(_record), do: false

  @doc """
  A splat run's record for one reader (kumbukumbu/traversal#6): `:her`
  reads it whole; `:other` reads it under `withheld` (the records he
  could not open by hand), by the one projection: an anchor he cannot
  open absent, a route through a waypoint he cannot open dropped whole,
  a record reached only that way absent, every count recomputed, each
  record he sees with its own labels. A door is his only where he could
  open it. Its withheld line is shown to him but for the entries whose
  records are sealed from him (`withheld`), and nothing says anything
  was left out.
  """
  @spec view(map(), MapSet.t(), non_neg_integer(), View.reader()) :: map()
  def view(record, withheld, shown, reader) do
    s = Map.get(record, "splat") || Map.get(record, :splat)
    branches = branches(record)
    vis = &(not MapSet.member?(withheld, &1))
    views = Enum.map(branches, &View.view(&1, withheld, shown, reader))

    items =
      views
      |> Enum.flat_map(fn v -> Enum.flat_map(v.hops, & &1.items) end)
      |> Enum.group_by(& &1.citation)

    # Every route the run recorded, from its record and never from the
    # display (kumbukumbu/edges#3): a route through a record this reader
    # cannot open dropped whole.
    routes = reached_routes(record)
    open = fn r -> vis.(r.start) and Enum.all?(route_names(r), vis) end
    routes_of = fn c -> routes |> Map.get(c, []) |> Enum.filter(open) end
    anchors = Enum.filter(s["anchors"], &vis.(&1["citation"]))

    order =
      Map.new(Enum.with_index(Enum.map(s["anchors"], & &1["citation"]) ++ (s["draws"] || [])))

    placed =
      for p <- s["placed"],
          vis.(p["citation"]),
          [first | rest] <- [items[p["citation"]] || []],
          do: view_placed(p, first, rest, routes_of.(p["citation"]), order)

    cuts = view_cuts(s["cuts"], vis, items)
    {doors, kept} = view_kept(s, reader, vis)
    failed = s["failed"] == true
    start = Enum.map(anchors, &view_anchor(&1, routes_of.(&1["citation"])))

    %{
      expression: projected_expression(s["expression"], anchors, withheld),
      whose: s["whose"],
      audience: s["audience"],
      start: start,
      hops: [%{hop: 1, term: "reached", docs: false, items: placed}],
      documents: [],
      cuts: cuts,
      revisits: 0,
      reached: length(placed),
      filtered: 0,
      doors: doors,
      withheld: kept,
      waypoints: Enum.filter(s["waypoints"] || [], &vis.(&1["citation"])),
      draws: named_draws(s, start ++ placed, vis),
      continues: s["continues"],
      time_cut: s["time_cut"] == true,
      failed: failed,
      notices: view_notices(s["time_cut"] == true, failed, doors, kept)
    }
  end

  # Each drawn record a shown route names, as its start or on the way,
  # that is not itself shown, with the labels the run kept for it: it
  # joins the reader's ledger as a waypoint does (kumbukumbu/domains#17).
  defp named_draws(s, items, vis) do
    labels = Map.new(s["draw_labels"] || [], &{&1["citation"], &1["labels"] || []})
    shown = MapSet.new(items, & &1.citation)

    named =
      items
      |> Enum.flat_map(& &1.all_routes)
      |> Enum.flat_map(&[&1.start | route_names(&1)])
      |> MapSet.new()

    for d <- Enum.uniq(s["draws"] || []),
        vis.(d),
        MapSet.member?(named, d),
        not MapSet.member?(shown, d),
        do: %{"citation" => d, "labels" => Map.get(labels, d, [])}
  end

  # The doors and the withheld line: hers whole, the witness's less what
  # is sealed from him (kumbukumbu/retrieval#15).
  defp view_kept(s, reader, vis) do
    shows? = &(reader == :her or vis.(&1["citation"]))
    {Enum.filter(s["doors"] || [], shows?), Enum.filter(s["withheld"] || [], shows?)}
  end

  defp view_placed(p, first, rest, routes, order) do
    all = if routes == [], do: Enum.filter([first.route | first.routes], &is_map/1), else: routes

    Map.merge(first, %{
      route_count: max(length(all), Enum.sum(Enum.map([first | rest], & &1.route_count))),
      all_routes: all,
      why: why_line(all, order, &short(owner(p["citation"]), &1)),
      anchor: first.route.start,
      by: p["by"],
      labels: p["labels"] || []
    })
  end

  defp owner(citation), do: citation |> Expression.elements() |> hd()

  defp view_cuts(cuts, vis, items) do
    cuts
    |> Enum.filter(&(vis.(&1["citation"]) and Map.has_key?(items, &1["citation"])))
    |> Enum.group_by(&{&1["limit"], &1["anchor"], &1["branch"]})
    |> Enum.map(fn {{limit, anchor, branch}, cs} ->
      %{kind: limit, hop: 1, held_back: length(cs), source: anchor, branch: branch}
    end)
  end

  defp view_anchor(a, routes),
    do: %{
      citation: a["citation"],
      kind: kind(a["citation"]),
      rating: nil,
      route: %{start: a["citation"], steps: []},
      route_count: 1,
      routes: [],
      all_routes: routes,
      why: a["why"],
      similarity: a["similarity"],
      paragraph: a["paragraph"],
      filing: a["filing"],
      labels: a["labels"] || []
    }

  defp view_notices(time_cut, failed, doors, kept) do
    if(time_cut, do: [time_line()], else: []) ++
      if(failed, do: [failed_line()], else: []) ++
      Enum.map(doors, &"#{&1["citation"]} is in #{&1["domain"]}: a door, opened by hand.") ++
      Enum.map(
        kept,
        &"Withheld: #{&1["citation"]} (#{Enum.join(List.wrap(&1["domains"]), ", ")}; #{&1["decision"]})."
      )
  end

  # The expression as this reader may read it: its start names only the
  # anchors he can open, so a withheld one is in no part of it.
  defp projected_expression(text, anchors, withheld) do
    if Enum.any?(withheld, &String.contains?(text || "", &1)) do
      start = start_term(Enum.map(anchors, & &1["citation"]))

      text
      |> String.split("\n")
      |> Enum.map_join("\n", &restart(&1, start))
    else
      text
    end
  end

  defp restart(line, start) do
    case String.split(line, " | ", parts: 2) do
      [_start, rest] -> start <> " | " <> rest
      [only] -> only
    end
  end

  @doc "Every record a splat run's record names."
  @spec citations(map()) :: [String.t()]
  def citations(record) do
    s = Map.get(record, "splat") || Map.get(record, :splat)

    Enum.map(s["anchors"], & &1["citation"]) ++
      s["draws"] ++
      Enum.map(s["placed"] ++ s["cuts"], & &1["citation"]) ++
      Enum.map(
        (s["doors"] || []) ++ (s["withheld"] || []) ++ (s["waypoints"] || []),
        & &1["citation"]
      )
  end

  @doc "The branch records of a splat run's record, as stored."
  @spec branches(map()) :: [map()]
  def branches(record), do: Map.get(record, "branches") || Map.get(record, :branches) || []

  defp kind(citation) do
    case Expression.elements(citation) do
      [_owner, kind | _] -> kind
      _ -> nil
    end
  end
end
