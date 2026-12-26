defmodule Oneiroi.Kumbukumbu.Traversal.View do
  @moduledoc """
  The one projection of a run's record (kumbukumbu#151, #152, #155),
  pure: given the records withheld from this reader, the run rebuilt for
  them, never redacted after the fact. The caller reads it with nothing
  withheld; the witness with what he could not open by hand withheld;
  a delivery past the dyad with what the audience decision withheld.

  A withheld record is absent from every hop's list, every route and the
  documents. A connection counts only from a source still in the
  previous hop's projected set, so a route through a withheld waypoint
  is dropped whole and a record reached only through one is absent; one
  still reached by a visible route stays, its first route, route count,
  rating and place recomputed over the visible connections alone. The
  cuts, the revisits and the reached and filtered tallies are kept only
  where both their ends are visible, and counted again, so nothing
  withheld survives as a number. Nothing here says per record what was
  withheld.

  A continuation's notices are kept as data naming the records behind
  them, and their words are written here, after the projection: one
  naming a withheld record is absent, a change out of a source is
  recounted over the visible records it gained and lost (absent when
  none is left), the records no longer openable are counted over the
  visible ones, and the offer of a fresh run stands only beside a
  revalidation notice the reader is shown, and carries her expression to
  her alone. A record stored before the
  notices were data keeps its words, which she reads whole and no one
  else reads at all.

  A record's first route is its highest-scoring connection; equal scores
  fall to `citation` before `memory`, the table's order within
  `citation` (*cites*, *cited by*, *co-cited by*, *spans*, *used*, *used in*) and
  co-citations by the citing document, out before in within `memory`,
  and then the sources' order (kumbukumbu#150).
  """

  @labels %{
    "cites" => 0,
    "cited by" => 1,
    "co-cited by" => 2,
    "spans" => 3,
    "used" => 4,
    "used in" => 5,
    "learned" => 6,
    "learned (in)" => 7
  }

  @doc "A record's rating over its surviving connections: the unclamped sum per array member, the highest member's (kumbukumbu#150)."
  @spec rating([map()]) :: float()
  def rating([]), do: 0.0

  def rating(conns) do
    conns
    |> Enum.group_by(&Map.get(&1, :member, 0))
    |> Enum.map(fn {_m, cs} ->
      cs |> Enum.uniq_by(&identity/1) |> Enum.map(& &1.score) |> Enum.sum()
    end)
    |> Enum.max()
    |> Kernel.*(1.0)
  end

  @doc "The records on a route, its start first."
  @spec route_nodes(map() | nil) :: [String.t()]
  def route_nodes(nil), do: []
  def route_nodes(%{start: s, steps: steps}), do: [s | Enum.map(steps, & &1.to)]

  @doc "A record's first route: the source's first route with its best connection after it."
  @spec first_route([map()], %{String.t() => map()}, %{String.t() => non_neg_integer()}) :: map()
  def first_route(conns, routes, order) do
    [best | _] = ordered(conns, order)
    extend(routes[best.from], best)
  end

  @typedoc "Who reads: `:her`, the run's caller, or `:other`, a reader it is projected for."
  @type reader :: :her | :other

  @doc """
  The record as `withheld` leaves it for one reader: `%{expression,
  start, hops: [%{hop, term, items, docs}], documents, cuts, revisits,
  reached, filtered, notices}`, each item `%{citation, kind, rating,
  route, route_count, routes}` (`routes` the others shown, at most
  `shown`), each notice its words.
  """
  @spec view(map(), MapSet.t(), non_neg_integer(), reader()) :: map()
  def view(record, withheld, shown, reader \\ :her) do
    vis = &(not MapSet.member?(withheld, &1))
    base = Map.get(record, :base) || %{}
    {start, routes} = start(record.start, base, vis)
    first = record.hops |> List.first(%{hop: 1}) |> Map.get(:hop)
    sets = %{(first - 1) => MapSet.new(start, & &1.citation)}
    order = start |> Enum.map(& &1.citation) |> Enum.with_index() |> Map.new()

    {hops, {_routes, _order, sets}} =
      Enum.map_reduce(record.hops, {routes, order, sets}, fn hop, {routes, order, sets} ->
        items =
          hop.items
          |> Enum.filter(&vis.(&1.citation))
          |> Enum.map(fn item ->
            %{item | conns: Enum.filter(item.conns, &Map.has_key?(order, &1.from))}
          end)
          |> Enum.reject(&(&1.conns == []))
          |> Enum.sort_by(&{-rating(&1.conns), &1.time, &1.citation})

        shown_items = Enum.map(items, &item(&1, routes, order, shown))
        next_routes = Enum.reduce(shown_items, routes, &Map.put(&2, &1.citation, &1.route))

        held =
          Enum.filter(hop.held, fn h ->
            vis.(h.target) and (is_nil(h.source) or Map.has_key?(order, h.source))
          end)

        next_order = items |> Enum.map(& &1.citation) |> Enum.with_index() |> Map.new()

        {%{hop: hop.hop, term: hop.term, docs: hop.docs, items: shown_items, held: held},
         {next_routes, next_order, Map.put(sets, hop.hop, MapSet.new(items, & &1.citation))}}
      end)

    seen = fn [n, s, t | _] -> MapSet.member?(sets[n - 1] || MapSet.new(), s) and vis.(t) end

    %{
      expression: record.expression,
      start: Enum.map(start, &start_item(&1, routes, base, shown, vis)),
      hops: Enum.map(hops, &Map.delete(&1, :held)),
      documents: documents(record, start, hops),
      cuts: cuts(record, hops, vis),
      revisits: Enum.count(record.revisits, seen),
      reached:
        record.reached
        |> Enum.filter(seen)
        |> Enum.map(fn [_n, _s, t] -> t end)
        |> Enum.uniq()
        |> length(),
      filtered: Enum.count(record.filtered, seen),
      notices: notices(record.notices, vis, reader)
    }
  end

  @doc "The records a stored notice names or counts (none for one stored as words)."
  @spec notice_citations(map() | String.t()) :: [String.t()]
  def notice_citations(%{kind: "no_longer_passes"} = n), do: [n.target, n.source]
  def notice_citations(%{kind: "changed"} = n), do: [n.source | n.added ++ n.removed]
  def notice_citations(%{kind: "gone"} = n), do: n.records
  def notice_citations(_notice), do: []

  # A continuation's notices, projected and then written (kumbukumbu/traversal#3).
  defp notices(notices, vis, reader) do
    said = Enum.flat_map(notices, &notice(&1, vis, reader))

    revalidated? =
      Enum.any?(said, &match?({kind, _} when kind in ~w(no_longer_passes changed), &1))

    Enum.flat_map(said, fn
      {"fresh", words} -> if revalidated?, do: [words], else: []
      {_kind, words} -> [words]
    end)
  end

  defp notice(%{kind: "no_longer_passes"} = n, vis, _reader) do
    if vis.(n.target) and vis.(n.source),
      do: [
        {n.kind,
         "#{n.target} no longer passes since run #{n.run}: its connection #{n.connection} from #{n.source} is not followed under #{n.block} now."}
      ],
      else: []
  end

  defp notice(%{kind: "changed"} = n, vis, _reader) do
    added = Enum.count(n.added, vis)
    removed = Enum.count(n.removed, vis)

    if vis.(n.source) and added + removed > 0,
      do: [
        {n.kind,
         "The connections out of #{n.source} have changed since run #{n.run} (#{added} new, #{removed} gone)."}
      ],
      else: []
  end

  defp notice(%{kind: "fresh"} = n, _vis, :her),
    do: [
      {n.kind,
       "What is still valid is returned in the original order. For a fresh run: memory_traverse with expression: #{inspect(n.expression)}."}
    ]

  # The call is hers to make; no other reader is given her expression in it.
  defp notice(%{kind: "fresh"} = n, _vis, _reader),
    do: [
      {n.kind,
       "What is still valid is returned in the original order. A fresh run is hers to call."}
    ]

  defp notice(%{kind: "gone"} = n, vis, _reader) do
    case Enum.count(n.records, vis) do
      0 -> []
      k -> [{n.kind, "#{k} held back by run #{n.run} can no longer be opened, and are left out."}]
    end
  end

  # Stored as words, before notices were data: hers whole, no one else's.
  defp notice(words, _vis, :her) when is_binary(words), do: [{"words", words}]
  defp notice(_words, _vis, _reader), do: []

  # The start set: as written, or for a continuation the held-back records
  # it picks up, each with the routes it was held back on (`base`); one
  # whose every such route crosses a withheld record is absent.
  defp start(start, base, vis) do
    start
    |> Enum.filter(&vis.(&1.citation))
    |> Enum.flat_map(fn s ->
      case Map.fetch(base, s.citation) do
        :error ->
          [{s, %{start: s.citation, steps: []}}]

        {:ok, routes} ->
          routes
          |> Enum.filter(&Enum.all?(route_nodes(&1), vis))
          |> Enum.take(1)
          |> Enum.map(&{s, &1})
      end
    end)
    |> then(fn pairs ->
      {Enum.map(pairs, &elem(&1, 0)), Map.new(pairs, fn {s, r} -> {s.citation, r} end)}
    end)
  end

  defp start_item(s, routes, base, shown, vis) do
    case Map.fetch(base, s.citation) do
      :error ->
        %{
          citation: s.citation,
          kind: s.kind,
          rating: nil,
          route: routes[s.citation],
          route_count: 1,
          routes: []
        }

      {:ok, all} ->
        # Held back with these routes; recounted over the visible ones.
        [first | rest] = Enum.filter(all, &Enum.all?(route_nodes(&1), vis))

        %{
          citation: s.citation,
          kind: s.kind,
          rating:
            [first | rest] |> Enum.map(&List.last(&1.steps).score) |> Enum.sum() |> Kernel.*(1.0),
          route: first,
          route_count: length(rest) + 1,
          routes: Enum.take(rest, shown)
        }
    end
  end

  defp item(item, routes, order, shown) do
    all = item.conns |> ordered(order) |> Enum.map(&extend(routes[&1.from], &1))
    [first | rest] = all

    %{
      citation: item.citation,
      kind: item.kind,
      rating: rating(item.conns),
      route: first,
      route_count: length(all),
      routes: Enum.take(rest, shown)
    }
  end

  # Every surviving connection into a record once (a connection that
  # passed two array members' filters is one route), best first.
  defp ordered(conns, order) do
    conns
    |> Enum.uniq_by(&identity/1)
    |> Enum.sort_by(&{-&1.score, Map.fetch!(@labels, &1.label), &1.via || "", order[&1.from]})
  end

  defp identity(c), do: {c.from, c.to, c.type, c.label, c.via, c.dir}

  defp extend(%{start: s, steps: steps}, c),
    do: %{
      start: s,
      steps:
        steps ++
          [%{from: c.from, to: c.to, type: c.type, label: c.label, via: c.via, score: c.score}]
    }

  # The documents of every `( )` term's projected working set, once a run,
  # in the order they were first delivered.
  defp documents(record, start, hops) do
    starts = if record.start_docs, do: Enum.map(start, & &1.citation), else: []

    (starts ++
       Enum.flat_map(hops, &if(&1.docs, do: Enum.map(&1.items, fn i -> i.citation end), else: [])))
    |> Enum.uniq()
  end

  defp cuts(record, hops, vis) do
    start_cut =
      case Enum.count(record.held_start, vis) do
        0 -> []
        n -> [%{kind: "total", hop: 0, held_back: n, source: nil}]
      end

    start_cut ++
      Enum.flat_map(hops, fn hop ->
        hop.held
        |> Enum.group_by(&{&1.kind, &1.source})
        |> Enum.sort_by(fn {{kind, source}, _} -> {kind_rank(kind), source || ""} end)
        |> Enum.map(fn {{kind, source}, hs} ->
          %{
            kind: kind,
            hop: hop.hop,
            held_back: hs |> Enum.map(& &1.target) |> Enum.uniq() |> length(),
            source: source
          }
        end)
      end)
  end

  defp kind_rank("fanout"), do: 0
  defp kind_rank("results"), do: 1
  defp kind_rank("total"), do: 2
end
