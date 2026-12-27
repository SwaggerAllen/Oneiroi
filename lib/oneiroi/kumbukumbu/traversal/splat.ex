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
  # after its start. The first: citations both ways (stored both ways, so
  # `out` reaches cites, cited by and co-cited by), positive learned
  # connections outward; spans and uses (scored 0) not followed.
  @anchor_branches [
    "{citation=positive, memory=positive, dir=out} **",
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
    slug = Keyword.fetch!(opts, :slug)
    graph = Keyword.fetch!(opts, :graph)
    draws = Keyword.get(opts, :draws, [])
    carried = MapSet.new(Keyword.get(opts, :carried, []))
    limits = Keyword.get_lazy(opts, :limits, &limits/0)
    name = Keyword.get(opts, :name, &short(slug, &1))
    branches = Keyword.get(opts, :branches, @anchor_branches)
    whose = Keyword.get(opts, :whose, "platform")

    starts = Enum.map(anchors, & &1.citation)
    runnable = Enum.filter(starts, &startable?/1)
    drawn = Enum.filter(draws, &startable?/1)

    ran = for b <- branches, ast = parsed(runnable, b), ast != nil, do: {b, ast}

    plans =
      Enum.map(ran, &elem(&1, 1)) ++ for ast <- [parsed(drawn, @draw_branch)], ast != nil, do: ast

    # The expression as it ran: the branches the language reaches now (a
    # branch whose selector it does not reach yet runs once it does).
    expression =
      expression_text(starts, if(ran == [], do: branches, else: Enum.map(ran, &elem(&1, 0))))

    case run(plans, graph, limits.ms) do
      :timeout ->
        result = %{
          placed: [],
          cuts: [],
          routes: %{},
          time_cut: true,
          text: time_line()
        }

        Map.merge(result, %{
          expression: expression,
          record: record(anchors, draws, result, [], whose, expression)
        })

      records ->
        candidates = gather(records)
        excluded = MapSet.union(MapSet.new(starts ++ draws), carried)

        own =
          for {c, cand} <- candidates, c in starts or c in draws, into: %{}, do: {c, cand.routes}

        pool =
          for {c, cand} <- candidates, not MapSet.member?(excluded, c), into: %{}, do: {c, cand}

        lines = if pool == %{}, do: %{}, else: Keyword.fetch!(opts, :lines).(Map.keys(pool))
        sources = starts ++ draws
        order = Map.new(Enum.with_index(sources))

        pool =
          for {c, cand} <- pool,
              line = lines[c],
              is_binary(line),
              why = why(cand, order, name),
              why != nil,
              into: %{},
              do: {c, Map.merge(cand, %{line: line, why: why, anchor: anchor_of(cand, order)})}

        word_order = Keyword.get(opts, :word_order, fn _ -> [] end)
        result = place(pool, sources, word_order, limits)

        result =
          Map.merge(result, %{
            routes: own,
            time_cut: false,
            text: text(result, anchors, branches, name)
          })

        Map.merge(result, %{
          expression: expression,
          record: record(anchors, draws, result, records, whose, expression)
        })
    end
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

  defp run(plans, graph, ms) do
    task =
      Task.async(fn ->
        Enum.map(plans, fn ast ->
          %{record: rec} = Engine.run(ast, graph, %{fanout: nil, total: nil})
          rec
        end)
      end)

    case Task.yield(task, ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, records} -> records
      _late -> :timeout
    end
  end

  # Every record any branch reached, with every connection into it and
  # every route the run recorded to it: a hop's routes are its source's
  # routes, each extended by the connection.
  defp gather(records) do
    Enum.reduce(records, %{}, fn rec, acc ->
      starts = Map.new(rec.start, &{&1.citation, [%{start: &1.citation, steps: []}]})

      {acc, _routes} =
        Enum.reduce(rec.hops, {acc, starts}, fn hop, {acc, routes} ->
          hop_routes =
            Map.new(hop.items, fn item ->
              {item.citation,
               for(c <- item.conns, r <- Map.get(routes, c.from, []), do: extend(r, c))}
            end)

          acc =
            Enum.reduce(hop.items, acc, fn item, acc ->
              new = hop_routes[item.citation]

              Map.update(
                acc,
                item.citation,
                %{
                  citation: item.citation,
                  kind: item.kind,
                  time: item.time,
                  conns: item.conns,
                  routes: new
                },
                &%{&1 | conns: &1.conns ++ item.conns, routes: Enum.uniq(&1.routes ++ new)}
              )
            end)

          {acc, Map.merge(routes, hop_routes, fn _k, a, b -> Enum.uniq(a ++ b) end)}
        end)

      acc
    end)
    |> Map.new(fn {c, cand} ->
      {c, Map.merge(cand, %{rating: View.rating(cand.conns), length: shortest(cand.routes)})}
    end)
  end

  defp extend(%{start: s, steps: steps}, c),
    do: %{
      start: s,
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

    cond do
      via == nil or to == nil ->
        nil

      true ->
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

  defp place(pool, sources, word_order, limits) do
    state = %{placed: [], lines: 0, tokens: 0, per_anchor: %{}}
    {state, _share_tokens} = share(pool, sources, word_order, limits, state)

    ranked =
      pool
      |> Map.values()
      |> Enum.sort_by(&{-&1.rating, &1.length, &1.time, &1.citation})

    {state, cuts} =
      Enum.reduce(ranked, {state, []}, fn cand, {st, cuts} ->
        if placed?(st, cand.citation) do
          {st, cuts}
        else
          cost = cost(cand, st)

          cond do
            st.lines >= limits.lines ->
              {st, cuts ++ [cut(cand, "lines")]}

            Map.get(st.per_anchor, cand.anchor, 0) >= limits.per_anchor ->
              {st, cuts ++ [cut(cand, "per_anchor")]}

            st.tokens + cost > limits.tokens ->
              {st, cuts ++ [cut(cand, "tokens")]}

            true ->
              {put(st, cand, cand.anchor, "rating", cost), cuts}
          end
        end
      end)

    %{placed: Enum.reverse(state.placed), cuts: cuts}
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
        Enum.reduce(targets, {st, share_tokens, 0}, fn t, {st, used, k} ->
          cand = pool[t]
          cost = cost(cand, st)

          cond do
            placed?(st, t) -> {st, used, k}
            k >= limits.per_source -> {st, used, k}
            share_count(st) >= limits.share_lines -> {st, used, k}
            st.lines >= limits.lines -> {st, used, k}
            Map.get(st.per_anchor, source, 0) >= limits.per_anchor -> {st, used, k}
            used + cost > limits.share_tokens or st.tokens + cost > limits.tokens -> {st, used, k}
            true -> {put(st, cand, source, "share", cost), used + cost, k + 1}
          end
        end)

      {st, share_tokens}
    end)
  end

  defp cited_from(pool, source) do
    pool
    |> Map.values()
    |> Enum.filter(&cites?(&1, source))
    |> Enum.map(& &1.citation)
    |> Enum.sort()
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

  defp cut(cand, limit), do: %{citation: cand.citation, anchor: cand.anchor, limit: limit}

  # ---- the room's words ----

  defp text(%{placed: [], cuts: []}, _anchors, _branches, _name), do: nothing_line()

  defp text(%{placed: placed, cuts: cuts}, _anchors, branches, name) do
    lines = Enum.map(placed, &line/1)
    Enum.join(lines ++ cut_line(cuts, branches, name), "\n")
  end

  @doc "The line a splat that reached nothing past its anchors shows."
  @spec nothing_line() :: String.t()
  def nothing_line, do: "Nothing was reached past the anchors."

  @doc "The line a splat whose traversal passed its time bound shows."
  @spec time_line() :: String.t()
  def time_line, do: "The spread was cut short by time; the anchors stand."

  defp cut_line([], _branches, _name), do: []

  defp cut_line(cuts, branches, name) do
    by_anchor = cuts |> Enum.uniq_by(& &1.citation) |> Enum.group_by(& &1.anchor)
    anchors = cuts |> Enum.map(& &1.anchor) |> Enum.uniq()
    total = by_anchor |> Map.values() |> Enum.map(&length/1) |> Enum.sum()

    counts = Enum.map_join(anchors, ", ", &"#{length(by_anchor[&1])} from #{name.(&1)}")
    call = start_term(anchors) <> " | " <> hd(branches)

    [
      "Left out: #{total} reached (#{counts}). memory (action: traverse, expression: #{inspect(call)}) continues them."
    ]
  end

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
            &%{"citation" => &1.citation, "anchor" => &1.anchor, "limit" => &1.limit}
          ),
        "time_cut" => result.time_cut,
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

    anchors = Enum.filter(s["anchors"], &vis.(&1["citation"]))

    placed =
      for p <- s["placed"], vis.(p["citation"]), [first | rest] <- [items[p["citation"]] || []] do
        Map.merge(first, %{
          route_count: Enum.sum(Enum.map([first | rest], & &1.route_count)),
          anchor: first.route.start,
          by: p["by"],
          labels: p["labels"] || []
        })
      end

    cuts =
      s["cuts"]
      |> Enum.filter(&(vis.(&1["citation"]) and Map.has_key?(items, &1["citation"])))
      |> Enum.group_by(&{&1["limit"], &1["anchor"]})
      |> Enum.map(fn {{limit, anchor}, cs} ->
        %{kind: limit, hop: 1, held_back: length(cs), source: anchor}
      end)

    doors = Enum.filter(s["doors"] || [], &(reader == :her or vis.(&1["citation"])))
    kept = Enum.filter(s["withheld"] || [], &(reader == :her or vis.(&1["citation"])))

    %{
      expression: projected_expression(s["expression"], anchors, withheld),
      whose: s["whose"],
      audience: s["audience"],
      start:
        Enum.map(anchors, fn a ->
          %{
            citation: a["citation"],
            kind: kind(a["citation"]),
            rating: nil,
            route: %{start: a["citation"], steps: []},
            route_count: 1,
            routes: [],
            why: a["why"],
            similarity: a["similarity"],
            paragraph: a["paragraph"]
          }
        end),
      hops: [%{hop: 1, term: "reached", docs: false, items: placed}],
      documents: [],
      cuts: cuts,
      revisits: 0,
      reached: length(placed),
      filtered: 0,
      doors: doors,
      withheld: kept,
      time_cut: s["time_cut"] == true,
      notices:
        if(s["time_cut"] == true, do: [time_line()], else: []) ++
          Enum.map(doors, &"#{&1["citation"]} is in #{&1["domain"]}: a door, opened by hand.") ++
          Enum.map(
            kept,
            &"Withheld: #{&1["citation"]} (#{Enum.join(List.wrap(&1["domains"]), ", ")}; #{&1["decision"]})."
          )
    }
  end

  # The expression as this reader may read it: its start names only the
  # anchors he can open, so a withheld one is in no part of it.
  defp projected_expression(text, anchors, withheld) do
    if Enum.any?(withheld, &String.contains?(text || "", &1)) do
      start = start_term(Enum.map(anchors, & &1["citation"]))

      text
      |> String.split("\n")
      |> Enum.map_join("\n", fn line ->
        case String.split(line, " | ", parts: 2) do
          [_start, rest] -> start <> " | " <> rest
          [only] -> only
        end
      end)
    else
      text
    end
  end

  @doc "Every record a splat run's record names."
  @spec citations(map()) :: [String.t()]
  def citations(record) do
    s = Map.get(record, "splat") || Map.get(record, :splat)

    Enum.map(s["anchors"], & &1["citation"]) ++
      s["draws"] ++
      Enum.map(s["placed"] ++ s["cuts"], & &1["citation"]) ++
      Enum.map((s["doors"] || []) ++ (s["withheld"] || []), & &1["citation"])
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
