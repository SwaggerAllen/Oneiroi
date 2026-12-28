defmodule Oneiroi.Brain.ParagraphRecallTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.RecallComparison
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Turn.Assembly
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.StatementBudget

  setup do
    witness = Fixtures.account!()
    row = Fixtures.resident!(witness)
    id = row.id
    actor = Actor.new(:resident, id, "fake/model")
    user = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", user)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, user)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        "older",
        at,
        [%{role: :user, content: "alpha\n\nbeta", sent_at: at, actor: user}],
        actor
      )

    {:ok, _} = Kumbukumbu.refresh_passages(id, actor)
    {:ok, _} = Seshat.write(id, "wiki/test.md", "gamma\n\ndelta", actor)
    {:ok, _} = Seshat.classify(id, "wiki/test.md", nil, nil, "common", actor)

    turn = %{
      resident_id: id,
      slug: row.slug,
      resident: actor,
      session_key: "receiving",
      turn_ref: "now"
    }

    {:ok, row: row, turn: turn, key: key, actor: actor, id: id, user: user, witness: witness.id}
  end

  test "no bookmarks required, semantic-only matches reach both kinds with all pairs and one return each",
       c do
    opening = Kumbukumbu.memory_query(c.id, "beta\n\ngamma", c.actor, paragraphs: true)
    assert [{"beta", b}, {"gamma", g}] = opening.queries
    refute opening.whole in [nil, b, g]
    queries = [{"unrelated", b}, {"different", g}]
    index = Recall.assemble(c.turn, c.row.slug, "", %{queries: queries}, [])
    target = "transcript/#{c.key}/older"
    assert [turn, doc] = index.common
    assert turn.target == target and turn.paragraph == 1
    assert doc.target == "wiki/test" and doc.paragraph == 2
    assert length(turn.pairs) == 4 and length(doc.pairs) == 4
    assert Enum.all?(doc.pairs, &is_binary(&1.version.commit))
    assert index.text =~ "beta" and index.text =~ "gamma"
    refute index.text =~ "chunk"
    assert index.retrieval_run.query_count == 2
    assert [section] = Index.sections(c.turn, %{index: index})
    injection = Assembly.record_injection(section, c.row.slug)
    facts = Uses.from_injections([injection | Index.near_misses(index, c.row.slug)])
    assert Enum.count(facts, &(&1.stage == "returned")) == 2
    refute Enum.any?(facts, &(&1.stage == "used"))
    :ok = Kumbukumbu.record_context(c.id, c.key, "now", [injection], c.actor)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "now", facts, c.actor)
    assert {:ok, %{retrieval_run: run}} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "now")
    assert run["query_count"] == 2
    assert length(run["placed"]) == 2
    assert run["fallback"] == false

    assert {:ok, %{retrieval_run: ^run}} =
             Kumbukumbu.turn_learning({:account, c.witness}, c.id, "now")

    Fixtures.declare_domains!(c.id, c.witness, ~w(recovery))
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "older", nil, "recovery", c.user)

    refute match?(
             {:ok, %{retrieval_run: _}},
             Kumbukumbu.turn_learning({:account, c.witness}, c.id, "now")
           )
  end

  test "multiple paragraphs approach a closed door once without making a candidate", c do
    Fixtures.declare_domains!(c.id, c.witness, ~w(recovery))
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "older", nil, "recovery", c.user)

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{session_key: c.key, anchor_ref: "older", line: "hidden", summary: "hidden"},
        c.actor
      )

    text = "beta\n\nbeta"
    opening = Kumbukumbu.memory_query(c.id, text, c.actor, paragraphs: true)
    index = Recall.assemble(c.turn, c.row.slug, text, opening, [])
    assert index.doors == [1]
    assert length(String.split(index.text, "#1 (recovery)")) == 2
    refute index.text =~ "hidden"
    refute Jason.encode!(index.retrieval_run) =~ "bookmark/1"
    refute Jason.encode!(index.retrieval_run) =~ "older"
  end

  test "opening input is uncapped, skips blanks and shares the one vector for one paragraph", c do
    text = Enum.map_join(1..105, "\n \n", &"paragraph #{&1}")
    assert %{queries: queries} = Kumbukumbu.memory_query(c.id, text, c.actor, paragraphs: true)
    assert length(queries) == 105
    assert Enum.all?(queries, &is_list(elem(&1, 1)))

    assert %{whole: same, queries: [{"one", same}]} =
             Kumbukumbu.memory_query(c.id, "one", c.actor, paragraphs: true)

    assert %{whole: nil, queries: []} =
             Kumbukumbu.memory_query(c.id, " \n\n ", c.actor, paragraphs: true)
  end

  test "preview counts only opening paragraphs; with no vector nothing is listed by recency (kumbukumbu/retrieval#16 example 32)",
       c do
    turn = Map.merge(c.turn, %{mode: :preview, session_key: c.key})

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{session_key: c.key, anchor_ref: "older", line: "line", summary: "line"},
        c.actor
      )

    {sections, index} = Assembly.turn_sections(c.row, turn, "first\n\nsecond")
    assert index.included == []

    assert Enum.find(sections, &(&1.label == "index")).injection.reason ==
             "Recall text: the opening's words, whole; 2 paragraphs, queried at the turn, where the splat runs (kumbukumbu/retrieval#11)"

    {sections, _} = Assembly.turn_sections(c.row, Map.put(turn, :recall, "beta"), "a\n\nb")

    assert Enum.find(sections, &(&1.label == "index")).injection.reason ==
             "Recall text: the opening's own part; 1 paragraph, queried at the turn, where the splat runs (kumbukumbu/retrieval#11)"

    {_, live} = Assembly.turn_sections(c.row, %{turn | mode: :normal}, "line\n\ngamma")
    assert live.retrieval_run.query_count == 2
    assert "wiki/test" in Enum.map(live.common, & &1.target)
    assert Enum.count(live.common, &(&1.target == "bookmark/1")) == 1
    assert live.explored == []
    # One splat a turn, from every paragraph's anchors together.
    assert [%{record: %{"splat" => _}}] = live.traversal
    Fake.embed_fail(:transport)
    {_, fallback} = Assembly.turn_sections(c.row, %{turn | mode: :normal}, "first\n\nsecond")
    assert fallback.splat.reason == :no_embedding
    assert fallback.text =~ "No anchors: no embedding came back for the words."
    assert fallback.common == []
    assert fallback.traversal == []
  end

  # kumbukumbu#249: a platform-written opening names its recall text, and
  # its stock wording is never queried or embedded.
  test "a turn's recall reads only its recall text, and stock wording is never embedded", c do
    Fake.embed_texts_probe(self())
    turn = Map.merge(c.turn, %{session_key: c.key, recall: "beta\n\ngamma"})
    stock = "This is a run of your work line.\n\nRecord it with your queue tools."
    {_, index} = Assembly.turn_sections(c.row, turn, stock <> "\n\nbeta\n\ngamma")
    assert index.retrieval_run.query_count == 2
    assert Enum.map(index.retrieval_run.paragraphs, & &1.text) == ["beta", "gamma"]
    embedded = embedded_texts()
    assert "beta" in embedded
    refute Enum.any?(embedded, &(&1 =~ "work line" or &1 =~ "queue tools"))
  end

  test "an opening naming no recall text has nothing to compare, lists nothing by recency and embeds none of it (example 31)",
       c do
    Fake.embed_texts_probe(self())

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{session_key: c.key, anchor_ref: "older", line: "line", summary: "line"},
        c.actor
      )

    turn = Map.merge(c.turn, %{session_key: c.key, recall: :none})
    {_, index} = Assembly.turn_sections(c.row, turn, "This is a run of your work line.\n\nbeta")
    assert index.splat.reason == :nothing_to_compare
    assert index.text =~ "No anchors: there was nothing to compare."
    assert index.retrieval_run.query_count == 0
    assert index.common == []
    assert index.traversal == []
    refute Enum.any?(embedded_texts(), &(&1 =~ "work line"))
  end

  test "a turn with an image and no words has nothing to compare: no embedding, no traversal, nothing by recency (example 31)",
       c do
    Fake.embed_texts_probe(self())

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{session_key: c.key, anchor_ref: "older", line: "line", summary: "line"},
        c.actor
      )

    turn = Map.merge(c.turn, %{session_key: c.key, mode: :normal})
    {_, index} = Assembly.turn_sections(c.row, turn, "")
    assert index.splat.reason == :nothing_to_compare
    assert index.text =~ "No anchors: there was nothing to compare."
    assert index.common == []
    assert index.traversal == []
    # Only the bookmark's own words are embedded, for its own index;
    # nothing is asked for the turn.
    assert Enum.uniq(embedded_texts()) -- ["line line"] == []
  end

  # 2026-12-24: every paragraph of a long work session's turn read the
  # same big turns of that session again, and each copy was held to the
  # end of the turn's recall, about 1.5 GB of them. A turn is read once.
  test "the transcript turns every paragraph names are read once for the turn", c do
    at = Clock.now()
    big = String.duplicate("a long tool result ", 5_000)

    for n <- 1..3 do
      content = "beta\n\n#{big}#{n}"

      :ok =
        Kumbukumbu.capture(
          c.id,
          c.key,
          "big-#{n}",
          at,
          [%{role: :user, content: content, sent_at: at, actor: c.user}],
          c.actor
        )
    end

    {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.actor)
    %{queries: [{"beta", b}]} = Kumbukumbu.memory_query(c.id, "beta", c.actor, paragraphs: true)
    queries = for n <- 1..12, do: {"beta #{n}", b}

    {index, statements} =
      StatementBudget.statements(fn ->
        Recall.assemble(c.turn, c.row.slug, "", %{queries: queries}, [])
      end)

    named = for n <- 1..3, do: "transcript/#{c.key}/big-#{n}"
    assert Enum.all?(named, &(&1 in Enum.map(index.common, fn e -> e.target end)))

    # The read of the named turns' words (ConversationStore.target_turns/2).
    turn_reads =
      Enum.filter(
        statements,
        &(&1 =~ ~s(FROM "kumbukumbu_message") and &1 =~ ~s("content") and
            &1 =~ ~s("turn_ref" = ANY))
      )

    assert length(turn_reads) == 1
  end

  test "the witness's message is queried whole, a paragraph at a time", c do
    turn = Map.put(c.turn, :session_key, c.key)
    {_, index} = Assembly.turn_sections(c.row, turn, "first\n\nsecond\n\nthird")
    assert Enum.map(index.retrieval_run.paragraphs, & &1.text) == ["first", "second", "third"]
    refute Enum.any?(index.retrieval_run.paragraphs, &Map.has_key?(&1, :budget_exhausted))
  end

  test "past the recall budget the paragraphs left query nothing further and say so", c do
    configure(%{{:kumbukumbu, :recall_budget_ms} => 0})
    opening = Kumbukumbu.memory_query(c.id, "beta\n\ngamma", c.actor, paragraphs: true)
    index = Recall.assemble(c.turn, c.row.slug, "", opening, [])
    assert [%{budget_exhausted: true}, %{budget_exhausted: true}] = index.retrieval_run.paragraphs
    refute Enum.any?(index.common, &(&1.target == "transcript/#{c.key}/older"))
    refute Enum.any?(index.common, &(&1.target == "wiki/test"))
  end

  # kumbukumbu#251, kumbukumbu#252: a recall text given in parts is read
  # a part at a time, each part held by key once read whole, and a later
  # turn reads only the parts it has not held.
  describe "a recall text in parts" do
    test "each review's round is its own batch, and a later turn reads only the new round", c do
      rounds = ["alpha", "gamma", "delta"]
      turn = Map.merge(c.turn, %{session_key: c.key, recall: ["beta" | rounds]})

      {{_, first}, before} =
        StatementBudget.statements(fn -> Assembly.turn_sections(c.row, turn, "stock words") end)

      assert Enum.map(first.retrieval_run.paragraphs, &{&1.text, &1.batch}) ==
               [{"beta", 1}, {"alpha", 2}, {"gamma", 3}, {"delta", 4}]

      refute Enum.any?(first.retrieval_run.paragraphs, &Map.has_key?(&1, :held_at))
      assert passage_reads(before) == 4
      assert "wiki/test" in Enum.map(first.common, & &1.target)

      # A fourth round: the three before it and the task's own words are
      # read from the store, the new round alone afresh.
      turn = %{turn | recall: ["beta" | rounds] ++ ["epsilon"]}

      {{_, second}, after_round} =
        StatementBudget.statements(fn -> Assembly.turn_sections(c.row, turn, "stock words") end)

      assert passage_reads(after_round) == 1
      paragraphs = second.retrieval_run.paragraphs
      assert Enum.map(paragraphs, & &1.batch) == [1, 2, 3, 4, 5]
      assert Enum.all?(Enum.take(paragraphs, 4), &is_binary(&1.held_at))
      refute Map.has_key?(List.last(paragraphs), :held_at)

      # Nothing is lost: what the held rounds found still places.
      assert "wiki/test" in Enum.map(second.common, & &1.target)

      {{_, _}, again} =
        StatementBudget.statements(fn -> Assembly.turn_sections(c.row, turn, "stock words") end)

      assert passage_reads(again) == 0
    end

    test "a batch that fails on its connection degrades alone and the turn completes", c do
      assert Oneiroi.Config.fetch!(:kumbukumbu, :records) == Seshat

      %{queries: [{"alpha", poison}]} =
        Kumbukumbu.memory_query(c.id, "alpha", c.actor, paragraphs: true)

      Process.put(:failing_faces, poison)

      configure(%{
        {:kumbukumbu, :records} => __MODULE__.FailingFaces,
        {:kumbukumbu, :report_face_similarity} => 0.9
      })

      turn = Map.merge(c.turn, %{session_key: c.key, recall: ["gamma", "alpha"]})

      {_, index} =
        ExUnit.CaptureLog.with_log(fn -> Assembly.turn_sections(c.row, turn, "stock words") end)
        |> elem(0)

      assert [%{text: "gamma"} = kept, %{text: "alpha", degraded: true}] =
               index.retrieval_run.paragraphs

      refute Map.has_key?(kept, :degraded)
      assert "wiki/test" in Enum.map(index.common, & &1.target)

      # A degraded batch is never held: the next turn reads it afresh.
      Process.delete(:failing_faces)
      {_, next} = Assembly.turn_sections(c.row, turn, "stock words")
      assert [%{held_at: _}, alpha] = next.retrieval_run.paragraphs
      refute Map.has_key?(alpha, :held_at)
      refute Map.has_key?(alpha, :degraded)
    end

    test "a batch the turn's budget cut is never held, and the next turn reads it afresh", c do
      turn = Map.merge(c.turn, %{session_key: c.key, recall: ["beta", "gamma"]})
      configure(%{{:kumbukumbu, :recall_budget_ms} => 0})
      {_, cut} = Assembly.turn_sections(c.row, turn, "stock words")
      assert Enum.all?(cut.retrieval_run.paragraphs, & &1.budget_exhausted)
      configure(%{{:kumbukumbu, :recall_budget_ms} => 10_000})
      {_, next} = Assembly.turn_sections(c.row, turn, "stock words")
      refute Enum.any?(next.retrieval_run.paragraphs, &Map.has_key?(&1, :held_at))
      assert "wiki/test" in Enum.map(next.common, & &1.target)
    end

    test "a batch's key moves with the policy, the model, the room and the words", c do
      ctx = %{id: c.id, room: nil, audience: nil}
      key = Recall.batch_key(ctx, "beta")
      assert key == Recall.batch_key(ctx, "beta")
      refute key == Recall.batch_key(ctx, "beta", 1)
      refute key == Recall.batch_key(ctx, "gamma")
      refute key == Recall.batch_key(%{ctx | room: "recovery"}, "beta")
      refute key == Recall.batch_key(%{ctx | id: Ecto.UUID.generate()}, "beta")
      configure(%{{:kumbukumbu, :embedding_model} => "another/model"})
      refute key == Recall.batch_key(ctx, "beta")
    end

    test "a preview holds nothing and reads its parts as one", c do
      turn = Map.merge(c.turn, %{session_key: c.key, recall: ["beta", "gamma"], mode: :trial})
      opening = Kumbukumbu.memory_query(c.id, "beta\n\ngamma", c.actor, paragraphs: true)
      index = Recall.assemble(turn, c.row.slug, "", opening, [])
      refute Enum.any?(index.retrieval_run.paragraphs, &Map.has_key?(&1, :batch))
    end
  end

  defmodule FailingFaces do
    @moduledoc "The records port as it is, but the face read of one batch's vectors fails on its connection, as a checkout past its bound does."
    @real Oneiroi.Seshat

    for {name, arity} <- @real.__info__(:functions), name != :bookmark_faces_many do
      args = Macro.generate_arguments(arity, __MODULE__)
      def unquote(name)(unquote_splicing(args)), do: @real.unquote(name)(unquote_splicing(args))
    end

    def bookmark_faces_many(id, room, vectors, floor, mode, numbers) do
      poison = Process.get(:failing_faces)

      if is_list(poison) and poison in vectors,
        do:
          raise(
            DBConnection.ConnectionError,
            "client timed out because it checked out the connection for longer than 15000ms"
          ),
        else: @real.bookmark_faces_many(id, room, vectors, floor, mode, numbers)
    end
  end

  defp passage_reads(statements),
    do: Enum.count(statements, &(&1 =~ "kumbukumbu_passage" and &1 =~ "<=>"))

  defp embedded_texts do
    receive do
      {:nisaba_fake_embed_texts, texts} -> texts ++ embedded_texts()
    after
      0 -> []
    end
  end

  test "all arms use the same snapshot, A has no chunk evidence, only C splits, no facts are recorded",
       c do
    fixtures = [%{id: 1, text: "beta\n\ngamma", topics: [], kind: :platform}]
    [run] = RecallComparison.run(c.turn, fixtures)
    assert [run] == RecallComparison.run(c.turn, fixtures)
    assert run.arms.a.run.query_count == 1 and run.arms.b.run.query_count == 1
    assert run.arms.c.run.query_count == 2
    assert Enum.all?(run.arms.a.run.candidates, &(&1.pairs == []))
    assert Enum.any?(run.arms.b.run.candidates, &(&1.pairs != []))
    assert {:error, _} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "now")
    assert %{topics: [], longest: %{query_count: 2}} = RecallComparison.report([run])
  end

  test "the report applies only supplied relevance judgments and shows B beside every change" do
    arm = fn lines -> %{lines: lines, run: %{query_count: 1}} end
    arms = %{a: arm.(["a"]), b: arm.(["b"]), c: arm.(["c"])}
    control = %{id: 1, kind: :control, topics: [], text: "x", arms: arms}
    topic = make_ref()
    thin = %{control | id: 2, kind: :thin, topics: [topic]}
    assert [%{a: :pending}] = RecallComparison.report([thin]).topics

    report =
      RecallComparison.report([control, thin], %{
        1 => %{control: :as_relevant},
        2 => %{relevant: %{topic => ["a", "b"]}}
      })

    assert [%{a: :served, b: :served, c: :missed}] = report.regressions
    assert [%{lines: %{a: ["a"], b: ["b"], c: ["c"]}}] = report.changed_controls

    report =
      RecallComparison.report([control, thin], %{
        1 => %{control: :less_relevant},
        2 => %{relevant: %{topic => []}}
      })

    assert [%{id: 1}] = report.regressions
    assert [%{id: 2}] = report.missed_both
    assert report.missed_both == report.residual
  end
end
