defmodule Oneiroi.Kumbukumbu.SplatTest do
  @moduledoc """
  The splat's spread and reached room (kumbukumbu/retrieval#11,
  kumbukumbu/edges#2) over a graph handed in: the acceptance examples of
  kumbukumbu/retrieval#16 that need no store (1, 2, 3, 5, 6, 7, 10, 11,
  14, 26, 38, 48, 53, 54). The store's own are in
  `splat_store_test.exs`.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Traversal.Splat

  @slug "s"

  defp b(n), do: "#{@slug}:bookmark/#{n}"

  defp cites(from, to, w \\ 0.3),
    do: [
      %{
        from: b(from),
        to: b(to),
        type: "citation",
        label: "cites",
        via: nil,
        score: w,
        dir: "out"
      },
      %{
        from: b(to),
        to: b(from),
        type: "citation",
        label: "cited by",
        via: nil,
        score: w,
        dir: "out"
      }
    ]

  defp learned(from, to, w),
    do: [
      %{
        from: b(from),
        to: b(to),
        type: "memory",
        label: "learned",
        via: nil,
        score: w,
        dir: "out"
      }
    ]

  defp graph(conns, opts) do
    conns = List.flatten(conns)
    hidden = MapSet.new(Keyword.get(opts, :hidden, []), &b/1)
    delay = Keyword.get(opts, :delay, 0)

    %{
      nodes: fn cs ->
        for c <- cs, not MapSet.member?(hidden, c), into: %{} do
          "s:bookmark/" <> n = c
          {c, %{kind: "bookmark", time: [String.to_integer(n), 0]}}
        end
      end,
      conns: fn sources, _dir ->
        if delay > 0, do: Process.sleep(delay)
        Enum.filter(conns, &(&1.from in sources))
      end,
      resolve: fn _els, _limit -> [] end
    }
  end

  defp anchor(n, s \\ 0.5), do: %{citation: b(n), why: "similar", similarity: s, paragraph: 1}

  defp spread(anchors, conns, opts \\ []) do
    {graph_opts, opts} = Keyword.split(opts, [:hidden, :delay])

    Splat.spread(
      anchors,
      [
        slug: @slug,
        graph: graph(conns, graph_opts),
        lines: fn cs -> Map.new(cs, &{&1, "bookmark #{&1}"}) end,
        limits: Map.merge(limits(), Keyword.get(opts, :limits, %{}))
      ] ++ Keyword.drop(opts, [:limits])
    )
  end

  defp limits,
    do: %{
      lines: 8,
      tokens: 600,
      per_anchor: 3,
      share_lines: 4,
      share_tokens: 200,
      per_source: 2,
      ms: 2_000
    }

  defp placed(result), do: Enum.map(result.placed, & &1.citation)

  test "example 1: anchors and a hop: #150 is reached from #300 by cites" do
    r = spread([anchor(300, 0.74), anchor(212, 0.61)], [cites(300, 150)])
    assert [%{citation: c, why: "from #300 by cites", anchor: a}] = r.placed
    assert {c, a} == {b(150), b(300)}
    assert r.text == "bookmark #{b(150)} — from #300 by cites"
  end

  test "example 2: a negative learned weight does not stop the citation" do
    r = spread([anchor(300), anchor(212)], [cites(300, 150), learned(300, 150, -0.8)])
    assert [%{citation: c, why: "from #300 by cites"}] = r.placed
    assert c == b(150)
  end

  test "example 3: a positive learned connection brings #98 with its weight" do
    r = spread([anchor(300), anchor(212)], [learned(212, 98, 0.6)])
    assert [%{why: "from #212 by learned 0.60"}] = r.placed
  end

  test "example 5: no third hop, and no second for the first branch" do
    r = spread([anchor(300)], [cites(300, 150), cites(150, 40)])
    assert placed(r) == [b(150)]
  end

  test "example 6: an anchor also reached shows once, as an anchor, its route recorded on it" do
    r = spread([anchor(300), anchor(150)], [cites(300, 150)])
    refute b(150) in placed(r)
    assert [%{start: s, steps: [%{label: "cites"}]} | _] = r.routes[b(150)]
    assert s == b(300)
  end

  test "example 7: a carried record is not shown again and nothing is recorded for it" do
    r = spread([anchor(300)], [cites(300, 1)], carried: [b(1)])
    assert r.placed == []
    refute Map.has_key?(r.routes, b(1))
    assert r.text == Splat.nothing_line()
  end

  test "example 10: the cut disclosed, with the call that continues it" do
    conns = for n <- 1..11, do: learned(300, n, 1 - n / 100)
    r = spread([anchor(300)], conns, limits: %{per_anchor: 20})
    assert length(r.placed) == 8
    assert length(r.cuts) == 3
    assert r.text =~ "Left out: 3 reached (3 from #300)."
    # The splat's own continuation (kumbukumbu/edges#3, 60.8/q3).
    assert r.text =~ "memory (action: splat, continue: 0) continues them."
  end

  defp cites_at(from, to, ordinal),
    do: Enum.map(cites(from, to), &Map.put(&1, :ordinal, if(&1.label == "cites", do: ordinal)))

  test "the share's word order is the graph's ordinal, for any kind of source (kumbukumbu/edges#2)" do
    conns = [cites_at(1, 103, 1), cites_at(1, 101, 2), cites_at(1, 102, 3)]
    r = spread([anchor(1)], conns)
    assert [b(103), b(101)] == for(%{by: "share", citation: c} <- r.placed, do: c)
  end

  test "each cut keeps its branch, and the written traversals that reach them are named a branch at a time, from their own anchors" do
    branches = ["{citation=off, memory=positive} **", "{citation=positive, memory=off} **"]

    conns =
      for(n <- 1..9, do: learned(300, n, 1 - n / 100)) ++ for(n <- 11..19, do: cites(300, n))

    r = spread([anchor(300)], conns, branches: branches, limits: %{per_anchor: 20})
    assert length(r.placed) == 8
    assert Enum.map(r.cuts, & &1.branch) |> Enum.uniq() |> Enum.sort() == Enum.sort(branches)

    calls = Splat.continuations(r.record["splat"]["cuts"], "unused")
    assert Enum.sort(calls) == Enum.sort(for branch <- branches, do: "#{b(300)} | #{branch}")
    assert r.text =~ "memory (action: splat, continue: 0) continues them."
    assert Enum.all?(r.record["splat"]["cuts"], &(&1["branch"] in branches))
  end

  test "a record reached on a later branch, and past the display's limit, keeps every route in her view (kumbukumbu/edges#3)" do
    branches = ["{citation=off, memory=positive} **", "{citation=positive, memory=off} **"]
    r = spread([anchor(300)], [learned(300, 7, 0.5), cites(300, 7)], branches: branches)
    assert [%{citation: c}] = r.placed
    assert c == b(7)

    her = Splat.view(r.record, MapSet.new(), 1, :her)
    assert [%{items: [item]}] = her.hops
    assert length(item.all_routes) == 2
    assert Enum.sort(Enum.map(item.all_routes, &hd(&1.steps).label)) == ["cites", "learned"]
    assert item.why =~ "from #300 by"
  end

  test "a graph whose read raises fails the spread, never the turn: the anchors stand and the room says so" do
    graph = %{
      nodes: fn _cs -> raise "connection lost" end,
      conns: fn _sources, _dir -> raise DBConnection.ConnectionError, "connection lost" end,
      resolve: fn _els, _limit -> [] end
    }

    r =
      Splat.spread([anchor(300)],
        slug: @slug,
        graph: graph,
        lines: fn cs -> Map.new(cs, &{&1, "bookmark #{&1}"}) end,
        limits: limits()
      )

    assert r.failed
    assert r.placed == [] and r.cuts == []
    assert r.text == Splat.failed_line()
    assert r.record["splat"]["failed"]
    assert [%{"citation" => a}] = r.record["splat"]["anchors"]
    assert a == b(300)
    assert Splat.view(r.record, MapSet.new(), 3, :her).failed
  end

  test "a line read that raises fails the spread, never the turn" do
    r =
      Splat.spread([anchor(300)],
        slug: @slug,
        graph: graph([cites(300, 150)], []),
        lines: fn _cs -> raise "connection lost" end,
        limits: limits()
      )

    assert r.failed and r.text == Splat.failed_line()
  end

  test "lines are read as the room needs them, never for every record reached (kumbukumbu/retrieval#7)" do
    test = self()
    conns = for n <- 1..40, do: learned(300, n, 1 - n / 100)

    lines = fn cs ->
      send(test, {:lines, length(cs)})
      Map.new(cs, &{&1, "bookmark #{&1}"})
    end

    r =
      Splat.spread([anchor(300)],
        slug: @slug,
        graph: graph(conns, []),
        lines: lines,
        limits: Map.put(limits(), :per_anchor, 20)
      )

    assert length(r.placed) == 8
    assert_received {:lines, n}
    assert n <= 8
    refute_received {:lines, _more}
  end

  test "example 11: nothing past the anchors is one line" do
    r = spread([anchor(300)], [])
    assert r.text == "Nothing was reached past the anchors."
  end

  test "example 14: the why-line is the recorded route; one that cannot be produced is not placed" do
    r = spread([anchor(212)], [learned(212, 98, 0.5)])
    [%{why: why, routes: [route]}] = r.placed
    assert [%{from: f, to: t, label: "learned", score: 0.5}] = route.steps
    assert {f, t} == {b(212), b(98)}
    assert why == "from #212 by learned 0.50"

    unnamed =
      spread([anchor(212)], [learned(212, 98, 0.5)],
        name: fn c -> if c == b(212), do: nil, else: Splat.short(@slug, c) end
      )

    assert unnamed.placed == []
  end

  test "example 26: a drawn record's citations arrive, and it is no anchor" do
    r = spread([anchor(300)], [cites(500, 501), learned(500, 9, 0.9)], draws: [b(500)])
    assert [%{citation: c, why: "from #500 by cites"}] = r.placed
    assert c == b(501)
    refute b(9) in placed(r)
  end

  test "example 38: citations keep their share" do
    conns = [
      cites(1, 101),
      cites(1, 102),
      cites(2, 103),
      for(n <- 201..203, do: learned(3, n, 0.9)),
      for(n <- 204..206, do: learned(4, n, 0.9)),
      for(n <- 207..209, do: learned(5, n, 0.9))
    ]

    r = spread(Enum.map(1..6, &anchor/1), conns, word_order: &word_order/1)
    assert length(r.placed) == 8
    assert Enum.all?([101, 102, 103], &(b(&1) in placed(r)))
    assert r.placed |> Enum.filter(&(&1.by == "rating")) |> length() == 5
  end

  test "example 53: a busy source and the share" do
    conns = [
      for(n <- 101..104, do: cites(1, n)),
      for(n <- 201..203, do: learned(2, n, 0.9)),
      for(n <- 204..206, do: learned(3, n, 0.9)),
      for(n <- 207..209, do: learned(4, n, 0.9))
    ]

    r = spread(Enum.map(1..4, &anchor/1), conns, word_order: &word_order/1)
    assert [b(101), b(102)] == for(%{by: "share", citation: c} <- r.placed, do: c)
    cut = Enum.map(r.cuts, & &1.citation)
    assert b(103) in cut and b(104) in cut
    assert length(r.placed) == 8
    assert r.text =~ "Left out: 5 reached"
  end

  test "example 54: a busy source alone: 2 by the share, 1 by rating, the fourth by the per-anchor limit" do
    r = spread([anchor(1)], for(n <- 101..104, do: cites(1, n)), word_order: &word_order/1)
    assert [{"share", _}, {"share", _}, {"rating", _}] = Enum.map(r.placed, &{&1.by, &1.citation})
    assert [%{citation: c, limit: "per_anchor"}] = r.cuts
    assert c == b(104)
  end

  test "example 48: past its time bound the anchors stand and the room says so" do
    r = spread([anchor(300)], [cites(300, 150)], delay: 300, limits: %{ms: 20})
    assert r.time_cut
    assert r.placed == []
    assert r.text == Splat.time_line()
    assert r.record["splat"]["time_cut"]
  end

  test "a record the graph does not admit is never reached, routed through or counted" do
    r = spread([anchor(300)], [cites(300, 212), learned(300, 7, 0.5)], hidden: [212])
    assert placed(r) == [b(7)]
    refute inspect(r.record) =~ b(212)
  end

  defp word_order("s:bookmark/" <> n) do
    case String.to_integer(n) do
      1 -> Enum.map(101..104, &b/1)
      2 -> [b(103)]
      _ -> []
    end
  end

  test "examples 25 and 30: projected for a reader who cannot open a waypoint: its anchor, its routes and its counts are gone" do
    r =
      spread([anchor(212), anchor(300)], [cites(212, 77), cites(300, 77), learned(212, 98, 0.5)],
        word_order: fn _ -> [] end
      )

    record = r.record
    her = Splat.view(record, MapSet.new(), 3, :her)
    assert length(her.start) == 2
    assert [%{items: items}] = her.hops
    assert Enum.sort(Enum.map(items, & &1.citation)) == [b(77), b(98)]

    his = Splat.view(record, MapSet.new([b(212)]), 3, :other)
    assert [%{citation: a}] = his.start
    assert a == b(300)
    assert [%{items: [%{citation: c, route_count: 1, route: %{start: s}}]}] = his.hops
    assert {c, s} == {b(77), b(300)}
    assert his.reached == 1
    refute inspect(his) =~ b(212)
    refute inspect(his) =~ b(98)
  end

  test "the withheld line is hers whole; another reader sees it but for entries sealed from him (60.8/q1)" do
    record =
      put_in(spread([anchor(300)], []).record, ["splat", "withheld"], [
        %{"citation" => b(212), "domains" => ["duet"], "decision" => "kumbukumbu/domains#13"},
        %{"citation" => b(213), "domains" => ["duet"], "decision" => "kumbukumbu/domains#13"}
      ])

    assert length(Splat.view(record, MapSet.new(), 3, :her).withheld) == 2
    assert [%{"citation" => c}] = Splat.view(record, MapSet.new([b(213)]), 3, :other).withheld
    assert c == b(212)
  end
end
