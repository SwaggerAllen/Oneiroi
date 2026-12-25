defmodule Oneiroi.Kumbukumbu.CitationArrivalsTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Kumbukumbu.Traversal.CitationArrivals

  @limits %{lines: 4, tokens: 200, per_source: 2}

  defp citation(target, ordinal, fields \\ %{}) do
    Map.merge(
      %{
        "target" => target,
        "kind" => "bookmark",
        "citation" => "lily:bookmark/#{target}",
        "pin" => nil,
        "ordinal" => ordinal,
        "bound" => true
      },
      fields
    )
  end

  defp source(number, targets) do
    %{number: number, authored_citations: Enum.with_index(targets, &citation/2)}
  end

  defp walk(sources, opts \\ []) do
    CitationArrivals.walk(
      sources,
      MapSet.new(Keyword.get(opts, :returned, Enum.map(sources, & &1.number))),
      MapSet.new(Keyword.get(opts, :carried, [])),
      Keyword.get(opts, :resolve, &{:ok, "##{&1} the bookmark"}),
      Keyword.get(opts, :limits, @limits)
    )
  end

  test "authored order gives the room once per target, with all qualifying sources and disclosed cuts" do
    first = source(212, [40, 41, 41, 42])
    changed_store_order = %{first | authored_citations: Enum.reverse(first.authored_citations)}
    sources = [first, source(300, [41, 50, 51]), source(301, [60])]
    result = walk(sources)

    assert result == walk([changed_store_order | tl(sources)])
    assert Enum.map(result.arrivals, & &1.target) == [40, 41, 50, 51]

    assert CitationArrivals.text(result) ==
             "# Cited memories\n#40 the bookmark (cited by #212)\n" <>
               "#41 the bookmark (cited by #212 and 1 other)\n" <>
               "#50 the bookmark (cited by #300)\n#51 the bookmark (cited by #300)\n" <>
               "Left out: 1 cited by #212, 1 cited by #301. Use memory with action traverse from those sources to reach them."
  end

  test "a later placement restores earlier cut routes in walk order" do
    result = walk([source(212, [40, 41, 42]), source(300, [42, 50]), source(301, [60])])
    assert Enum.map(result.arrivals, & &1.target) == [40, 41, 42, 50]

    assert result.routes == [
             %{source: 212, target: 40},
             %{source: 212, target: 41},
             %{source: 212, target: 42},
             %{source: 300, target: 42},
             %{source: 300, target: 50}
           ]

    assert result.cuts == [%{source: 301, target: 60}]

    assert CitationArrivals.text(result) =~ "#42 the bookmark (cited by #212 and 1 other)"
    assert CitationArrivals.text(result) =~ "Left out: 1 cited by #301"

    assert %{
             "bookmark/42" => [[%{from: "bookmark/212"}], [%{from: "bookmark/300"}]]
           } = CitationArrivals.return_paths(CitationArrivals.record(result, "lily").record)
  end

  test "carried, unbound, revoked, unreadable and unsupported targets do not spend room" do
    from = %{
      number: 212,
      authored_citations: [
        citation(14, 1),
        citation(9999, 2, %{"bound" => false}),
        citation(40, 3, %{"revoked" => true}),
        citation(8, 4),
        citation(9, 5, %{"kind" => "design", "target" => nil}),
        citation(41, 6),
        citation(42, 7, %{"pin" => "abcd"}),
        citation(43, 8)
      ]
    }

    result =
      walk([from],
        carried: [14],
        resolve: fn
          8 -> :skip
          41 -> {:diagnostic, "no such bookmark"}
          43 -> {:ok, "#43 arrived"}
        end
      )

    assert result.arrivals == [%{target: 43, line: "#43 arrived"}]
    assert result.cuts == []

    assert Enum.map(result.diagnostics, & &1.why) == [
             "unbound for following",
             "this kind is outside common retrieval",
             "no such bookmark",
             "the bookmark does not have a readable pinned revision"
           ]
  end

  test "the walk is one hop and the existing index or draw return carries its citation paths" do
    returned = [212, 77, 12]
    result = walk([source(212, [12, 40]), source(77, [40])], returned: returned)

    assert Enum.map(result.arrivals, & &1.target) == [40]
    assert Enum.map(result.routes, & &1.target) == [12, 40, 40]

    record = CitationArrivals.record(result, "lily")
    citation_paths = CitationArrivals.return_paths(record.record)

    uses =
      Uses.from_injections([
        %{label: "index", refs: [212, 12], citation_paths: citation_paths},
        %{label: "exploration", refs: [77]},
        %{label: "cited_memories", refs: [40]}
      ])

    assert [%{via: "index", citation_paths: [[%{from: "bookmark/212", label: "cites"}]]}] =
             Enum.filter(uses, &(&1.stage == "returned" and &1.target == "bookmark/12"))

    assert [%{via: "citation", citation_paths: [_, _]}] =
             Enum.filter(uses, &(&1.stage == "returned" and &1.target == "bookmark/40"))

    assert [%{via: "explored"} = drawn] =
             Enum.filter(uses, &(&1.stage == "returned" and &1.target == "bookmark/77"))

    refute Map.has_key?(drawn, :citation_paths)
    assert result.cuts == []
  end

  test "unused citation returns do not teach the graph" do
    result = walk([source(212, [40, 41])])
    record = CitationArrivals.record(result, "lily")

    turn = %{
      returned: %{"bookmark/40" => "citation", "bookmark/41" => "citation"},
      paths: CitationArrivals.return_paths(record.record),
      indexed: true,
      reading: "list",
      used: [],
      text: [],
      identity: nil
    }

    assert Learning.steps(turn) == %{}
    assert Learning.steps(%{turn | used: ["bookmark/40"]}) == %{}

    assert Learning.steps(%{turn | used: ["bookmark/40", "bookmark/41"]}) == %{
             "bookmark/40>bookmark/41" => ["co-use"],
             "bookmark/41>bookmark/40" => ["co-use"]
           }
  end

  test "the room has a token budget independent of the index" do
    limits = %{@limits | tokens: 56}

    result =
      walk([source(212, [40, 41])],
        limits: limits,
        resolve: &{:ok, "##{&1} #{String.duplicate("x", 90)}"}
      )

    assert [%{target: 40}] = result.arrivals
    assert [%{source: 212, target: 41}] = result.cuts
    assert Index.tokens(CitationArrivals.text(result)) <= 56
  end

  test "projection recomputes source marks and cuts, leaving no withheld residue" do
    result = walk([source(212, [40, 41, 42]), source(300, [40])])
    %{record: record, expression: expression} = CitationArrivals.record(result, "lily")
    args = %{record: record, expression: expression, number: 1}
    visible = MapSet.new([300, 40, 42])

    assert %{
             text: "# Cited memories\n#40 the bookmark (cited by #300)",
             cites: ["lily:bookmark/40"]
           } =
             CitationArrivals.project_text(record, CitationArrivals.text(result), visible)

    assert %{
             hops: [%{items: [%{citation: "lily:bookmark/40", route_count: 1, routes: []}]}],
             reached: 1,
             notices: []
           } = CitationArrivals.view(args, visible, :other)

    assert %{text: "", cites: []} =
             CitationArrivals.project_text(
               record,
               CitationArrivals.text(result),
               MapSet.new([212])
             )
  end
end
