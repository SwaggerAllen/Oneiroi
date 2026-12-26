defmodule Oneiroi.Kumbukumbu.RankedMemoryTest do
  @moduledoc """
  Ranked memory (kumbukumbu#45, #47; design/memory-weighting.md): the
  pins in the stable prefix, the index ranked against the turn's words
  with the learned edges out of its seed and a fifth drawn at random,
  and the learned edges read as stored (kumbukumbu#160): nothing learned
  into the readers' tables from being returned together, and nothing
  decayed on read. What use teaches is the refold's
  (`Oneiroi.Kumbukumbu.LearningFromUseTest`).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Edges
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Kumbukumbu.Retrieval.Ranking
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Export

  describe "the arithmetic" do
    # kumbukumbu#160: the stored weight is the weight; no decay on read.
    test "a weight is softly bounded either way" do
      up = Enum.reduce(1..200, 0.0, fn _, w -> Edges.bump(w, 0.15) end)
      down = Enum.reduce(1..200, 0.0, fn _, w -> Edges.bump(w, -0.05) end)
      assert up < 1.0 and up > 0.99
      assert down > -1.0 and down < -0.99
    end

    test "citations: a bookmark citing another is B both ways; a document's N citations are B/(N-1) a pair; the sum is bounded" do
      assert Edges.cited_by_bookmark(4, [7, 4, 7], 0.1) == [{4, 7, 0.1}, {7, 4, 0.1}]
      assert Edges.co_cited([1, 2], 0.1) == [{1, 2, 0.1}, {2, 1, 0.1}]
      assert Edges.co_cited([1], 0.1) == []
      survey = Edges.co_cited(Enum.to_list(1..11), 0.1)
      assert length(survey) == 110
      assert Enum.all?(survey, fn {_f, _t, w} -> abs(w - 0.01) < 1.0e-12 end)
      assert Edges.combined(0.95, 0.2) == 1.0
      assert Edges.combined(-0.95, -0.2) == -1.0
      assert_in_delta Edges.combined(0.3, 0.1), 0.4, 1.0e-12
    end

    test "the floor holds weights at its threshold and deletes those nearer neutral" do
      assert Edges.below_floor?(0.009, 0.01) and Edges.below_floor?(-0.009, 0.01)
      refute Edges.below_floor?(0.01, 0.01)
    end
  end

  describe "the ranking" do
    defp b(n),
      do: %{
        number: n,
        line: "memory #{n}",
        anchor_at: ~U[2026-11-01 00:00:00Z],
        tags: [],
        pinned_at: nil
      }

    # The edges and citations out of the seed as default context's hop
    # gathers them (kumbukumbu#154): the learned weight as stored,
    # the citations' contributions as they stand.
    defp rank(candidates, edges, draw, opts \\ []) do
      seeds =
        candidates |> Enum.take(Keyword.get(opts, :seeds, 1)) |> Enum.map(& &1.bookmark.number)

      gathered =
        Enum.map(
          edges,
          &%{
            from: "t:bookmark/#{&1.from_number}",
            to: "t:bookmark/#{&1.to_number}",
            type: "memory",
            label: "learned",
            score: &1.w
          }
        ) ++
          Enum.map(
            Keyword.get(opts, :citations, []),
            &%{
              from: "t:bookmark/#{&1.from_number}",
              to: "t:bookmark/#{&1.to_number}",
              type: "citation",
              label: "cites",
              score: &1.w
            }
          )

      Ranking.rank(
        candidates,
        Ranking.pull(gathered, seeds, "t"),
        Keyword.merge(
          [
            lambda: 0.3,
            # Ranked lines, and the draws apart (brain#68).
            lines: 2,
            explore: 1,
            seeds: seeds,
            min_score: 0.0,
            budget: 1500,
            draw: draw
          ],
          opts
        )
      )
    end

    test "the seed is the nearest; an edge out of it lifts a farther candidate over a nearer one" do
      candidates = [
        %{bookmark: b(1), distance: 0.1},
        %{bookmark: b(2), distance: 0.3},
        %{bookmark: b(3), distance: 0.35}
      ]

      plain = rank(candidates, [], [])
      assert plain.seeds == [1]
      assert Enum.map(plain.ranked, & &1.bookmark.number) == [1, 2]

      edge = %{from_number: 1, to_number: 3, w: 0.5}
      lifted = rank(candidates, [edge], [])
      assert Enum.map(lifted.ranked, & &1.bookmark.number) == [1, 3]
      assert [%{bookmark: %{number: 2}, why: "past the index's ranked lines"}] = lifted.rejected
      assert [%{edge: 0.5}] = Enum.filter(lifted.ranked, &(&1.bookmark.number == 3))

      # A citation's part lifts it alone.
      cited = [%{from_number: 1, to_number: 3, w: 0.5}]

      assert Enum.map(rank(candidates, [], [], citations: cited).ranked, & &1.bookmark.number) ==
               [1, 3]
    end

    test "the draw comes from outside the ranked set, and a near-miss it draws is explored, not rejected" do
      candidates = [
        %{bookmark: b(1), distance: 0.1},
        %{bookmark: b(2), distance: 0.2},
        %{bookmark: b(3), distance: 0.3}
      ]

      ranked = rank(candidates, [], [b(1), b(3), b(9)])
      assert Enum.map(ranked.ranked, & &1.bookmark.number) == [1, 2]
      assert Enum.map(ranked.explored, & &1.bookmark.number) == [3]
      assert ranked.rejected == []
    end

    # brain#68: the exploration is its own slot, with its own lines and
    # tokens; the ranked lines spending the index's budget take none of it.
    test "the draws have their own budget, apart from the ranked lines'" do
      candidates = [%{bookmark: b(1), distance: 0.1}, %{bookmark: b(2), distance: 0.2}]
      tight = Index.tokens(Index.line(b(1), "Etc/UTC")) * 2

      ranked = rank(candidates, [], [b(7), b(8)], budget: tight, explore: 2, explore_budget: 1500)
      assert Enum.map(ranked.ranked, & &1.bookmark.number) == [1, 2]
      assert Enum.map(ranked.explored, & &1.bookmark.number) == [7, 8]

      none = rank(candidates, [], [b(7)], explore: 1, explore_budget: 0)
      assert none.explored == []
    end

    test "the line rejects what scores under it" do
      candidates = [%{bookmark: b(1), distance: 0.1}, %{bookmark: b(2), distance: 0.9}]
      ranked = rank(candidates, [], [], min_score: 0.5)
      assert Enum.map(ranked.ranked, & &1.bookmark.number) == [1]
      assert [%{bookmark: %{number: 2}, why: "below the line"}] = ranked.rejected
    end
  end

  describe "a turn" do
    setup do
      witness = Fixtures.account!()
      resident = Fixtures.resident!(witness)
      actor = Actor.new(:witness, witness.id)
      brain = Actor.new(:resident, resident.id, "fake/model")
      :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
      {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
      on_exit(fn -> Fake.clear(for: resident.id) end)

      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          resident.id,
          key,
          "anchor",
          at,
          [%{role: :user, content: "a moment", sent_at: at, actor: actor}],
          brain
        )

      lines = [
        {"the heron by the weir at dawn", nil},
        {"the heron flew over the weir again", nil},
        {"a correction: the heron nests upstream, not at the weir", "correction"},
        {"the kettle on the stove", nil},
        {"pinned: the day she was named", nil}
      ]

      for {{line, register}, n} <- Enum.with_index(lines, 1) do
        {:ok, ^n} =
          Kumbukumbu.add_bookmark(
            resident.id,
            %{
              session_key: key,
              anchor_ref: "anchor",
              line: line,
              summary: line,
              register: register
            },
            brain
          )
      end

      :ok = Kumbukumbu.pin_bookmark(resident.id, 5, brain)
      {:ok, id: resident.id, key: key, actor: actor, brain: brain}
    end

    defp edges(id), do: Scope.resident(id, fn -> RetrievalStore.edges_from([1, 2, 3, 4, 5]) end)

    test "the pins are the prefix's and never the index's", ctx do
      test = self()

      Oneiroi.ToolCallFixture.script(
        fn %{messages: messages} ->
          send(test, {:request, messages})
          {:ok, "Yes."}
        end,
        for: ctx.id
      )

      {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, "the heron at the weir", ctx.actor)
      assert_received {:request, messages}
      system = Enum.filter(messages, &(&1.role == :system))
      pins = Enum.find(system, &String.starts_with?(&1.content, "# Pinned"))
      assert pins.content =~ "#5 " and pins.content =~ "the day she was named"
      index = Enum.find(system, &String.starts_with?(&1.content, "bookmark "))
      assert index.content =~ "heron"
      refute index.content =~ "the day she was named"
    end

    test "a reply with its feedback ends the turn in one call, and teaches the readers' tables nothing",
         ctx do
      test = self()

      Oneiroi.ToolCallFixture.script(
        fn _request ->
          send(test, :asked)

          {:calls, [%{name: "memory_feedback", arguments: %{used: ["1", "2"]}}],
           "The heron, yes."}
        end,
        for: ctx.id
      )

      {:ok, %{messages: messages}} =
        Oneiroi.Brain.turn(ctx.id, ctx.key, "the heron at the weir", ctx.actor)

      assert_received :asked
      refute_received :asked
      assert [:user, :tool, :assistant] = Enum.map(messages, & &1.role)
      assert List.last(messages).content == "The heron, yes."
      assert messages |> Enum.at(1) |> Map.get(:content) =~ "Noted: #1, #2 used."

      # Learning from use folds into the refold's generation alone
      # (kumbukumbu#162); the stored weights the ranking reads stand.
      assert edges(ctx.id) == []
    end

    test "nothing is learned from being returned together, and days decay nothing", ctx do
      Fake.reply("Yes.", for: ctx.id)
      {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, "the heron at the weir", ctx.actor)
      assert edges(ctx.id) == []

      Scope.platform(fn ->
        Oneiroi.Repo.insert_all(RetrievalStore.Edge, [
          %{
            resident_id: ctx.id,
            from_number: 1,
            to_number: 2,
            w: 0.4,
            touched_at: Clock.now(),
            touched_count: 0
          }
        ])
      end)

      Clock.Fake.advance(90 * 86_400)
      {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, "the heron at the weir", ctx.actor)
      assert [%{from_number: 1, to_number: 2, w: 0.4}] = edges(ctx.id)
    end

    test "a document's citations make co-citation edges, and removing a citation removes exactly its part",
         ctx do
      slug = Oneiroi.AgathosDaimon.fetch(ctx.id) |> elem(1) |> Map.get(:slug)

      cites = fn ->
        Scope.resident(ctx.id, fn -> RetrievalStore.citation_edges_from([1, 2, 3, 4]) end)
        |> Map.new(&{{&1.from_number, &1.to_number}, &1.w})
      end

      {:ok, _} =
        Oneiroi.Seshat.write(
          ctx.id,
          "writing/herons.md",
          "# Herons\n\nAt dawn (#{slug}:bookmark/1) and again (#{slug}:bookmark/2).",
          ctx.brain
        )

      assert cites.() == %{{1, 2} => 0.1, {2, 1} => 0.1}

      {:ok, _} =
        Oneiroi.Seshat.write(
          ctx.id,
          "design/three.md",
          "# Three\n\n#{slug}:bookmark/1, #{slug}:bookmark/2 and #{slug}:bookmark/4.",
          ctx.brain
        )

      by_pair = cites.()
      assert_in_delta by_pair[{1, 2}], 0.1 + 0.05, 1.0e-9
      assert_in_delta by_pair[{1, 4}], 0.05, 1.0e-9

      # The first piece drops its citations: exactly its part goes.
      {:ok, _} =
        Oneiroi.Seshat.write(ctx.id, "writing/herons.md", "# Herons\n\nNo cites now.", ctx.brain)

      by_pair = cites.()
      assert_in_delta by_pair[{1, 2}], 0.05, 1.0e-9

      # An archived document's citations are taken back with it (#53):
      # the record stays readable, the connection stops shaping.
      {:ok, _} = Oneiroi.Seshat.archive(ctx.id, "design/three.md", "superseded", ctx.brain)
      refute Map.has_key?(cites.(), {1, 4})
      assert cites.() == %{}

      # A bookmark that cites another in its own words: B both ways.
      {:ok, 6} =
        Kumbukumbu.add_bookmark(
          ctx.id,
          %{
            session_key: ctx.key,
            anchor_ref: "anchor",
            line: "after #{slug}:bookmark/3",
            summary: "s"
          },
          ctx.brain
        )

      assert %{{6, 3} => 0.1, {3, 6} => 0.1} =
               Scope.resident(ctx.id, fn -> RetrievalStore.citation_edges_from([3, 6]) end)
               |> Map.new(&{{&1.from_number, &1.to_number}, &1.w})
    end

    test "a ranked turn's recording carries the embedding model, and the export takes it along",
         ctx do
      Fake.reply("Yes.", for: ctx.id)
      {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, "the heron at the weir", ctx.actor)
      dir = Path.join(System.tmp_dir!(), "oneiroi-ranked-#{System.unique_integer([:positive])}")
      on_exit(fn -> File.rm_rf!(dir) end)
      Clock.Fake.advance(120)
      {:ok, _} = Export.write(ctx.id, dir)

      lines =
        Path.join([dir, "records", "events", "*.jsonl"])
        |> Path.wildcard()
        |> Enum.flat_map(&(&1 |> File.read!() |> String.split("\n", trim: true)))
        |> Enum.map(&Jason.decode!/1)
        |> Enum.filter(&(&1["type"] == "Oneiroi.Kumbukumbu.Events.RetrievalRecorded"))

      model = Oneiroi.Config.fetch!(:kumbukumbu, :embedding_model)

      ranked =
        Enum.filter(lines, fn l -> Enum.any?(l["data"]["uses"], &(&1["stage"] == "seed")) end)

      assert ranked != []
      assert Enum.all?(ranked, &(&1["version"] == 7 and &1["data"]["embedding_model"] == model))
    end
  end
end
