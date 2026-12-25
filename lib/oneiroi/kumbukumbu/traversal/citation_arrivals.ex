defmodule Oneiroi.Kumbukumbu.Traversal.CitationArrivals do
  @moduledoc """
  A single authored hop from the lines default context actually showed
  (kumbukumbu#180 to #183). The walk saves its admitted routes and cuts
  in encounter order. A read-back uses that record without running the
  walk again or opening any additional targets.
  """

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.Traversal.Graph

  @label "cited_memories"
  @origin "citation_arrivals"
  @heading "# Cited memories"
  @reason "one hop from citations authored in the bookmark index and random draw"

  def label, do: @label
  def origin, do: @origin
  def reason, do: @reason

  @doc "Walks ordered source rows. The resolver supplies the target's admitted index line."
  def walk(sources, returned, carried, resolve, limits) do
    initial = %{arrivals: [], routes: [], cuts: [], diagnostics: []}

    result =
      Enum.reduce(sources, initial, fn source, state ->
        source
        |> occurrences()
        |> Enum.reduce({state, 0}, fn occurrence, {acc, count} ->
          visit(source.number, occurrence, acc, count, returned, carried, resolve, limits)
        end)
        |> elem(0)
      end)

    result
    |> sort_hops()
    |> fit_tokens(limits.tokens)
    |> Map.update!(:routes, &without_order/1)
    |> Map.update!(:cuts, &without_order/1)
  end

  defp sort_hops(result) do
    %{
      result
      | routes: Enum.sort_by(result.routes, & &1.order),
        cuts: Enum.sort_by(result.cuts, & &1.order)
    }
  end

  defp without_order(hops), do: Enum.map(hops, &Map.delete(&1, :order))

  defp occurrences(source) do
    source
    |> Map.get(:authored_citations, [])
    |> List.wrap()
    |> Enum.reject(& &1["revoked"])
    |> Enum.sort_by(& &1["ordinal"])
    |> Enum.uniq_by(fn occurrence ->
      {occurrence["target"] || occurrence["citation"], occurrence["pin"]}
    end)
  end

  defp visit(source, occurrence, state, count, returned, carried, resolve, limits) do
    target = occurrence["target"]

    case qualify(occurrence, source, carried, resolve) do
      {:ok, line} ->
        place(source, target, line, state, count, returned, limits)

      {:diagnostic, why} ->
        detail = %{source: source, citation: occurrence["citation"], why: why}
        {%{state | diagnostics: state.diagnostics ++ [detail]}, count}

      :skip ->
        {state, count}
    end
  end

  defp qualify(%{"kind" => kind}, _source, _carried, _resolve) when kind != "bookmark",
    do: {:diagnostic, "this kind is outside common retrieval"}

  defp qualify(%{"bound" => false}, _source, _carried, _resolve),
    do: {:diagnostic, "unbound for following"}

  defp qualify(%{"target" => nil}, _source, _carried, _resolve), do: :skip

  defp qualify(%{"target" => source}, source, _carried, _resolve), do: :skip

  defp qualify(%{"pin" => pin}, _source, _carried, _resolve) when is_binary(pin),
    do: {:diagnostic, "the bookmark does not have a readable pinned revision"}

  defp qualify(%{"target" => target}, _source, carried, resolve) do
    if MapSet.member?(carried, target), do: :skip, else: resolve.(target)
  end

  defp place(source, target, line, state, count, returned, limits) do
    hop = %{source: source, target: target, order: length(state.routes) + length(state.cuts)}

    cond do
      Enum.any?(state.routes, &(&1.source == source and &1.target == target)) ->
        {state, count}

      MapSet.member?(returned, target) or Enum.any?(state.arrivals, &(&1.target == target)) ->
        {%{state | routes: state.routes ++ [hop]}, count}

      count >= limits.per_source or length(state.arrivals) >= limits.lines ->
        {%{state | cuts: state.cuts ++ [hop]}, count}

      true ->
        arrival = %{target: target, line: line}
        {recovered, cuts} = Enum.split_with(state.cuts, &(&1.target == target))

        {%{
           state
           | arrivals: state.arrivals ++ [arrival],
             routes: state.routes ++ recovered ++ [hop],
             cuts: cuts
         }, count + 1}
    end
  end

  # Render with every route and the cut footer in place before applying
  # the token allowance. Shrinking the suffix preserves the walk's order.
  defp fit_tokens(%{arrivals: []} = result, _budget), do: result

  defp fit_tokens(result, budget) do
    if Retrieval.index_tokens(text(result)) <= budget do
      result
    else
      {last, kept} = List.pop_at(result.arrivals, -1)
      {cut, routes} = Enum.split_with(result.routes, &(&1.target == last.target))

      fit_tokens(
        sort_hops(%{result | arrivals: kept, routes: routes, cuts: cut ++ result.cuts}),
        budget
      )
    end
  end

  @doc "Renders the room, including the mandatory disclosure when only cuts remain."
  def text(result) do
    lines = Enum.map(result.arrivals, &(&1.line <> mark(result.routes, &1.target)))
    footer = cut_text(result.cuts)
    if lines == [] and footer == [], do: "", else: Enum.join([@heading | lines ++ footer], "\n")
  end

  defp mark(routes, target) do
    [first | others] = sources_for(routes, target)

    case length(others) do
      0 -> " (cited by ##{first})"
      1 -> " (cited by ##{first} and 1 other)"
      n -> " (cited by ##{first} and #{n} others)"
    end
  end

  defp sources_for(routes, target),
    do: for(%{target: ^target, source: source} <- routes, do: source)

  defp cut_text([]), do: []

  defp cut_text(cuts) do
    cuts = Enum.uniq_by(cuts, & &1.target)
    by_source = Enum.group_by(cuts, & &1.source)

    counts =
      cuts
      |> Enum.uniq_by(& &1.source)
      |> Enum.map_join(", ", fn %{source: source} ->
        count = by_source[source] |> Enum.uniq_by(& &1.target) |> length()
        "#{count} cited by ##{source}"
      end)

    ["Left out: #{counts}. Use memory with action traverse from those sources to reach them."]
  end

  @doc "The run's persistent data. The displayed lines live in the context text store."
  def record(result, slug) do
    %{
      expression: "Authored citations from the bookmark index and random draw",
      record: %{
        "slug" => slug,
        "arrivals" => Enum.map(result.arrivals, & &1.target),
        "routes" => Enum.map(result.routes, &wire/1),
        "cuts" => Enum.map(result.cuts, &wire/1),
        "score" => Config.fetch!(:kumbukumbu, :edge_citation_permille) / 1000,
        "diagnostics" => Enum.map(result.diagnostics, &wire/1)
      }
    }
  end

  defp wire(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp routes(record, key) do
    for %{"source" => source, "target" => target} <- record[key],
        do: %{source: source, target: target}
  end

  @doc "The authored path on each return, keyed at the same grain as the learned paths."
  def return_paths(record) do
    record
    |> routes("routes")
    |> Enum.group_by(&"bookmark/#{&1.target}", &return_path/1)
  end

  defp return_path(%{source: source, target: target}) do
    hop = Graph.authored_citation(nil, source, target, 0.0)
    [Map.take(hop, [:from, :to, :type, :label])]
  end

  def numbers(record) do
    record
    |> all_routes()
    |> Enum.flat_map(&[&1.source, &1.target])
    |> Enum.uniq()
  end

  defp all_routes(record), do: routes(record, "routes") ++ routes(record, "cuts")

  @doc "Reconstructs the context section from its verified text and surviving recorded routes."
  def project_text(record, text, visible) do
    all = routes(record, "routes")
    kept = project(all, visible)
    cuts = project(routes(record, "cuts"), visible)

    lines =
      for line <- String.split(text, "\n"),
          [_, number] <- [Regex.run(~r/^#(\d+) /, line)],
          into: %{},
          do: {String.to_integer(number), line}

    arrivals =
      for target <- record["arrivals"],
          line = lines[target],
          Enum.any?(kept, &(&1.target == target)),
          suffix = mark(all, target),
          String.ends_with?(line, suffix) do
        %{target: target, line: String.replace_suffix(line, suffix, "")}
      end

    %{
      text: text(%{arrivals: arrivals, routes: kept, cuts: cuts}),
      cites: Enum.map(arrivals, &Graph.bookmark(record["slug"], &1.target))
    }
  end

  defp project(routes, visible) do
    Enum.filter(
      routes,
      &(MapSet.member?(visible, &1.source) and MapSet.member?(visible, &1.target))
    )
  end

  @doc "The saved one-hop paths in the existing traversal JSON shape."
  def view(run, visible, reader) do
    record = run.record
    slug = record["slug"]
    routes = routes(record, "routes")
    cuts = routes(record, "cuts")

    {routes, cuts} =
      if visible, do: {project(routes, visible), project(cuts, visible)}, else: {routes, cuts}

    items =
      routes
      |> Enum.uniq_by(& &1.target)
      |> Enum.map(fn %{target: target} ->
        paths = Enum.map(sources_for(routes, target), &path(slug, &1, target, record["score"]))
        [first | others] = paths

        %{
          citation: Graph.bookmark(slug, target),
          kind: "bookmark",
          rating: nil,
          route: first,
          route_count: length(paths),
          routes: others
        }
      end)

    notices =
      if(reader == :her, do: diagnostic_words(record["diagnostics"]), else: []) ++ cut_text(cuts)

    %{
      row: run,
      expression: run.expression,
      number: run.number,
      refused: nil,
      start: [],
      hops: [%{hop: 1, term: "Authored citations", items: items}],
      documents: [],
      cuts: [],
      revisits: 0,
      reached: length(items),
      filtered: 0,
      notices: notices
    }
  end

  defp diagnostic_words(diagnostics) do
    Enum.map(diagnostics, fn %{"source" => source, "citation" => citation, "why" => why} ->
      "##{source}: #{citation} (#{why})"
    end)
  end

  defp path(slug, source, target, score) do
    hop = Graph.authored_citation(slug, source, target, score)
    %{start: hop.from, steps: [hop]}
  end
end
