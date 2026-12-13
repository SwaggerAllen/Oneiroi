defmodule Oneiroi.Kumbukumbu.Traversal.Engine do
  @moduledoc """
  One run of a parsed expression over a graph (kumbukumbu#149, #150),
  pure but for the graph's reads: what each hop gathered, dropped,
  filtered, matched, cut and kept, written as the run's record. What a
  reader sees of that record, routes and ratings and counts included, is
  `Oneiroi.Kumbukumbu.Traversal.View`'s, the one projection, so the
  caller's answer and every other reader's are computed the same way.

  The graph is a map of three reads, so a test can hand one in:

  - `nodes`: given citations, the ones the caller can open, each with
    its kind (`"bookmark"` or `"turn"`) and its time, `[instant, tiebreak]`
    (creation order for bookmarks, transcript order for turns). A record
    the caller cannot open is absent, never passed through (#152).
  - `conns`: given sources and a direction, every connection out of them
    that way (#149's table): `%{from, to, type, label, via, score, dir}`,
    a citation stored both ways once under `both`, through its out entry,
    and a learned edge each way as its own.
  - `resolve`: given a start selector's elements and a limit, the
    citations the caller can open that it spells.

  A hop, in #150's order: the block in force (the expression's defaults,
  overridden key by key by the hop's own, and by an array member's own);
  the sources, the previous working set in its order; every connection
  out of them; a connection into a record the caller cannot open
  dropped, one into a record on the source's own first route (its start
  included) stopped as a revisit; each pair filtered type by type (a
  learned edge in and one out apart); each target matched against the
  term; each source's top `fanout` kept by its own pair score, the rest
  held back; each target rated over every surviving connection from
  every source; `results=` keeping the top N per member; the members
  merged, a record at its highest member rating; the run's `total` cap;
  what survives, in the total order, the next hop's sources.

  `caps` is `%{fanout: f, total: t}`; `nil` for either is uncapped
  (default context's run, #154).

  A hop out of a turn by what the turn cites (a turn among its sources,
  followed `out` or `both` with citations not `off`) is refused by name,
  hop and turn named, and the run with it (#148, #149): a turn's own
  citations wait on citation identity, never answered empty.
  """

  alias Oneiroi.Kumbukumbu.Traversal.Expression
  alias Oneiroi.Kumbukumbu.Traversal.View

  @type graph :: %{
          nodes: ([String.t()] -> %{String.t() => map()}),
          conns: ([String.t()], :out | :in | :both -> [map()]),
          resolve: ([String.t()], non_neg_integer() | nil -> [String.t()])
        }

  @doc """
  Runs `ast` over `graph`. Answers the run's record (see the moduledoc)
  and, for default context's arithmetic, `gathered`: every connection
  the first hop's members read out of the start, before anything was
  filtered (never kept on the record); or `{:refused, reason}` for a hop
  out of a turn by what it cites.
  """
  @spec run(Expression.t(), graph(), map()) ::
          %{record: map(), gathered: [map()]} | {:refused, String.t()}
  def run(ast, graph, caps) do
    start_cits = ast.start |> starts(graph, caps[:total]) |> Enum.uniq()
    nodes = graph.nodes.(start_cits)

    start =
      start_cits
      |> Enum.filter(&Map.has_key?(nodes, &1))
      |> Enum.map(&Map.merge(%{citation: &1}, Map.take(nodes[&1], [:kind, :time])))
      |> Enum.sort_by(&{&1.time, &1.citation})

    {start, held_start} = cap_start(start, caps[:total])
    routes = Map.new(start, &{&1.citation, %{start: &1.citation, steps: []}})

    case from(start, routes, Enum.with_index(ast.hops, 1), ast.defaults, graph, caps) do
      {:refused, reason} ->
        {:refused, reason}

      %{record: record, gathered: gathered} ->
        record =
          Map.merge(record, %{
            expression: ast.text,
            start_docs: ast.start.docs,
            held_start: Enum.map(held_start, & &1.citation)
          })

        %{record: record, gathered: gathered}
    end
  end

  @doc """
  Runs `hops` (each with its number) from `start`, whose first routes are
  `routes`: the rest of a run, or of a continuation that picks up a cut
  at an intermediate hop (kumbukumbu#151). The record it answers holds
  no expression and no start cut; the caller adds them. A hop out of a
  turn by what it cites refuses the whole: `{:refused, reason}`.
  """
  @spec from([map()], map(), [{map(), pos_integer()}], map(), graph(), map()) ::
          %{record: map(), gathered: [map()]} | {:refused, String.t()}
  def from(start, routes, hops, defaults, graph, caps) do
    state = %{
      prev: start,
      routes: routes,
      kept: MapSet.new(start, & &1.citation),
      hops: [],
      revisits: [],
      reached: [],
      filtered: [],
      notices: [],
      gathered: nil
    }

    hops
    |> Enum.reduce_while(state, fn {hop, n}, st ->
      block = Expression.in_force(defaults, hop.block)

      case turn_out(st.prev, members(hop.term, block), n) do
        nil -> {:cont, hop(st, n, hop, defaults, graph, caps)}
        reason -> {:halt, {:refused, reason}}
      end
    end)
    |> finish(start)
  end

  defp finish({:refused, reason}, _start), do: {:refused, reason}

  defp finish(state, start) do
    record = %{
      start: start,
      start_docs: false,
      held_start: [],
      hops: Enum.reverse(state.hops),
      revisits: Enum.reverse(state.revisits),
      reached: Enum.reverse(state.reached),
      filtered: Enum.reverse(state.filtered),
      notices: Enum.reverse(state.notices)
    }

    %{record: record, gathered: state.gathered || []}
  end

  # A start is the start set in time order: literals as written, each
  # selector resolved to what the caller can open that it spells.
  defp starts(%{kind: :atom, literal: true, text: t}, _graph, _limit), do: [t]
  # Resolved whole: the run's total cap then cuts it, named (kumbukumbu#150).
  defp starts(%{kind: :atom, elements: els}, graph, _limit), do: graph.resolve.(els, nil)

  defp starts(%{kind: :array, members: ms}, graph, limit),
    do: Enum.flat_map(ms, &starts(&1.term, graph, limit))

  defp cap_start(start, nil), do: {start, []}
  defp cap_start(start, total), do: Enum.split(start, total)

  defp hop(st, n, hop, defaults, graph, caps) do
    block = Expression.in_force(defaults, hop.block)
    members = members(hop.term, block)
    sources = Enum.map(st.prev, & &1.citation)
    order = sources |> Enum.with_index() |> Map.new()

    by_dir =
      members
      |> Enum.map(fn {b, _t} -> b.dir end)
      |> Enum.uniq()
      |> Map.new(&{&1, if(sources == [], do: [], else: graph.conns.(sources, &1))})

    targets = by_dir |> Map.values() |> List.flatten() |> Enum.map(& &1.to) |> Enum.uniq()
    nodes = if targets == [], do: %{}, else: graph.nodes.(targets)

    {results, {st, _have}} =
      members
      |> Enum.with_index()
      |> Enum.map_reduce({st, %{}}, fn {{b, term}, mi}, {st, have} ->
        {result, seen} =
          member(
            st,
            %{n: n, mi: mi, block: b, term: term, caps: caps, order: order},
            by_dir[b.dir],
            nodes
          )

        {result, tally(st, have, seen)}
      end)

    st =
      if is_nil(st.gathered),
        do: %{st | gathered: by_dir |> Map.values() |> List.flatten()},
        else: st

    merged =
      results
      |> Enum.flat_map(fn r -> r.kept end)
      |> Enum.group_by(& &1.citation)
      |> Enum.map(fn {c, parts} ->
        %{
          citation: c,
          kind: hd(parts).kind,
          time: hd(parts).time,
          conns: Enum.flat_map(parts, & &1.conns)
        }
      end)
      |> Enum.sort_by(&{-View.rating(&1.conns), &1.time, &1.citation})

    {items, total_held, kept} = cap_total(merged, st.kept, caps[:total], n)
    held = Enum.flat_map(results, & &1.held) ++ total_held

    routes =
      Enum.reduce(items, st.routes, fn item, acc ->
        Map.put(acc, item.citation, View.first_route(item.conns, st.routes, order))
      end)

    entry = %{
      hop: n,
      term: Expression.render(hop.term),
      docs: hop.term.docs,
      items: items,
      held: held
    }

    %{st | prev: items, routes: routes, kept: kept, hops: [entry | st.hops]}
  end

  defp members(%{kind: :array, members: ms}, block),
    do: Enum.map(ms, &{Expression.in_force(block, &1.block), &1.term})

  defp members(term, block), do: [{block, term}]

  # A turn's own citations are not in the table until citation identity
  # covers them (kumbukumbu#148, #149): a hop that would follow them is
  # refused by name, never answered empty.
  defp turn_out(sources, members, n) do
    out? =
      Enum.any?(members, fn {b, _t} -> b.dir in [:out, :both] and b.citation != :off end)

    case Enum.find(sources, &(&1.kind == "turn")) do
      %{citation: turn} when out? ->
        "hop #{n} follows what a turn cites, out of #{turn}: a turn's own citations wait on citation identity, so no hop follows them yet; follow a turn {dir=in} for the bookmarks that span it"

      _ ->
        nil
    end
  end

  defp member(st, m, conns, nodes) do
    # (3) rights, then revisits.
    open = Enum.filter(conns, &Map.has_key?(nodes, &1.to))

    {revisits, live} =
      Enum.split_with(open, fn c -> c.to in View.route_nodes(st.routes[c.from]) end)

    # (4) thresholds, a pair type by type (a learned edge each way apart).
    {passed, below} =
      live
      |> Enum.group_by(&{&1.from, &1.to, &1.type, if(&1.type == "memory", do: &1.dir)})
      |> Enum.split_with(fn {{_f, _t, type, _d}, cs} ->
        passes?(Enum.sum(Enum.map(cs, & &1.score)), threshold(m.block, type))
      end)

    passed = Enum.flat_map(passed, fn {_k, cs} -> cs end)
    below = Enum.flat_map(below, fn {_k, cs} -> cs end)

    # (5) the target term.
    {matched, unmatched} = Enum.split_with(passed, &matches?(m.term, &1.to))

    seen = %{
      revisits: Enum.map(revisits, &[m.n, &1.from, &1.to]),
      reached: Enum.map(live, &[m.n, &1.from, &1.to]),
      filtered:
        Enum.map(below, &[m.n, &1.from, &1.to, "threshold"]) ++
          Enum.map(unmatched, &[m.n, &1.from, &1.to, "term"])
    }

    matched =
      matched |> Enum.sort_by(&{m.order[&1.from], &1.to}) |> Enum.map(&Map.put(&1, :member, m.mi))

    # (6) fan-out per source, by its own pair score in the total order.
    {kept_conns, fan_held} = fanout(matched, nodes, m)

    # (7) ratings, (8) results= per member.
    targets =
      kept_conns
      |> Enum.group_by(& &1.to)
      |> Enum.map(fn {c, cs} ->
        %{citation: c, kind: nodes[c].kind, time: nodes[c].time, conns: cs}
      end)
      |> Enum.sort_by(&{-View.rating(&1.conns), &1.time, &1.citation})

    {kept, results_held} =
      case m.block[:results] do
        nil -> {targets, []}
        n -> Enum.split(targets, n)
      end

    results_held =
      Enum.map(
        results_held,
        &%{
          kind: "results",
          hop: m.n,
          member: m.mi,
          source: nil,
          target: &1.citation,
          conns: &1.conns
        }
      )

    {%{kept: kept, held: fan_held ++ results_held}, seen}
  end

  # A hop's tallies hold each connection once, whatever the number of
  # members that read it: a member's entries join the hop's only past
  # the count an earlier member already put there, so an array of N
  # members over C connections records C entries, never N × C
  # (kumbukumbu#150). Two connections of one pair in one member (a
  # citation and a learned edge) stay two entries.
  defp tally(st, have, seen) do
    Enum.reduce([:revisits, :reached, :filtered], {st, have}, fn key, {st, have} ->
      {list, have} = join(key, seen[key], Map.get(st, key), have)
      {Map.put(st, key, list), have}
    end)
  end

  defp join(key, entries, acc, have) do
    {acc, have, _local} =
      Enum.reduce(entries, {acc, have, %{}}, fn e, {acc, have, local} ->
        k = Map.get(local, e, 0) + 1
        local = Map.put(local, e, k)

        if k > Map.get(have, {key, e}, 0),
          do: {[e | acc], Map.put(have, {key, e}, k), local},
          else: {acc, have, local}
      end)

    {acc, have}
  end

  defp fanout(matched, _nodes, %{caps: %{fanout: nil}}), do: {matched, []}

  defp fanout(matched, nodes, %{caps: %{fanout: f}} = m) do
    matched
    |> Enum.group_by(& &1.from)
    |> Enum.sort_by(fn {s, _} -> m.order[s] end)
    |> Enum.reduce({[], []}, fn {source, cs}, {kept, held} ->
      ranked =
        cs
        |> Enum.group_by(& &1.to)
        |> Enum.sort_by(fn {t, tcs} ->
          {-Enum.sum(Enum.map(tcs, & &1.score)), nodes[t].time, t}
        end)

      {keep, cut} = Enum.split(ranked, f)

      cut =
        Enum.map(
          cut,
          fn {t, tcs} ->
            %{kind: "fanout", hop: m.n, member: m.mi, source: source, target: t, conns: tcs}
          end
        )

      {kept ++ Enum.flat_map(keep, fn {_t, tcs} -> tcs end), held ++ cut}
    end)
  end

  defp cap_total(merged, kept, nil, _n),
    do: {merged, [], Enum.reduce(merged, kept, &MapSet.put(&2, &1.citation))}

  defp cap_total(merged, kept, total, n) do
    Enum.reduce(merged, {[], [], kept}, fn item, {items, held, kept} ->
      cond do
        MapSet.member?(kept, item.citation) ->
          {items ++ [item], held, kept}

        MapSet.size(kept) < total ->
          {items ++ [item], held, MapSet.put(kept, item.citation)}

        true ->
          {items,
           held ++
             [
               %{
                 kind: "total",
                 hop: n,
                 member: nil,
                 source: nil,
                 target: item.citation,
                 conns: item.conns
               }
             ], kept}
      end
    end)
  end

  defp threshold(block, "citation"), do: Map.get(block, :citation, :all)
  defp threshold(block, "memory"), do: Map.get(block, :memory, :positive)

  @doc "Whether one pair's score for one type passes that type's threshold (kumbukumbu#150)."
  @spec passes?(float(), Expression.threshold()) :: boolean()
  def passes?(_score, :all), do: true
  def passes?(_score, :off), do: false
  def passes?(score, :positive), do: score > 0
  def passes?(score, min) when is_float(min), do: score >= min

  defp matches?(%{kind: :atom, elements: els}, citation),
    do: Expression.spells?(els, Expression.elements(citation))

  defp matches?(%{kind: :array, members: ms}, citation),
    do: Enum.any?(ms, &matches?(&1.term, citation))
end
