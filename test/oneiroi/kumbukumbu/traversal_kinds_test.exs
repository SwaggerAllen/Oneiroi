defmodule Oneiroi.Kumbukumbu.TraversalKindsTest do
  @moduledoc """
  The traversal language over every kind common recall admits
  (kumbukumbu/traversal#4) and the fixed table's connections between
  them (kumbukumbu/traversal#5), on her real records: the graph and the
  language's parts of the splat's acceptance examples 2, 4, 9, 21, 33,
  39 and 41 (kumbukumbu/retrieval#16), each with the caller's admit
  function where it has one. The splat's own parts of them are the
  splat's tests.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Kumbukumbu.Traversal.{Engine, Expression, Graph}
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Store.{JournalEntry, RecordReference, Scene}
  alias Oneiroi.SimaQian

  @uncapped %{fanout: nil, total: nil}

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, actor)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)

    for ref <- ~w(t1 t2 t3 t4) do
      at = Clock.now()
      Clock.Fake.advance(1)

      :ok =
        Kumbukumbu.capture(
          id,
          key,
          ref,
          at,
          [%{role: :assistant, content: "the words of #{ref}", sent_at: at, actor: brain}],
          brain
        )
    end

    {:ok, id: id, key: key, brain: brain, witness: actor, slug: Traversal.slug(id)}
  end

  defp bookmark(ctx, line, ref \\ "t1") do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: ref, line: line, summary: line, turns_back: 1},
        ctx.brain
      )

    n
  end

  defp b(ctx, n), do: "#{ctx.slug}:bookmark/#{n}"

  defp insert!(ctx, row), do: Scope.resident(ctx.id, fn -> Repo.insert!(row) end)

  defp journal(ctx, day, n, text, labels \\ []) do
    insert!(ctx, %JournalEntry{
      resident_id: ctx.id,
      day: day,
      number: n,
      kind: "note",
      text: text,
      at: Clock.now(),
      labels: labels
    })

    "#{ctx.slug}:journal/#{day}/#{n}"
  end

  defp scene(ctx, day, n) do
    insert!(ctx, %Scene{
      resident_id: ctx.id,
      day: day,
      number: n,
      kind: "scene",
      title: "the orchard",
      summary: "a walk",
      from_turn: "t1",
      to_turn: "t2",
      at: Clock.now()
    })

    "#{ctx.slug}:scenes/#{day}/#{n}"
  end

  # One occurrence in a record's own words (seshat#145), bound for
  # following (seshat#173) unless said otherwise.
  defp occurrence(ctx, {record_kind, record_id}, ordinal, kind, identity, opts \\ []) do
    insert!(ctx, %RecordReference{
      resident_id: ctx.id,
      record_kind: record_kind,
      record_id: record_id,
      ordinal: ordinal,
      target: "#{ctx.slug}:#{kind}/#{identity}",
      slug: ctx.slug,
      kind: kind,
      ref: identity,
      identity: identity,
      binding: Keyword.get(opts, :binding, "bound"),
      at: Clock.now(),
      attached_by: Keyword.get(opts, :attached_by)
    })
  end

  defp learned(ctx, from, to, w) do
    insert!(ctx, %RetrievalStore.Edge{
      resident_id: ctx.id,
      from_number: from,
      to_number: to,
      w: w,
      touched_at: Clock.now(),
      touched_count: 0
    })
  end

  defp used(ctx, ref, n) do
    insert!(ctx, %RetrievalStore.UseCitation{
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: ref,
      target: "bookmark/#{n}",
      source: "list",
      at: Clock.now()
    })
  end

  defp noun(ctx, name) do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "create",
          "text" => name,
          "kind" => "person",
          "source" => "transcript/#{ctx.key}/t1"
        },
        ctx.brain
      )

    row["id"]
  end

  defp observe(ctx, noun, text) do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "observe",
          "noun" => noun,
          "text" => text,
          "source" => "transcript/#{ctx.key}/t2"
        },
        ctx.brain
      )

    row["id"]
  end

  defp run(ctx, expression, opts \\ []) do
    {:ok, ast} = Expression.parse(expression)
    graph = Graph.for_resident(ctx.id, ctx.slug, opts)
    Engine.run(ast, graph, @uncapped).record
  end

  defp hop(record, n), do: Enum.at(record.hops, n - 1)
  defp records(record), do: Enum.reject(reached(record, 1), &String.contains?(&1, ":transcript/"))
  defp reached(record, n), do: Enum.map(hop(record, n).items, & &1.citation)
  defp conns_to(record, n, c), do: Enum.find(hop(record, n).items, &(&1.citation == c)).conns

  describe "example 2: a negative learned weight never stops a citation hop" do
    test "the citation carries the cited record, by cites, in word order", ctx do
      far = bookmark(ctx, "the far end")
      target = bookmark(ctx, "quiet orchard")
      source = bookmark(ctx, "a heron, see #{b(ctx, far)} and #{b(ctx, target)}")
      learned(ctx, source, target, -0.8)

      rec = run(ctx, "#{b(ctx, source)} | #{ctx.slug}:**")

      assert b(ctx, target) in reached(rec, 1)
      assert [%{label: "cites", type: "citation"} = c] = conns_to(rec, 1, b(ctx, target))
      assert c.occurrence == b(ctx, target)

      [far_conn] = conns_to(rec, 1, b(ctx, far))
      assert far_conn.ordinal < c.ordinal
    end
  end

  describe "example 21: a revoked citation is not followed" do
    test "after she revokes the bookmark's citation of a journal row, the row is not reached; restored, it is again",
         ctx do
      row = journal(ctx, "2026-12-01", 1, "a plan")
      first = bookmark(ctx, "first")
      source = bookmark(ctx, "see #{b(ctx, first)}, then #{row}")

      # She could open the row when she wrote it: bound for following
      # (seshat#173).
      assert row in reached(run(ctx, "#{b(ctx, source)} | #{ctx.slug}:journal/**"), 1)
      assert [%{ordinal: 2}] = conns_to(run(ctx, "#{b(ctx, source)} | #{ctx.slug}:**"), 1, row)
      assert reached(run(ctx, "#{row} | {dir=in} #{ctx.slug}:bookmark/*"), 1) == [b(ctx, source)]

      # Revoked through seshat#174's control: by its place, then every
      # occurrence of the row by its citation.
      assert :ok =
               Kumbukumbu.change_bookmark_citation(ctx.id, source, 2, true, "Wrong", ctx.brain)

      assert row in reached(run(ctx, "#{b(ctx, source)} | #{ctx.slug}:journal/**"), 1)

      assert :ok =
               Kumbukumbu.change_bookmark_citation(ctx.id, source, row, true, "Wrong", ctx.brain)

      assert reached(run(ctx, "#{b(ctx, source)} | #{ctx.slug}:journal/**"), 1) == []
      assert reached(run(ctx, "#{b(ctx, source)} | {dir=both} #{ctx.slug}:journal/**"), 1) == []
      assert reached(run(ctx, "#{row} | {dir=in} #{ctx.slug}:bookmark/*"), 1) == []
      # Its citation of the other bookmark stands.
      assert b(ctx, first) in reached(run(ctx, "#{b(ctx, source)} | #{ctx.slug}:**"), 1)

      # Restored, it is followed again, at its place.
      assert :ok = Kumbukumbu.change_bookmark_citation(ctx.id, source, row, false, nil, ctx.brain)
      assert [%{ordinal: 2}] = conns_to(run(ctx, "#{b(ctx, source)} | #{ctx.slug}:**"), 1, row)
      assert reached(run(ctx, "#{row} | {dir=in} #{ctx.slug}:bookmark/*"), 1) == [b(ctx, source)]
    end
  end

  describe "seshat#173: a bookmark's citations of her other records, bound at its write" do
    test "a bookmark citing a scene, a journal row and a document is followed out and in once written",
         ctx do
      row = journal(ctx, "2026-12-04", 1, "a plan")
      scene = scene(ctx, "2026-12-04", 1)
      {:ok, _} = Oneiroi.Seshat.write(ctx.id, "writing/rye.md", "# Rye\n\nSlow.", ctx.brain)
      doc = "#{ctx.slug}:writing/rye"
      source = bookmark(ctx, "see #{row}, #{scene} and #{doc}")

      assert {:ok, %{authored_citations: occs}, _span} = Kumbukumbu.bookmark(ctx.id, source)
      assert Enum.all?(occs, &(&1["bound"] == true))

      rec = run(ctx, "#{b(ctx, source)} | #{ctx.slug}:**")
      # Beside the turn it spans.
      assert Enum.sort(records(rec)) == Enum.sort([row, scene, doc])

      for {cited, ordinal} <- [{row, 1}, {scene, 2}, {doc, 3}] do
        assert [%{label: "cites", type: "citation", ordinal: ^ordinal, occurrence: ^cited}] =
                 conns_to(rec, 1, cited)

        back = run(ctx, "#{cited} | {dir=in} #{ctx.slug}:bookmark/*")
        assert reached(back, 1) == [b(ctx, source)]
        assert [%{label: "cited by"}] = conns_to(back, 1, b(ctx, source))
      end
    end

    test "a record she could not open at writing is unbound and never followed, even once it is there",
         ctx do
      elsewhere =
        journal(ctx, "2026-12-05", 1, "work things", [
          %{"person" => "resident:#{ctx.id}", "domain" => "work"}
        ])

      missing = "#{ctx.slug}:journal/2026-12-05/2"
      open = journal(ctx, "2026-12-05", 3, "an open note")
      source = bookmark(ctx, "see #{elsewhere}, #{missing} and #{open}")

      assert {:ok, %{authored_citations: occs}, _span} = Kumbukumbu.bookmark(ctx.id, source)

      assert [
               %{"citation" => ^elsewhere, "bound" => false},
               %{"citation" => ^missing, "bound" => false},
               %{"citation" => ^open, "bound" => true} | _summary
             ] = occs

      # The missing row is written after the bookmark.
      ^missing = journal(ctx, "2026-12-05", 2, "written later")

      rec = run(ctx, "#{b(ctx, source)} | {dir=both} #{ctx.slug}:**")
      assert records(rec) == [open]

      for cited <- [elsewhere, missing] do
        assert reached(run(ctx, "#{cited} | {dir=in} #{ctx.slug}:bookmark/*"), 1) == []
      end

      # Restoring never binds an unbound occurrence (seshat#174): the
      # control refuses it.
      assert {:error, %{kind: :kumbukumbu_citation_control_refused}} =
               Kumbukumbu.change_bookmark_citation(ctx.id, source, missing, false, nil, ctx.brain)

      assert {:error, %{kind: :kumbukumbu_citation_control_refused}} =
               Kumbukumbu.change_bookmark_citation(ctx.id, source, 1, true, "No", ctx.brain)
    end
  end

  describe "example 33: admitted kinds only" do
    test "a journal row reaches the scene it cites; a cited web page yields nothing; a selector naming it is refused",
         ctx do
      row = journal(ctx, "2026-12-02", 3, "the walk")
      scene = scene(ctx, "2026-12-02", 1)
      occurrence(ctx, {"journal", "2026-12-02/3"}, 1, "scenes", "2026-12-02/1")
      occurrence(ctx, {"journal", "2026-12-02/3"}, 2, "web", "k1")
      # Attached afterwards, or unbound for following: no connection.
      unbound = scene(ctx, "2026-12-02", 2)
      occurrence(ctx, {"journal", "2026-12-02/3"}, 3, "scenes", "2026-12-02/2", binding: nil)

      occurrence(ctx, {"journal", "2026-12-02/3"}, -1, "scenes", "2026-12-02/2",
        attached_by: "resident:x"
      )

      rec = run(ctx, "#{row} | {dir=both} #{ctx.slug}:**")

      assert reached(rec, 1) == [scene]
      assert [%{label: "cites", ordinal: 1, occurrence: ^scene}] = conns_to(rec, 1, scene)
      assert rec.reached == [[1, row, scene]]
      assert rec.filtered == []
      refute unbound in reached(rec, 1)

      # The scene is cited by the row, inward.
      back = run(ctx, "#{scene} | {dir=in} #{ctx.slug}:journal/*/*")
      assert reached(back, 1) == [row]
      assert [%{label: "cited by"}] = conns_to(back, 1, row)

      # The graph answers no connection to the unadmitted page at all.
      graph = Graph.for_resident(ctx.id, ctx.slug)
      refute Enum.any?(graph.conns.([row], :both), &String.contains?(&1.to, "web/"))

      assert {:refused, "a selector naming a kind a traversal does not reach: " <> why} =
               Expression.parse("#{row} | #{ctx.slug}:web/*")

      assert why =~ "web"
    end

    test "a document's bound reference is a connection of the document, in its order", ctx do
      n = bookmark(ctx, "cited from a note")

      for {ordinal, binding} <- [{1, nil}, {2, "bound"}] do
        insert!(ctx, %Oneiroi.Seshat.Store.Reference{
          resident_id: ctx.id,
          from_path: "notes/plan.md",
          ordinal: ordinal,
          from_kind: "notes",
          target: b(ctx, n),
          slug: ctx.slug,
          kind: "bookmark",
          ref: to_string(n),
          identity: to_string(n),
          binding: binding
        })
      end

      graph = Graph.for_resident(ctx.id, ctx.slug)
      doc = "#{ctx.slug}:notes/plan"

      assert [%{from: ^doc, label: "cites", ordinal: 2}] =
               Enum.filter(graph.conns.([doc], :out), &(&1.to == b(ctx, n)))

      assert [%{to: ^doc, label: "cited by", dir: "in"}] =
               Enum.filter(graph.conns.([b(ctx, n)], :in), &(&1.to == doc))
    end

    test "a learned connection between records of different kinds is a memory connection", ctx do
      configure(%{{:kumbukumbu, :edges_refold} => :swapped})
      row = journal(ctx, "2026-12-03", 1, "a note")
      n = bookmark(ctx, "a mark")

      insert!(ctx, %RetrievalStore.RecordEdge{
        resident_id: ctx.id,
        source: "journal/2026-12-03/1",
        destination: "bookmark/#{n}",
        w: 0.4,
        touched_at: Clock.now()
      })

      rec = run(ctx, "#{row} | #{ctx.slug}:bookmark/*")
      assert [%{type: "memory", label: "learned", score: 0.4}] = conns_to(rec, 1, b(ctx, n))

      back = run(ctx, "#{b(ctx, n)} | {dir=in} #{ctx.slug}:journal/**")
      assert [%{label: "learned (in)"}] = conns_to(back, 1, row)
    end
  end

  describe "example 39: much used, not flooding" do
    test "turns that used a bookmark are reached only by an expression following score-0 citations inward",
         ctx do
      n = bookmark(ctx, "much used", "t4")
      for ref <- ~w(t1 t2 t3), do: used(ctx, ref, n)
      turns = for ref <- ~w(t1 t2 t3), do: "#{ctx.slug}:transcript/#{ctx.key}/#{ref}"

      assert reached(run(ctx, "#{b(ctx, n)} | #{ctx.slug}:transcript/**"), 1) -- turns ==
               reached(run(ctx, "#{b(ctx, n)} | #{ctx.slug}:transcript/**"), 1)

      assert reached(run(ctx, "#{b(ctx, n)} | {citation=positive, dir=in} #{ctx.slug}:**"), 1) ==
               []

      inward = run(ctx, "#{b(ctx, n)} | {citation=all, dir=in} #{ctx.slug}:transcript/**")
      assert Enum.sort(reached(inward, 1)) == Enum.sort(turns)
    end
  end

  describe "examples 4, 9 and 41: through a noun's observations" do
    setup ctx do
      first = bookmark(ctx, "two hundred twelve")
      second = bookmark(ctx, "seventy seven")
      ray = noun(ctx, "Ray")
      common = observe(ctx, ray, "Ray first said #{b(ctx, first)}")
      private = observe(ctx, ray, "later, #{b(ctx, second)}")
      {:ok, first: first, second: second, ray: ray, common: common, private: private}
    end

    test "example 4: the noun is cited by one record, then cites the other", ctx do
      noun = "#{ctx.slug}:#{ctx.ray}"

      rec =
        run(ctx, "#{b(ctx, ctx.first)} | {dir=in} #{ctx.slug}:noun/* | #{ctx.slug}:bookmark/*")

      assert reached(rec, 1) == [noun]
      assert [%{label: "cited by"}] = conns_to(rec, 1, noun)
      assert reached(rec, 2) == [b(ctx, ctx.second)]
      assert [%{label: "cites", from: ^noun} = c] = conns_to(rec, 2, b(ctx, ctx.second))
      assert c.ordinal == 2
      assert [[2, noun, b(ctx, ctx.first)]] == rec.revisits

      # Inward, the nouns citing a record are found by what their entries
      # cite, never by reading the book whole (kumbukumbu/retrieval#7).
      assert {:ok, [ray]} = NounBook.citing(ctx.id, [b(ctx, ctx.first)])
      assert ray == ctx.ray
      assert {:ok, []} = NounBook.citing(ctx.id, ["#{ctx.slug}:letter/9"])
    end

    test "examples 9 and 41: an observation not admitted is not followed; the noun still arrives by the admitted one",
         ctx do
      noun = "#{ctx.slug}:#{ctx.ray}"
      shut = "#{ctx.slug}:#{ctx.private}"
      admit = fn cits -> cits |> Enum.reject(&(&1 == shut)) |> MapSet.new() end

      rec =
        run(ctx, "#{b(ctx, ctx.first)} | {dir=in} #{ctx.slug}:noun/* | #{ctx.slug}:bookmark/*",
          admit: admit
        )

      assert reached(rec, 1) == [noun]
      assert reached(rec, 2) == []
      refute Enum.any?(rec.reached, &(List.last(&1) == b(ctx, ctx.second)))

      # From the record only the shut observation cites, the noun is not reached.
      assert reached(run(ctx, "#{b(ctx, ctx.second)} | {dir=in} #{ctx.slug}:**", admit: admit), 1) ==
               []
    end

    test "a record the admit function leaves out is no node: never reached, followed or counted",
         ctx do
      admit = fn cits -> cits |> Enum.reject(&(&1 == b(ctx, ctx.first))) |> MapSet.new() end
      graph = Graph.for_resident(ctx.id, ctx.slug, admit: admit)

      assert graph.nodes.([b(ctx, ctx.first), b(ctx, ctx.second)]) |> Map.keys() == [
               b(ctx, ctx.second)
             ]

      rec = run(ctx, "#{ctx.slug}:#{ctx.ray} | #{ctx.slug}:bookmark/*", admit: admit)
      assert reached(rec, 1) == [b(ctx, ctx.second)]
      refute Enum.any?(rec.reached, &(List.last(&1) == b(ctx, ctx.first)))
    end
  end

  describe "#485: his statement parts and quoted candidates, kinds common recall admits" do
    defp goal(ctx, name) do
      {:ok, [row | _]} =
        Nouns.write(
          ctx.id,
          %{
            "op" => "create",
            "text" => name,
            "kind" => "goal",
            "source" => "transcript/#{ctx.key}/t1"
          },
          ctx.brain
        )

      row["id"]
    end

    defp state(ctx, noun, text, extra \\ %{}) do
      {:ok, rows} =
        Nouns.write(
          ctx.id,
          Map.merge(%{"op" => "state", "noun" => noun, "part" => "what", "text" => text}, extra),
          ctx.witness
        )

      List.last(rows)
    end

    test "a bookmark citing his statement part is bound and followed to it, and statement/ and candidate/ literals are taken",
         ctx do
      haven = goal(ctx, "Haven")
      part = state(ctx, haven, "the garden is shared")
      cited = "#{ctx.slug}:#{part["id"]}"
      source = bookmark(ctx, "see #{cited}")

      assert {:ok, %{authored_citations: occs}, _span} = Kumbukumbu.bookmark(ctx.id, source)
      assert occs != [] and Enum.all?(occs, &(&1["bound"] == true and &1["kind"] == "statement"))

      rec = run(ctx, "#{b(ctx, source)} | #{ctx.slug}:**")
      assert records(rec) == [cited]
      assert [%{label: "cites", occurrence: ^cited}] = conns_to(rec, 1, cited)
      # Named as what it is, never a document (Traversal.Graph's kinds).
      assert %{kind: "statement"} = Graph.for_resident(ctx.id, ctx.slug).nodes.([cited])[cited]

      back = run(ctx, "#{cited} | {dir=in} #{ctx.slug}:bookmark/*")
      assert reached(back, 1) == [b(ctx, source)]

      for literal <- ~w(statement/a1 candidate/a1 statement/* candidate/*) do
        assert {:ok, _} = Expression.parse("#{ctx.slug}:#{literal} | #{ctx.slug}:**")
        assert {:ok, _} = Expression.parse("#{b(ctx, source)} | #{ctx.slug}:#{literal}")
      end
    end

    test "a citation in his current statement part is a connection of its noun, via the part, open only where the part is admitted",
         ctx do
      haven = goal(ctx, "Haven")
      tools = goal(ctx, "Small tools")
      part = state(ctx, tools, "it serves #{ctx.slug}:#{haven}")
      project = "#{ctx.slug}:#{tools}"
      served = "#{ctx.slug}:#{haven}"

      out = run(ctx, "#{project} | #{ctx.slug}:noun/*")
      assert reached(out, 1) == [served]
      assert [%{label: "cites", from: ^project} = c] = conns_to(out, 1, served)
      assert c.ordinal == 1
      assert reached(run(ctx, "#{served} | {dir=in} #{ctx.slug}:noun/*"), 1) == [project]

      # Not where the part is not admitted, as an observation's.
      shut = "#{ctx.slug}:#{part["id"]}"
      admit = fn cits -> cits |> Enum.reject(&(&1 == shut)) |> MapSet.new() end
      assert reached(run(ctx, "#{project} | #{ctx.slug}:noun/*", admit: admit), 1) == []
      assert reached(run(ctx, "#{served} | {dir=in} #{ctx.slug}:noun/*", admit: admit), 1) == []

      # Reworded without the citation: the past version makes none.
      _ = state(ctx, tools, "it is mine", %{"revises" => part["id"]})
      assert reached(run(ctx, "#{project} | #{ctx.slug}:noun/*"), 1) == []
      assert reached(run(ctx, "#{served} | {dir=in} #{ctx.slug}:noun/*"), 1) == []

      # Withdrawn: none.
      again = state(ctx, tools, "it serves #{served} again", %{"part" => "why"})
      assert reached(run(ctx, "#{project} | #{ctx.slug}:noun/*"), 1) == [served]

      {:ok, _} =
        Nouns.write(
          ctx.id,
          %{"op" => "withdraw", "noun" => tools, "part" => again["id"]},
          ctx.witness
        )

      assert reached(run(ctx, "#{project} | #{ctx.slug}:noun/*"), 1) == []
      assert reached(run(ctx, "#{served} | {dir=in} #{ctx.slug}:noun/*"), 1) == []
    end
  end
end
