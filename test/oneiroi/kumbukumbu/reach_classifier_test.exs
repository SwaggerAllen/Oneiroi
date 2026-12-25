defmodule Oneiroi.Kumbukumbu.ReachClassifierTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Retrieval.ReachClassifier, as: Fold

  @a "bookmark/42"
  @b "bookmark/57"
  @c "bookmark/88"
  @d "design/x"
  @s "transcript/session"
  @t "transcript/session/turn"

  @inventory %{
    "bookmark_open" => {"open", ["bookmark"]},
    "bookmark_list" => {"list", ["bookmark"]},
    "transcript_search" => {"search", ["transcript"]},
    "transcript_read" => {"read", ["transcript"]},
    "library_search" => {"search", ["design", "scratch", "writing"]},
    "library_read" => {"read", ["design", "scratch", "writing"]},
    "writing_get" => {"read", ["writing"]},
    "library_cited_by" => {"cited-by", :any},
    "memory_traverse" => {"traverse", :any}
  }

  defp hit(target, opts \\ []) do
    %{
      target: target,
      kind: hd(String.split(target, "/", parts: 2)),
      version: Keyword.get(opts, :version, "current"),
      grain: Keyword.get(opts, :grain),
      resolves: Keyword.get(opts, :resolves, true)
    }
  end

  defp item(target) when is_binary(target), do: hit(target)
  defp item(map), do: map

  defp reach(tool, targets) do
    records = Enum.map(targets, &item/1)
    %{tool: tool, manifest: records, records: records}
  end

  defp incomplete(tool, targets), do: %{reach(tool, targets) | manifest: nil}

  defp partial(tool, records, targets),
    do: %{reach(tool, records) | manifest: Enum.map(targets, &item/1)}

  defp turn(reaches, facts \\ %{}) do
    Map.merge(
      %{
        reaches: reaches,
        complete: true,
        graph: [],
        considered: [],
        carried: [],
        doors: [],
        returned: [],
        served_kinds: ["bookmark"],
        used: [],
        reading: nil,
        slug: "lily"
      },
      facts
    )
  end

  defp open(target, facts), do: turn([reach("bookmark_open", [target])], facts)
  defp link(from, to), do: %{from: from, to: to, type: "citation", label: "cites"}

  defp connected(reading, used, tools \\ ["bookmark_open"]),
    do:
      turn(Enum.map(tools, &reach(&1, [@b])), %{
        returned: [@a],
        graph: [link(@a, @b)],
        reading: reading,
        used: used
      })

  defp cited_by do
    turn(
      [
        reach("bookmark_open", [@a]),
        reach("library_cited_by", [@a, @d, "bookmark/77"]),
        reach("library_read", [@d])
      ],
      %{returned: [@a], graph: [link("bookmark/77", @a)], reading: "list", used: [@d]}
    )
  end

  defp coverage do
    turn([
      reach("bookmark_open", [@a]),
      reach("bookmark_list", [@b, @c]),
      reach("transcript_search", [hit(@s, grain: "session"), @t]),
      reach("transcript_read", [@s, @t]),
      reach("library_search", [@d, "scratch/a"]),
      reach("library_read", [hit(@d, version: "pinned")]),
      reach("library_cited_by", [@a, @d, @t]),
      reach("writing_get", ["writing/w"]),
      reach("memory_traverse", [@b, @s, @d, "writing/w"])
    ])
  end

  defp repeated do
    turn(
      [
        partial("library_search", [], [@d]),
        reach("library_read", [@d]),
        incomplete("library_cited_by", [@d, "bookmark/77"])
      ],
      %{reading: "list", used: [@d]}
    )
  end

  defp fixtures do
    %{
      1 => open(@a, %{returned: [@a], used: [@a]}),
      2 => open(@a, %{considered: [@a], used: [@a]}),
      3 => connected("list", [@b], ["bookmark_list", "bookmark_open"]),
      4 =>
        turn([reach("bookmark_list", [@c]), reach("bookmark_open", [@c])], %{
          returned: [@a],
          used: [@c]
        }),
      5 => turn([reach("library_read", [@d])], %{used: [@d]}),
      6 => connected("list", []),
      7 => connected(nil, []),
      8 => connected(nil, [@b]),
      9 => connected("flag", [@b]),
      10 => turn([reach("transcript_search", [])]),
      11 =>
        connected("list", [@b], [
          "bookmark_list",
          "bookmark_open",
          "memory_traverse",
          "bookmark_open"
        ]),
      12 => open("bookmark/90", %{doors: ["bookmark/90"], used: ["bookmark/90"]}),
      13 => open(@c, %{returned: [@a], used: [@c]}),
      14 => open(@b, %{complete: false, used: [@b]}),
      15 => open("bookmark/12", %{carried: ["bookmark/12"], used: ["bookmark/12"]}),
      16 =>
        turn([reach("library_cited_by", [@a, @d]), incomplete("memory_traverse", [@b])], %{
          reading: "flag",
          considered: [@a],
          used: [@a, @d]
        }),
      17 =>
        turn([reach("transcript_read", [@t]), reach("bookmark_open", [@b])], %{used: [@t, @b]}),
      18 => connected("list", [@b]),
      19 => connected("list", [@b]),
      20 => open(@c, %{filing_numbers: [4], used: [@c]}),
      21 =>
        open("bookmark/91", %{
          doors: ["bookmark/91"],
          considered: ["bookmark/91"],
          used: ["bookmark/91"]
        }),
      22 =>
        turn([reach("bookmark_list", ["bookmark/91", "bookmark/92", "bookmark/93"])], %{
          doors: ["bookmark/91", "bookmark/92", "bookmark/93"],
          carried: ["bookmark/92"],
          considered: ["bookmark/91"]
        }),
      23 => cited_by(),
      24 => turn([reach("memory_traverse", [@b, @d])], %{used: [@d]}),
      25 => turn([reach("transcript_read", [@t])], %{used: [@t]}),
      26 => coverage(),
      27 => open(@b, %{complete: false, carried: [@b], used: [@b]}),
      28 =>
        turn([
          reach("memory_traverse", [@b, @s, "design/d", "writing/w"]),
          reach("library_cited_by", [@a, @d, "bookmark/77"]),
          reach("bookmark_list", [@b, "bookmark/4", "bookmark/5", "bookmark/6", "bookmark/7"])
        ]),
      29 =>
        turn([incomplete("library_cited_by", [@a, @d]), reach("library_read", [@d])], %{
          carried: [@a],
          used: [@d]
        }),
      30 =>
        turn([reach("bookmark_open", [@a]), reach("bookmark_open", [@b])], %{
          carried: [@a],
          used: [@b]
        }),
      31 =>
        turn(
          [
            reach("library_read", [hit("writing/w", version: "pinned")]),
            reach("writing_get", ["writing/w"]),
            reach("library_read", [hit("writing/v", version: "pinned")])
          ],
          %{carried: ["writing/w"]}
        ),
      32 => turn([incomplete("library_cited_by", [])]),
      33 => repeated()
    }
  end

  defp example(n), do: Fold.classify(Map.fetch!(fixtures(), n))
  defp row(result, target), do: Enum.find(result.rows, &(&1.target == target))

  test "1–9, 12–15 and 21–22 use first-match precedence and the used fact" do
    for {n, target, class, outcome, misses} <- [
          {1, @a, "deepened", "used", 0},
          {2, @a, "near-missed", "used", 1},
          {3, @b, "connected", "used", 1},
          {4, @c, "unconnected", "used", 1},
          {5, @d, "unserved", "used", 1},
          {6, @b, "connected", "unused", 0},
          {7, @b, "connected", "not given", 0},
          {8, @b, "connected", "used", 1},
          {9, @b, "connected", "used", 1},
          {12, "bookmark/90", "door", "used", 0},
          {13, @c, "unconnected", "used", 1},
          {14, @b, "unknown", "used", 0},
          {15, "bookmark/12", "deepened", "used", 0},
          {21, "bookmark/91", "door", "used", 0}
        ] do
      result = example(n)
      assert %{class: ^class, outcome: ^outcome} = row(result, target), "case #{n}"
      assert result.misses == misses, "case #{n}"
    end

    assert example(9).flag
    assert %{class: "deepened"} = row(example(22), "bookmark/92")
    assert %{class: "door"} = row(example(22), "bookmark/93")

    assert %{
             via: "bookmark_list",
             shape: ["list", "open"],
             connection: %{type: "citation", label: "cites", hops: 1}
           } = row(example(3), @b)
  end

  test "10, 11, 28, 29 and 32 distinguish entries, distinct records and markers" do
    assert %{rows: [], markers: [%{tool: "transcript_search", outcome: "empty"}]} = example(10)

    assert %{rows: [%{via: "bookmark_list", shape: ["list", "open", "traverse"]}], misses: 1} =
             example(11)

    assert %{rows: rows, markers: [], reach_entries: reaches} = example(28)
    assert length(rows) == 11
    assert Enum.map(reaches, &length(&1.entries)) == [4, 3, 5]
    assert row(example(28), @b).shape == ["traverse", "list"]

    assert %{misses: 1, markers: [%{tool: "library_cited_by", outcome: "incomplete"}]} =
             example(29)

    assert %{rows: [], markers: [%{tool: "library_cited_by", outcome: "incomplete"}]} =
             example(32)
  end

  test "16–20 keep counts closed, classification pure, and a filing separate" do
    keys =
      ~w(day conversation_kind class outcome target_kind via version unknown_reason connection_type hops flag count)a

    counts = Fold.counts(example(16), %{day: ~D[2026-12-16], conversation_kind: "main"})
    assert Enum.all?(counts, &(Map.keys(&1) |> Enum.sort() == Enum.sort(keys) and &1.flag))

    assert Enum.any?(
             counts,
             &match?(%{class: nil, outcome: "incomplete", via: "memory_traverse"}, &1)
           )

    refute inspect(counts) =~ @d

    private = Map.fetch!(fixtures(), 17)
    projected = %{private | reaches: tl(private.reaches), used: [@b]}
    assert %{misses: 2} = Fold.classify(private)
    assert %{rows: [%{target: @b}], misses: 1} = Fold.classify(projected)
    assert example(18) == example(18)
    assert %{connection: %{type: "citation", hops: 1}} = row(example(19), @b)
    assert %{filing_numbers: [4], misses: 1} = example(20)

    refute Map.has_key?(
             hd(Fold.counts(example(20), %{day: ~D[2026-12-16], conversation_kind: "main"})),
             :filing_numbers
           )
  end

  test "23–25 and 33 retain partial entries and classify a later resolving identity" do
    cited = example(23)
    assert Enum.map(cited.reach_entries, &length(&1.entries)) == [1, 3, 1]

    assert %{class: "unserved", via: "library_cited_by", shape: ["cited-by", "read"]} =
             row(cited, @d)

    assert %{class: "connected", outcome: "unused"} = row(cited, "bookmark/77")
    [first, _, last] = cited_by().reaches

    broken = %{
      cited_by()
      | reaches: [first, partial("library_cited_by", [@a], [@a, @d, "bookmark/77"]), last]
    }

    broken_result = Fold.classify(broken)
    assert %{class: "unserved", outcome: "used"} = row(broken_result, @d)
    assert %{class: "unknown", unknown_reason: "unextracted"} = row(broken_result, "bookmark/77")
    assert row(broken_result, @a) == row(cited, @a)

    for {item, reason} <- [{@d, "unextracted"}, {%{target: nil, kind: "design"}, "unproven-tool"}] do
      result =
        turn([partial("memory_traverse", [@b], [@b, item])], %{used: [@d]}) |> Fold.classify()

      assert %{rows: [_, %{class: "unknown", unknown_reason: ^reason}], misses: 0} = result
      assert row(result, @b) == row(example(24), @b)
    end

    assert %{rows: [%{class: "unknown", unknown_reason: "unextracted"}], markers: []} =
             turn([partial("transcript_read", [], [@t])]) |> Fold.classify()

    assert %{rows: [], markers: [%{outcome: "incomplete"}]} =
             turn([incomplete("transcript_read", [])]) |> Fold.classify()

    result = example(33)

    assert %{class: "unserved", via: "library_search", shape: ["search", "read", "cited-by"]} =
             row(result, @d)

    assert length(result.rows) == 2
    assert [%{tool: "library_cited_by", outcome: "incomplete"}] = result.markers
    [first, _, last] = repeated().reaches
    last = %{last | records: Enum.reject(last.records, &(&1.target == @d))}

    assert %{class: "unknown", unknown_reason: "unextracted"} =
             row(Fold.classify(%{repeated() | reaches: [first, last]}), @d)
  end

  test "26–27 and 30–31 preserve build evidence, record grain and version" do
    assert %{grain: "session"} = row(example(26), @s)
    assert %{class: "unknown", unknown_reason: "missing-build"} = row(example(27), @b)
    assert Enum.map(example(30).rows, & &1.target) == [@a, @b]
    assert %{class: "unconnected"} = row(example(30), @b)
    assert %{class: "deepened", version: "pinned"} = row(example(31), "writing/w")
    assert %{class: "unserved", version: "pinned"} = row(example(31), "writing/v")

    assert %{class: "unknown", unknown_reason: "unresolved"} =
             row(Fold.classify(open(hit(@a, resolves: false), %{})), @a)
  end

  test "34 checks the inventory, manifest cardinality, record identity and coverage invariance on the full case set" do
    proven = Map.new(@inventory, fn {tool, _} -> {tool, true} end)
    unproven = Map.new(proven, fn {tool, _} -> {tool, false} end)

    for {number, evidence} <- fixtures() do
      left = Fold.classify(Map.put(evidence, :coverage, proven))
      right = Fold.classify(Map.put(evidence, :coverage, unproven))
      assert left.unproven_tools == []
      assert right.unproven_tools == Enum.sort(Map.keys(@inventory))

      assert Map.delete(left, :unproven_tools) == Map.delete(right, :unproven_tools),
             "case #{number}, coverage cannot alter a row"

      for {reach, captured} <- Enum.zip(evidence.reaches, left.reach_entries) do
        expected = reach.manifest || reach.records
        assert length(captured.entries) == length(expected), "case #{number}"
        assert Enum.map(captured.entries, & &1.target) == Enum.map(expected, & &1.target)

        outcome =
          case reach.manifest do
            nil -> "incomplete"
            [] -> "empty"
            [_ | _] -> nil
          end

        assert (captured.marker && captured.marker.outcome) == outcome

        for entry <- captured.entries do
          assert allowed?(entry.tool, entry.kind),
                 "case #{number}, #{entry.tool} cannot bring #{entry.kind}"
        end
      end

      entries = Enum.flat_map(left.reach_entries, & &1.entries)
      {named, anonymous} = Enum.split_with(entries, & &1.target)
      targets = named |> Enum.map(& &1.target) |> Enum.uniq()
      assert length(left.rows) == length(targets) + length(anonymous)
      assert left.distinct_target_upper_bound == (anonymous != [])
      assert left.misses == Enum.count(left.rows, &Fold.miss?/1)

      for target <- targets do
        assert [row] = Enum.filter(left.rows, &(&1.target == target))
        reaches = Enum.filter(named, &(&1.target == target))
        assert row.via == hd(reaches).tool
        assert allowed?(row.via, row.target_kind)

        assert row.shape ==
                 reaches |> Enum.map(&elem(Map.fetch!(@inventory, &1.tool), 0)) |> Enum.uniq()
      end
    end
  end

  defp allowed?(tool, kind) do
    case elem(Map.fetch!(@inventory, tool), 1) do
      :any -> true
      kinds -> kind in kinds
    end
  end
end
