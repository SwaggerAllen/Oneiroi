defmodule Oneiroi.Kumbukumbu.TraversalTest do
  @moduledoc """
  One traversal language (kumbukumbu#148 to #154), the engine and its
  one projection over a graph held in the test: the proposal's acceptance
  examples that need no store (task #1's memory-traversal-behavior.md
  §9), each named by its number. The store's own (1, 6, 13, 14, 16, 17,
  18, 21 and the run with no open turn) are in `TraversalStoreTest`.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Readback
  alias Oneiroi.Kumbukumbu.Retrieval.Ranking
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Kumbukumbu.Traversal.{Engine, Expression, View}

  # ---- a graph held in the test, with #149's table ----

  defp b(n), do: "lily:bookmark/#{n}"
  defp t(s, r), do: "lily:transcript/#{s}/#{r}"

  # Every record with its time: bookmarks in number order, turns after.
  defp graph(rows, opts) do
    nodes =
      Keyword.get_lazy(opts, :nodes, fn ->
        rows
        |> Enum.flat_map(&[&1.from, &1.to])
        |> Enum.concat(Keyword.get(opts, :extra, []))
        |> Enum.uniq()
        |> Map.new(fn c -> {c, record_node(c)} end)
      end)

    %{
      nodes: fn cits -> Map.take(nodes, cits) end,
      conns: fn sources, dir -> conns(rows, sources, dir) end,
      resolve: fn els, _limit ->
        nodes
        |> Enum.filter(fn {c, _} -> Expression.spells?(els, Expression.elements(c)) end)
        |> Enum.sort_by(fn {c, n} -> {n.time, c} end)
        |> Enum.map(&elem(&1, 0))
      end
    }
  end

  defp record_node("lily:bookmark/" <> n = _c),
    do: %{kind: "bookmark", time: [String.to_integer(n), 0]}

  defp record_node("lily:transcript/" <> rest) do
    [_s, r] = String.split(rest, "/")
    %{kind: "turn", time: [1000 + String.to_integer(r), 0]}
  end

  # A bookmark citing another: both ways, as the fold writes it.
  defp cite(a, x, w \\ 0.1),
    do: [row(a, x, "citation", "cites", w), row(x, a, "citation", "cited by", w)]

  defp cocite(a, x, doc, w),
    do: [
      row(a, x, "citation", "co-cited by", w, doc),
      row(x, a, "citation", "co-cited by", w, doc)
    ]

  defp span(a, turn), do: [row(a, turn, "citation", "spans", 0.0)]
  # A turn's use-citation (kumbukumbu#157, #158): stored from the turn.
  defp used(turn, x), do: [row(turn, x, "citation", "used", 0.0)]
  defp learned(a, x, w), do: [row(a, x, "memory", "learned", w)]

  defp row(from, to, type, label, w, via \\ nil),
    do: %{from: from, to: to, type: type, label: label, via: via, score: w * 1.0}

  defp back_label("cites"), do: "cited by"
  defp back_label("cited by"), do: "cites"
  defp back_label("learned"), do: "learned (in)"
  defp back_label("used"), do: "used in"
  defp back_label(other), do: other

  defp conns(rows, sources, dir) do
    out =
      for r <- rows, r.from in sources, dir in [:out, :both], do: Map.put(r, :dir, "out")

    back =
      for r <- rows,
          r.to in sources,
          dir == :in or (dir == :both and r.label in ["spans", "used", "learned"]) do
        %{r | from: r.to, to: r.from, label: back_label(r.label)} |> Map.put(:dir, "in")
      end

    out ++ back
  end

  defp run(expression, rows, opts \\ []) do
    {:ok, ast} = Expression.parse(expression)
    caps = Keyword.get(opts, :caps, %{fanout: nil, total: nil})

    %{record: record} = Engine.run(ast, graph(rows, opts), caps)
    record
  end

  defp view(rec, withheld \\ []), do: View.view(rec, MapSet.new(withheld), 10)
  defp last(v), do: List.last(v.hops).items
  defp cits(items), do: Enum.map(items, & &1.citation)

  # ---- the language ----

  describe "an expression is refused before it runs, by name (kumbukumbu#151)" do
    test "example 17: an unknown key" do
      assert {:refused, "an unknown key: memroy" <> _} =
               Expression.parse("lily:bookmark/42 | {memroy=0.2} lily:bookmark/*")
    end

    test "an unbalanced bracket, a bad value, six hops, and a kind not reached yet" do
      assert {:refused, "an unbalanced bracket" <> _} =
               Expression.parse("lily:bookmark/1 | [lily:bookmark/*")

      assert {:refused, "an unbalanced bracket" <> _} =
               Expression.parse("lily:bookmark/1 | lily:bookmark/*)")

      assert {:refused, "a value that is neither a number nor one of" <> _} =
               Expression.parse("lily:bookmark/1 | {memory=lots} lily:bookmark/*")

      assert {:refused, "a value dir does not take" <> _} =
               Expression.parse("lily:bookmark/1 | {dir=0.3} lily:bookmark/*")

      six = "lily:bookmark/1" <> String.duplicate(" | lily:bookmark/*", 6)
      assert {:refused, "more than 5 hops" <> _} = Expression.parse(six)

      assert {:ok, _} =
               Expression.parse("lily:bookmark/1" <> String.duplicate(" | lily:bookmark/*", 5))

      assert {:refused,
              "a selector naming a kind a traversal does not reach yet: lily:writing/*" <> _} =
               Expression.parse("lily:bookmark/42 | lily:writing/*")

      assert {:refused, "a hop with no term" <> _} = Expression.parse("lily:bookmark/42 |")
    end

    test "a selector spells a whole citation: * one element, ** zero or more" do
      els = Expression.elements("lily:transcript/S/T")
      assert Expression.spells?(Expression.elements("lily:transcript/**"), els)
      assert Expression.spells?(Expression.elements("lily:transcript/*/*"), els)
      refute Expression.spells?(Expression.elements("lily:transcript/*"), els)
      assert Expression.spells?(Expression.elements("lily:**"), els)
      assert Expression.spells?(Expression.elements("*:transcript/S/*"), els)
    end
  end

  describe "the acceptance examples" do
    test "example 2: citations only returns cites, cited by and co-cited, each labelled, and no learned-only neighbour" do
      rows =
        cite(b(42), b(1)) ++
          cite(b(2), b(42)) ++
          cocite(b(42), b(3), "writing/essay.md", 0.05) ++ learned(b(42), b(4), 0.5)

      v = view(run("lily:bookmark/42 | {memory=off} lily:bookmark/*", rows))
      items = last(v)
      assert Enum.sort(cits(items)) == [b(1), b(2), b(3)]
      labels = Map.new(items, &{&1.citation, hd(&1.route.steps).label})
      assert labels == %{b(1) => "cites", b(2) => "cited by", b(3) => "co-cited by"}
      assert hd(Enum.find(items, &(&1.citation == b(3))).route.steps).via == "writing/essay.md"
    end

    test "example 3: learned only, under the default written out" do
      rows =
        learned(b(42), b(1), 0.4) ++
          learned(b(42), b(2), 0.02) ++ learned(b(42), b(3), 0.0) ++ learned(b(42), b(4), -0.3)

      default = run("lily:bookmark/42 | {citation=off} lily:bookmark/*", rows)
      assert cits(last(view(default))) == [b(1), b(2)]

      written =
        run("lily:bookmark/42 | {citation=off, memory=positive, dir=out} lily:bookmark/*", rows)

      assert view(written).hops == view(default).hops

      assert cits(
               last(
                 view(run("lily:bookmark/42 | {citation=off, memory=0} lily:bookmark/*", rows))
               )
             ) ==
               [b(1), b(2), b(3)]

      all = last(view(run("lily:bookmark/42 | {citation=off, memory=all} lily:bookmark/*", rows)))
      assert cits(all) == [b(1), b(2), b(3), b(4)]
      assert Enum.map(all, & &1.rating) == [0.4, 0.02, 0.0, -0.3]
    end

    test "example 4: both together, rated by the unclamped sum, and the results= cut named" do
      rows =
        learned(b(42), b(9), 0.8) ++
          cite(b(42), b(9), 0.5) ++ learned(b(42), b(1), 0.6) ++ learned(b(42), b(2), 0.3)

      v = view(run("lily:bookmark/42 | {results=2} lily:bookmark/*", rows))
      [x, second] = last(v)
      assert x.citation == b(9) and x.rating == 1.3 and x.route_count == 2
      assert second.citation == b(1)
      assert v.cuts == [%{kind: "results", hop: 1, held_back: 1, source: nil}]
    end

    test "example 5: default context's clamp per seed, then the sum, never the unclamped rating" do
      gathered =
        Enum.map(
          learned(b(1), b(9), 0.8) ++ cite(b(1), b(9), 0.5) ++ learned(b(2), b(9), 0.3),
          &Map.put(&1, :dir, "out")
        )

      assert_in_delta Ranking.pull(gathered, [1, 2], "lily")[9], 1.3, 1.0e-12

      rec =
        run(
          "[lily:bookmark/1, lily:bookmark/2] | {citation=all, memory=all} [lily:bookmark/9]",
          gathered
        )

      assert_in_delta hd(last(view(rec))).rating, 1.6, 1.0e-12
    end

    test "default context's record grows with the connections, never with connections × candidates" do
      # Two seeds, each learned toward 60 bookmarks and citing 20, over
      # an array of 40 candidates: 160 connections, and a member each.
      rows =
        for s <- [1, 2], x <- 101..160 do
          learned(b(s), b(x), 0.1)
        end ++ for(s <- [1, 2], x <- 201..220, do: cite(b(s), b(x)))

      rows = List.flatten(rows)
      candidates = Enum.map_join(131..170, ", ", &b/1)

      rec =
        run(
          "[lily:bookmark/1, lily:bookmark/2] | {citation=all, memory=all} [#{candidates}]",
          rows
        )

      out = Enum.count(rows, &(&1.from in [b(1), b(2)]))
      assert out == 160
      # Each connection once in what it reached, and once per reason it
      # was filtered; 40 members would have made it 40 times.
      assert length(rec.reached) == out
      assert length(rec.filtered) == out

      # The 30 candidates reached are kept. Every connection fails some
      # member's term, so each is tallied once as filtered by term.
      v = view(rec)
      assert length(last(v)) == 30
      assert v.reached == 80
      assert v.filtered == out
    end

    # Example 7, as citation identity now covers turns (kumbukumbu#157,
    # #158): the hop out of a turn by what it cites follows its
    # use-citations, which a span never is.
    test "example 7: a reverse lookup, span stored one way, a turn's citations followed out" do
      rows =
        span(b(1), t("S", 1)) ++
          span(b(2), t("S", 1)) ++ span(b(2), t("S", 2)) ++ used(t("S", 1), b(3))

      assert cits(last(view(run("lily:transcript/S/1 | {dir=in} lily:bookmark/*", rows)))) == [
               b(1),
               b(2)
             ]

      # Out of the turn: what it used, never what spans it.
      assert cits(last(view(run("lily:transcript/S/1 | lily:bookmark/*", rows)))) == [b(3)]

      assert cits(last(view(run("lily:transcript/S/1 | {dir=both} lily:bookmark/*", rows)))) ==
               [b(1), b(2), b(3)]

      assert last(view(run("lily:transcript/S/1 | {citation=off} lily:bookmark/*", rows))) == []

      # A turn reached mid-expression by *used in*: out of it, the record
      # it came from is a revisit and is stopped, and nothing else was used.
      v = view(run("lily:bookmark/3 | {dir=in} lily:transcript/** | lily:bookmark/*", rows))
      assert cits(hd(v.hops).items) == [t("S", 1)]
      assert last(v) == []
    end

    test "example 8: a fork with per-member blocks and results=, one record once, then a merge" do
      rows =
        cite(b(42), b(1), 0.3) ++
          cite(b(42), b(2), 0.2) ++
          cite(b(42), b(3), 0.1) ++
          cite(b(42), b(5), 0.05) ++
          learned(b(42), b(1), 0.9) ++
          learned(b(42), b(4), 0.5) ++
          learned(b(42), b(6), 0.1) ++ cite(b(1), b(7)) ++ cite(b(4), b(8))

      v =
        view(
          run(
            "lily:bookmark/42 | {results=2} [{memory=off} lily:bookmark/*, {citation=off} lily:bookmark/*] | lily:bookmark/*",
            rows
          )
        )

      [hop1, hop2] = v.hops
      # Citation member: 1 (0.3), 2 (0.2); learned member: 1 (0.9), 4 (0.5).
      # 1 is in both: once, at its higher member rating.
      assert cits(hop1.items) == [b(1), b(4), b(2)]
      one = hd(hop1.items)
      assert one.rating == 0.9 and one.route_count == 2
      assert hd(one.route.steps).label == "learned"
      # Hop 2 merges from those three; a return to 42, the start, is a revisit.
      assert Enum.sort(cits(hop2.items)) == [b(7), b(8)]
      assert v.revisits == 2
      cut_kinds = Enum.map(v.cuts, &{&1.kind, &1.hop})
      assert {"results", 1} in cut_kinds
    end

    test "example 9: an intermediate ( ) term's documents, each once" do
      rows = cite(b(42), b(1)) ++ cite(b(1), b(2)) ++ cite(b(42), b(2))
      v = view(run("lily:bookmark/42 | (lily:bookmark/*) | lily:bookmark/*", rows))
      [hop1, hop2] = v.hops
      assert Enum.sort(cits(hop1.items)) == [b(1), b(2)]
      assert Enum.sort(cits(hop2.items)) == [b(1), b(2)]
      assert Enum.sort(v.documents) == [b(1), b(2)]
    end

    test "example 10: a cycle back to the start is a revisit, and the final set is empty" do
      rows = cite(b(1), b(2))

      v =
        view(
          run(
            "lily:bookmark/1 | {memory=off} lily:bookmark/* | {memory=off} lily:bookmark/*",
            rows
          )
        )

      [hop1, hop2] = v.hops
      assert cits(hop1.items) == [b(2)]
      assert hop2.items == []
      assert v.revisits == 1
    end

    test "example 11: equal ratings and equal times fall to the citation string, the same twice" do
      nodes = %{
        b(42) => %{kind: "bookmark", time: [0, 0]},
        b(11) => %{kind: "bookmark", time: [5, 0]},
        b(10) => %{kind: "bookmark", time: [5, 0]}
      }

      rows = learned(b(42), b(11), 0.5) ++ learned(b(42), b(10), 0.5)
      first = run("lily:bookmark/42 | lily:bookmark/*", rows, nodes: nodes)
      assert cits(last(view(first))) == [b(10), b(11)]
      assert view(first) == view(run("lily:bookmark/42 | lily:bookmark/*", rows, nodes: nodes))
    end

    test "example 12: the fan-out bites per source, by its own pair score, and is named" do
      rows = for n <- 1..5, r <- learned(b(42), b(n), n / 10), do: r
      rec = run("lily:bookmark/42 | lily:bookmark/*", rows, caps: %{fanout: 2, total: 100})
      v = view(rec)
      assert cits(last(v)) == [b(5), b(4)]
      assert v.cuts == [%{kind: "fanout", hop: 1, held_back: 3, source: b(42)}]
      assert Enum.map(hd(rec.hops).held, & &1.target) == [b(3), b(2), b(1)]
    end

    test "the total cap holds the run to T records, start included, and is named" do
      rows = for n <- 1..5, r <- learned(b(42), b(n), n / 10), do: r
      v = view(run("lily:bookmark/42 | lily:bookmark/*", rows, caps: %{fanout: nil, total: 3}))
      assert cits(last(v)) == [b(5), b(4)]
      assert v.cuts == [%{kind: "total", hop: 1, held_back: 3, source: nil}]
    end

    test "example 19: reciprocal learned connections each by their own score" do
      rows = learned(b(1), b(2), 0.6) ++ learned(b(2), b(1), -0.2)

      [only] = last(view(run("lily:bookmark/1 | {citation=off, dir=both} lily:bookmark/*", rows)))
      assert only.citation == b(2) and only.rating == 0.6 and only.route_count == 1
      assert hd(only.route.steps).label == "learned"

      [both] =
        last(
          view(
            run("lily:bookmark/1 | {citation=off, memory=all, dir=both} lily:bookmark/*", rows)
          )
        )

      assert_in_delta both.rating, 0.4, 1.0e-12
      assert both.route_count == 2
      assert [%{steps: [%{label: "learned (in)", score: -0.2}]}] = both.routes

      [out] =
        last(view(run("lily:bookmark/1 | {citation=off, memory=all} lily:bookmark/*", rows)))

      assert out.rating == 0.6

      # A citation stored both ways is followed once under both.
      cited = cite(b(1), b(2), 0.1)
      [c] = last(view(run("lily:bookmark/1 | {memory=off, dir=both} lily:bookmark/*", cited)))
      assert c.route_count == 1
    end

    test "example 20: a leading block sets every hop's defaults, a hop's own overrides it" do
      rows = learned(b(1), b(2), -0.4) ++ cite(b(2), b(3)) ++ learned(b(2), b(4), 0.5)

      v =
        view(
          run(
            "{memory=all} lily:bookmark/1 | lily:bookmark/* | {memory=off} lily:bookmark/*",
            rows
          )
        )

      [hop1, hop2] = v.hops
      assert cits(hop1.items) == [b(2)]
      assert cits(hop2.items) == [b(3)]
    end

    test "example 22: a withheld waypoint drops every route through it, and what depends on it is recomputed" do
      rows =
        cite(b(1), b(10), 0.2) ++
          cite(b(1), b(11), 0.1) ++
          cite(b(10), b(20), 0.3) ++ cite(b(10), b(21), 0.4) ++ cite(b(11), b(21), 0.1)

      rec = run("lily:bookmark/1 | lily:bookmark/* | lily:bookmark/*", rows)
      whole = view(rec)
      assert cits(hd(whole.hops).items) == [b(10), b(11)]
      d = Enum.find(last(whole), &(&1.citation == b(21)))
      assert d.route_count == 2 and and_in_delta(d.rating, 0.5)

      v = view(rec, [b(10)])
      assert cits(hd(v.hops).items) == [b(11)]
      [d] = last(v)
      assert d.citation == b(21) and d.route_count == 1
      assert_in_delta d.rating, 0.1, 1.0e-12
      assert Enum.map(d.route.steps, & &1.to) == [b(11), b(21)]
      refute Enum.any?(last(v), &(&1.citation == b(20)))
      # Nothing of W's survives as a number: B1's revisit back from W, and
      # what W reached, are gone with it.
      assert v.revisits < whole.revisits
      assert v.reached < whole.reached
    end
  end

  describe "the projection past the dyad (kumbukumbu#152)" do
    test "example 15: the audience decision in the hard mode withholds the duet record and is told once" do
      rows = cite(b(1), b(2), 0.2) ++ cite(b(2), b(3), 0.2)
      rec = run("lily:bookmark/1 | lily:bookmark/* | lily:bookmark/*", rows)

      inputs = [
        %{id: b(1), ref: b(1), labels: :common_room},
        %{id: b(2), ref: b(2), labels: [%{person: "resident:x", domain: "duet"}]},
        %{id: b(3), ref: b(3), labels: :common_room}
      ]

      audience = Audience.audience("household", "h1", participants: ["resident:y"])

      decision =
        Audience.decide(inputs, audience, %{version: 1, policies: [], researcher: "allow"}, :hard)

      assert Enum.map(decision.withheld, & &1.id) == [b(2)]

      v = Readback.project(rec, decision, 10)
      assert Enum.map(v.hops, &cits(&1.items)) == [[], []]
      assert v.notices == ["withheld_by_policy (decision #{decision.id})"]
      refute inspect(v) =~ "bookmark/2"
    end

    test "a notice is projected before its words: a gone record withheld is not counted, and a record stored with words reads whole to her alone" do
      rec = run("lily:bookmark/1 | lily:bookmark/*", cite(b(1), b(2), 0.2))
      gone = %{rec | notices: [%{kind: "gone", run: 3, records: [b(8), b(9)]}]}

      assert view(gone).notices == [
               "2 held back by run 3 can no longer be opened, and are left out."
             ]

      assert view(gone, [b(9)]).notices == [
               "1 held back by run 3 can no longer be opened, and are left out."
             ]

      assert view(gone, [b(8), b(9)]).notices == []
      assert b(9) in Traversal.citations(gone)

      # Stored as JSON, read back.
      stored = gone |> Jason.encode!() |> Jason.decode!() |> Traversal.load()
      assert view(stored, [b(9)]).notices == view(gone, [b(9)]).notices

      old = %{rec | notices: ["Some words from before."]}
      assert view(old).notices == ["Some words from before."]
      assert View.view(old, MapSet.new(), 10, :other).notices == []
    end
  end

  defp and_in_delta(a, b), do: abs(a - b) < 1.0e-12
end
