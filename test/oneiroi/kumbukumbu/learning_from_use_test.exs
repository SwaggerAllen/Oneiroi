defmodule Oneiroi.Kumbukumbu.LearningFromUseTest do
  @moduledoc """
  Learning from use (kumbukumbu#156, #160, #161) and the cutover refold
  (kumbukumbu#162), against the acceptance examples of the frozen
  proposal (house/strut:doc/shared/lily/design/retrieval-tuning-behavior.md@364920c,
  §9), numbers as written, at the lean defaults: D = 0.10, ε = 0.01.

  Each test names its example. An example whose dependency is not built
  is tested only in the part that stands without it, and says so: the
  tick, the bonus and the charge wait on the per-hop path record
  (kumbukumbu#159), and the use-citations and turn connections on a
  citable turn (kumbukumbu#157, #158). Nothing here fakes a path or a
  turn identity: every reached return in these tests is path missing.

  The refold is fed as its subscription would feed it: every event since
  the test's start, upcast, through `EdgesRefold.handle/2`. In every
  test, every citation present before is present after, unchanged.
  """
  # Reads the event store's head and replays the log from it.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.EdgeTables
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.Projectors.EdgesRefold
  alias Oneiroi.Kumbukumbu.Store
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @name "kumbukumbu_edges_4"

  # The examples' letters, as bookmark numbers.
  @s 1
  @u 2
  @x 3
  @y 4
  @z 5
  @r 6
  @q 7
  @v 8
  @c 9
  @m 10
  @cited 11
  @pin 12

  setup do
    configure(%{{:kumbukumbu, :edges_rebuild_pace_ms} => 0})
    head = Notices.head()
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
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

    for n <- 1..@pin do
      register = if n == @c, do: "correction", else: nil

      {:ok, ^n} =
        Kumbukumbu.add_bookmark(
          resident.id,
          %{
            session_key: key,
            anchor_ref: "anchor",
            line: "memory #{n}",
            summary: "memory #{n}",
            register: register
          },
          brain
        )
    end

    :ok = Kumbukumbu.pin_bookmark(resident.id, @pin, brain)

    # A citation, in the table the readers read, that nothing here may touch.
    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(2).citation, Store.CitationEdge}, [
        %{resident_id: resident.id, source: "writing/x", from_number: @u, to_number: @r, w: 0.05}
      ])
    end)

    ctx = %{
      id: resident.id,
      key: key,
      brain: brain,
      head: head,
      slug: resident.slug,
      witness: witness.id
    }

    {:ok, ctx}
  end

  # ---- the turn's recordings ----

  defp b(n), do: "bookmark/#{n}"

  defp reached(n), do: [use(b(n), "considered", "index"), use(b(n), "returned", "index")]
  defp seed(n), do: [use(b(n), "seed", "index")]
  defp random(n), do: [use(b(n), "returned", "explored")]
  defp similar(n), do: [use(b(n), "returned", "madeleine")]
  defp use(target, stage, via), do: %{target: target, stage: stage, via: via}

  defp returned(ctx, turn, uses),
    do: :ok = Kumbukumbu.record_retrieval(ctx.id, ctx.key, turn, uses, ctx.brain)

  defp listed(ctx, turn, numbers),
    do: given(ctx, turn, "list", Enum.map(numbers, &b/1))

  defp flagged(ctx, turn), do: given(ctx, turn, "flag", [])

  defp given(ctx, turn, reading, targets) do
    uses =
      case targets do
        [] -> [use("turn/#{turn}", "used", "feedback")]
        targets -> Enum.map(targets, &use(&1, "used", "feedback"))
      end

    :ok =
      Kumbukumbu.record_retrieval(ctx.id, ctx.key, turn, uses, ctx.brain,
        feedback: %{reading: reading, used: targets, refused: []}
      )
  end

  defp replied(ctx, turn, numbers),
    do:
      :ok =
        Kumbukumbu.record_retrieval(
          ctx.id,
          ctx.key,
          turn,
          Enum.map(numbers, &use(b(&1), "used", "reply")),
          ctx.brain
        )

  defp tool(ctx, turn, args),
    do:
      Tools.run("memory_feedback", Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: turn,
        started_at: Clock.now(),
        resident: ctx.brain
      })

  # ---- the refold ----

  defp replay(ctx) do
    (ctx.head + 1)
    |> Oneiroi.EventStore.stream_all_forward()
    |> Enum.each(fn r ->
      :ok =
        EdgesRefold.handle(
          Upcaster.upcast(r.data, meta(r.event_number, r)),
          meta(r.event_number, r)
        )
    end)

    Process.delete(:oneiroi_scope)
  end

  defp meta(number, r),
    do: %{
      handler_name: @name,
      event_number: number,
      stream_id: r.stream_uuid,
      stream_version: r.stream_version
    }

  defp put(ctx, from, to, w) do
    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(4).edge, Store.LearnedEdge}, [
        %{resident_id: ctx.id, from_number: from, to_number: to, w: w, touched_at: Clock.now()}
      ])
    end)
  end

  defp edges(ctx) do
    Scope.platform(fn ->
      from(e in {EdgeTables.of(4).edge, Store.LearnedEdge},
        where: e.resident_id == ^ctx.id,
        select: {{e.from_number, e.to_number}, e.w}
      )
      |> Repo.all()
      |> Map.new()
    end)
  end

  defp w(ctx, from, to), do: Map.get(edges(ctx), {from, to})

  defp record(ctx, turn) do
    {:ok, r} = Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, turn)
    r
  end

  defp citations(ctx),
    do:
      Scope.platform(fn ->
        Repo.all(
          from(c in {EdgeTables.of(2).citation, Store.CitationEdge},
            where: c.resident_id == ^ctx.id,
            select: {c.source, c.from_number, c.to_number, c.w}
          )
        )
      end)

  # The seed counts (kumbukumbu#53's opportunity counter) of generations
  # 2 and 3, as live dispatch and the replay leave them.
  defp seed_counts(ctx),
    do:
      Scope.platform(fn ->
        for g <- [2, 3],
            row <-
              Repo.all(
                from(s in {EdgeTables.of(g).source, Store.EdgeSource},
                  where: s.resident_id == ^ctx.id,
                  select: {s.number, s.seeded}
                )
              ),
            do: {g, row}
      end)

  defp citations_untouched(ctx),
    do: assert(citations(ctx) == [{"writing/x", @u, @r, 0.05}])

  defp assert_w(ctx, from, to, expected),
    do: assert_in_delta(w(ctx, from, to), expected, 1.0e-9)

  # ---- examples ----

  describe "the three readings (kumbukumbu#156)" do
    # Example 5, the readings' part: the numbers wait on the tick.
    test "example 5: an empty list, no call and the flag are three readings on the record", ctx do
      for turn <- ~w(t-empty t-flag t-none),
          do: returned(ctx, turn, seed(@s) ++ reached(@x))

      listed(ctx, "t-empty", [])
      flagged(ctx, "t-flag")
      replay(ctx)

      assert record(ctx, "t-empty").reading == "list"
      assert record(ctx, "t-flag").reading == "flag"
      assert record(ctx, "t-none").reading == "none"
      assert edges(ctx) == %{}
      citations_untouched(ctx)
    end

    # Example 3, its no-citation part: the flag writes no use and no
    # connection; the tick it still takes waits on the path record.
    test "example 3: under the flag nothing is used and nothing is learned", ctx do
      returned(ctx, "t", seed(@s) ++ reached(@x))
      flagged(ctx, "t")
      replay(ctx)

      assert %{reading: "flag", used: [], changes: []} = record(ctx, "t")
      assert edges(ctx) == %{}
      citations_untouched(ctx)
    end

    # Example 4, as reworded at 69.8/q2: a turn with no feedback call
    # (and nothing cited) gets a bookkeeping row and nothing else.
    test "example 4: no learning record: no weight, charge or opportunity change, except co-use D from citations in her own outputs (#156); a bookkeeping row reading 'none' (not given) may be written",
         ctx do
      put(ctx, @s, @x, 0.50)
      put(ctx, @s, @y, -0.40)
      put(ctx, @x, @y, 0.30)
      before = edges(ctx)

      for turn <- ~w(t t-2 t-3),
          do: returned(ctx, turn, seed(@s) ++ reached(@x) ++ reached(@y) ++ random(@r))

      replay(ctx)

      # No weight changes, and no connection is created or deleted.
      assert edges(ctx) == before
      assert_w(ctx, @s, @x, 0.50)

      for turn <- ~w(t t-2 t-3) do
        r = record(ctx, turn)
        # The bookkeeping row: not given, nothing used, no step of any kind,
        # so no E charged.
        assert %{reading: "none", used: [], refused: [], changes: []} = r
        refute Enum.any?(r.changes, &(&1["step"] in ["charged", "tick", "co-use", "floor"]))
      end

      # No opportunity counter ticks: the refold keeps none, and the seed
      # count the generations before it kept is not written either.
      assert seed_counts(ctx) == []
      assert %{not_given: 3, replayed: 0} = Kumbukumbu.cutover_record(ctx.id)
      citations_untouched(ctx)
    end
  end

  describe "what is never learned (kumbukumbu#160)" do
    test "example 6: unwalked edges are unchanged", ctx do
      put(ctx, @s, @y, 0.30)
      put(ctx, @s, @z, 0.20)
      returned(ctx, "t", seed(@s) ++ reached(@s) ++ similar(@y) ++ reached(@u))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert_w(ctx, @s, @y, 0.30)
      assert_w(ctx, @s, @z, 0.20)
      assert record(ctx, "t").returned[b(@y)] == "similar"
      citations_untouched(ctx)
    end

    test "example 9: a negative edge is frozen while untested, over a hundred turns", ctx do
      put(ctx, @q, @r, -0.60)

      for i <- 1..100 do
        turn = "t-#{i}"
        returned(ctx, turn, seed(@s) ++ reached(@u) ++ reached(@x))
        listed(ctx, turn, [@u])
      end

      replay(ctx)
      assert_w(ctx, @q, @r, -0.60)
      citations_untouched(ctx)
    end

    test "example 14: no edges from non-use", ctx do
      put(ctx, @x, @y, 0.25)
      returned(ctx, "t", seed(@s) ++ reached(@x) ++ reached(@y) ++ reached(@u))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert edges(ctx) == %{{@x, @y} => 0.25}
      assert record(ctx, "t").changes == []
      citations_untouched(ctx)
    end

    test "example 16: nothing is learned from being returned together, in every reading", ctx do
      variants = [
        {"t-none", fn _ -> :ok end},
        {"t-empty", &listed(ctx, &1, [])},
        {"t-flag", &flagged(ctx, &1)},
        {"t-other", &listed(ctx, &1, [@u])}
      ]

      for {turn, give} <- variants do
        returned(ctx, turn, seed(@s) ++ reached(@x) ++ reached(@y) ++ reached(@u))
        give.(turn)
      end

      replay(ctx)
      refute Map.has_key?(edges(ctx), {@x, @y})
      refute Map.has_key?(edges(ctx), {@y, @x})

      # Both used: then D, and only then.
      returned(ctx, "t-both", reached(@x) ++ reached(@y))
      listed(ctx, "t-both", [@x, @y])
      replay(ctx)
      assert_w(ctx, @x, @y, 0.10)
      assert_w(ctx, @y, @x, 0.10)
      citations_untouched(ctx)
    end

    test "example 27: a missing path is not an empty path", ctx do
      put(ctx, @s, @x, 0.50)
      returned(ctx, "t", seed(@s) ++ reached(@x) ++ similar(@y) ++ reached(@u))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert_w(ctx, @s, @x, 0.50)
      r = record(ctx, "t")
      assert %{"kind" => "path_missing", "target" => b(@x)} in r.missing
      refute Enum.any?(r.missing, &(&1["target"] == b(@y)))
      assert r.returned[b(@x)] == "reached" and r.returned[b(@y)] == "similar"
      citations_untouched(ctx)
    end

    test "example 30: no feedback, no blame: a turn with a record and no feedback replays nothing",
         ctx do
      put(ctx, @s, @x, 0.50)
      returned(ctx, "t", seed(@s) ++ reached(@x) ++ reached(@y))
      replay(ctx)

      assert_w(ctx, @s, @x, 0.50)
      assert %{reading: "none", changes: []} = record(ctx, "t")
      assert %{not_given: 1, replayed: 0} = Kumbukumbu.cutover_record(ctx.id)
      citations_untouched(ctx)
    end
  end

  describe "co-use (kumbukumbu#160)" do
    test "example 10: random recovery rehabilitates a recorded route and invents none", ctx do
      put(ctx, @q, @r, -0.60)
      put(ctx, @u, @r, -0.60)
      returned(ctx, "t", seed(@s) ++ reached(@u) ++ random(@r))
      listed(ctx, "t", [@u, @r])
      replay(ctx)

      assert_w(ctx, @u, @r, -0.44)
      assert_w(ctx, @q, @r, -0.60)
      r = record(ctx, "t")
      assert r.returned[b(@r)] == "random"
      refute Enum.any?(r.missing, &(&1["target"] == b(@r)))

      assert %{"from" => @u, "to" => @r, "step" => "co-use", "before" => -0.6} =
               Enum.find(r.changes, &(&1["from"] == @u and &1["to"] == @r))

      citations_untouched(ctx)
    end

    # The turn edges T↔U and T↔R at A wait on a citable turn.
    test "example 11: random co-use creates an association, never a route", ctx do
      returned(ctx, "t", seed(@s) ++ reached(@u) ++ random(@r))
      listed(ctx, "t", [@u, @r])
      replay(ctx)

      assert_w(ctx, @u, @r, 0.10)
      assert_w(ctx, @r, @u, 0.10)
      r = record(ctx, "t")
      assert r.returned[b(@r)] == "random"
      assert Enum.all?(r.changes, &(&1["step"] == "co-use"))

      assert %{"kind" => "turn_identity_unresolved"} =
               Enum.find(r.missing, &(&1["kind"] == "turn_identity_unresolved"))

      citations_untouched(ctx)
    end

    # The use-citation and T↔U at A wait on a citable turn.
    test "example 19: used without being returned gets co-use, walked or not", ctx do
      returned(ctx, "t", seed(@s) ++ reached(@x))
      listed(ctx, "t", [@u, @x])
      replay(ctx)

      assert_w(ctx, @u, @x, 0.10)
      assert_w(ctx, @x, @u, 0.10)
      refute Map.has_key?(record(ctx, "t").returned, b(@u))
      citations_untouched(ctx)
    end

    # S→U's tick and bonus wait on the path record; T↔U and T↔V on a
    # citable turn.
    test "example 21: the unwalked pair gets D with no tick, the untouched stays", ctx do
      put(ctx, @u, @v, 0.30)
      put(ctx, @v, @u, 0.30)
      put(ctx, @s, @y, 0.20)
      returned(ctx, "t", seed(@s) ++ reached(@u) ++ similar(@v))
      listed(ctx, "t", [@u, @v])
      replay(ctx)

      assert_w(ctx, @u, @v, 0.37)
      assert_w(ctx, @v, @u, 0.37)
      assert_w(ctx, @s, @y, 0.20)
      citations_untouched(ctx)
    end

    # S→C's tick and its bonus or charge wait on the path record.
    test "example 23: no correction exemption: a correction is used or unused like anything else",
         ctx do
      returned(ctx, "t-a", seed(@s) ++ reached(@c) ++ reached(@u))
      listed(ctx, "t-a", [@c, @u])
      replay(ctx)
      assert_w(ctx, @c, @u, 0.10)
      assert_w(ctx, @u, @c, 0.10)
      citations_untouched(ctx)
    end

    # S→M's tick and bonus wait on the path record; T→M and T↔M on a
    # citable turn.
    test "example 24: used to correct it is use", ctx do
      returned(ctx, "t", seed(@s) ++ reached(@m) ++ reached(@u))
      listed(ctx, "t", [@m, @u])
      replay(ctx)

      assert_w(ctx, @m, @u, 0.10)
      assert_w(ctx, @u, @m, 0.10)
      citations_untouched(ctx)
    end

    test "a pin learns no connection", ctx do
      returned(ctx, "t", reached(@u))
      listed(ctx, "t", [@u, @pin])
      replay(ctx)

      assert edges(ctx) == %{}
      citations_untouched(ctx)
    end

    test "the floor deletes a connection raised to within ε of neutral, and records it", ctx do
      put(ctx, @u, @x, -0.11)
      returned(ctx, "t", reached(@u) ++ reached(@x))
      listed(ctx, "t", [@u, @x])
      replay(ctx)

      # -0.11 + 0.1·1.11 = 0.001: under ε, deleted.
      refute Map.has_key?(edges(ctx), {@u, @x})
      steps = for c <- record(ctx, "t").changes, c["from"] == @u, c["to"] == @x, do: c["step"]
      assert steps == ["co-use", "floor"]
      citations_untouched(ctx)
    end
  end

  describe "what her outputs cite (kumbukumbu#156)" do
    # The use-citation and T↔#77 at A wait on a citable turn.
    test "example 25: cited in the text, no list entry, never compared with retrieval", ctx do
      put(ctx, @s, @x, 0.50)
      returned(ctx, "t", seed(@s) ++ reached(@x) ++ reached(@u))
      listed(ctx, "t", [@u])
      replied(ctx, "t", [@cited])
      replay(ctx)

      assert_w(ctx, @u, @cited, 0.10)
      assert_w(ctx, @cited, @u, 0.10)
      assert_w(ctx, @s, @x, 0.50)
      used = record(ctx, "t").used
      assert %{target: b(@cited), source: "text"} in used
      assert %{target: b(@u), source: "list"} in used

      # With no call: the text citation is used all the same, and nothing
      # anywhere is charged.
      returned(ctx, "t-2", seed(@s) ++ reached(@x))
      replied(ctx, "t-2", [@cited])
      replay(ctx)
      assert %{reading: "none", used: [%{source: "text"}]} = record(ctx, "t-2")
      assert_w(ctx, @s, @x, 0.50)
      citations_untouched(ctx)
    end

    # Example 25's no-call variant, as 69.8/q6 rules: citations in her
    # own outputs are evidence given through the text, so co-use D
    # applies; E and the tick do not, and nothing else moves.
    test "example 25, no call: two bookmarks her outputs cite get D, and nothing else changes",
         ctx do
      put(ctx, @s, @x, 0.50)
      put(ctx, @s, @y, -0.40)
      put(ctx, @x, @y, 0.30)
      put(ctx, @u, @cited, 0.20)

      # Her reply cites two; a letter she sends in another turn cites two.
      returned(ctx, "t", seed(@s) ++ reached(@x) ++ reached(@y))
      replied(ctx, "t", [@u, @cited])

      returned(ctx, "t-2", seed(@s) ++ reached(@x) ++ random(@r))

      :ok =
        Kumbukumbu.record_retrieval(
          ctx.id,
          ctx.key,
          "t-2",
          [use(b(@v), "used", "letter_send"), use(b(@m), "used", "letter_send")],
          ctx.brain
        )

      replay(ctx)

      # D on each cited pair: an existing one raised, a new one created.
      assert_w(ctx, @u, @cited, 0.28)
      assert_w(ctx, @cited, @u, 0.10)
      assert_w(ctx, @v, @m, 0.10)
      assert_w(ctx, @m, @v, 0.10)

      # No other edge changes: the returned and unused are not charged,
      # and no walked or unwalked connection ticks.
      assert_w(ctx, @s, @x, 0.50)
      assert_w(ctx, @s, @y, -0.40)
      assert_w(ctx, @x, @y, 0.30)
      assert map_size(edges(ctx)) == 7

      for turn <- ~w(t t-2) do
        r = record(ctx, turn)
        assert r.reading == "none"
        assert Enum.all?(r.used, &(&1.source == "text"))
        assert Enum.all?(r.changes, &(&1["step"] == "co-use"))
      end

      # No opportunity counter ticks.
      assert seed_counts(ctx) == []
      assert %{outputs_only: 2, not_given: 0} = Kumbukumbu.cutover_record(ctx.id)
      citations_untouched(ctx)
    end

    test "a text citation joins a list: a record named in both is used from both", ctx do
      listed(ctx, "t", [@u])
      replied(ctx, "t", [@u, @x])
      replay(ctx)

      used = record(ctx, "t").used
      assert %{target: b(@u), source: "both"} in used
      assert %{target: b(@x), source: "text"} in used
      citations_untouched(ctx)
    end
  end

  describe "her feedback tool (brain#179)" do
    test "example 17: the flag with a list is refused by name, and nothing changes", ctx do
      out = tool(ctx, "t", %{used: [to_string(@u)], no_memory: true})
      assert out =~ "Not done" and out =~ "no_memory" and out =~ "Nothing was recorded"
      refute Kumbukumbu.feedback_given?(ctx.id, "t")
      replay(ctx)
      assert edges(ctx) == %{}
      citations_untouched(ctx)
    end

    test "example 26: a name that resolves to no record is refused alone", ctx do
      out = tool(ctx, "t", %{used: [to_string(@u), "#{ctx.slug}:bookmark/99999", to_string(@x)]})
      assert out =~ "Noted: ##{@u}, ##{@x} used."
      assert out =~ "#{ctx.slug}:bookmark/99999 (no bookmark 99999 of yours to open)"
      replay(ctx)

      r = record(ctx, "t")
      assert [%{"name" => name}] = r.refused
      assert name == "#{ctx.slug}:bookmark/99999"
      assert Enum.map(r.used, & &1.target) == [b(@u), b(@x)]
      assert_w(ctx, @u, @x, 0.10)
      citations_untouched(ctx)
    end

    test "a second call is refused, and a malformed argument is named back", ctx do
      assert tool(ctx, "t", %{used: []}) =~ "nothing in front of you was used"
      assert tool(ctx, "t", %{used: [to_string(@u)]}) =~ "given already"
      assert tool(ctx, "t-2", %{used: "2"}) =~ "used is \"2\""
      assert tool(ctx, "t-2", %{no_memory: "yes"}) =~ "no_memory is \"yes\""
      assert tool(ctx, "t-2", %{}) =~ "give used"
      assert tool(ctx, "t-2", %{no_memory: true}) =~ "called for no memory"
      citations_untouched(ctx)
    end

    test "a record of hers not in front of her is accepted: names are never checked against what was shown",
         ctx do
      returned(ctx, "t", reached(@u))
      assert tool(ctx, "t", %{used: [to_string(@u), "#{ctx.slug}:bookmark/#{@z}"]}) =~ "used"
      replay(ctx)
      assert_w(ctx, @u, @z, 0.10)
      citations_untouched(ctx)
    end
  end

  describe "the cutover refold (kumbukumbu#162)" do
    defp historical(ctx, turn, uses, number) do
      e = %Events.RetrievalRecorded{
        actor: ctx.brain,
        id: "#{ctx.id}-#{ctx.key}",
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: turn,
        ref: "old-#{number}",
        uses: Enum.map(uses, &Map.new(&1, fn {k, v} -> {to_string(k), v} end)),
        at: Clock.now()
      }

      meta = %{
        handler_name: @name,
        event_number: number,
        stream_id: "old",
        stream_version: number
      }

      :ok = EdgesRefold.handle(e, meta)
      Process.delete(:oneiroi_scope)
    end

    defp base(ctx), do: Notices.head() + 1_000_000 + ctx.head

    test "example 28: a historical list replays as used, path missing, D only, identity unresolved",
         ctx do
      n = base(ctx)
      historical(ctx, "old", reached(@x) ++ reached(@y), n)

      historical(
        ctx,
        "old",
        [use(b(@x), "used", "feedback"), use(b(@y), "used", "feedback")],
        n + 1
      )

      assert_w(ctx, @x, @y, 0.10)
      assert_w(ctx, @y, @x, 0.10)
      r = record(ctx, "old")
      assert r.provenance == "historical" and r.reading == "list"
      assert %{"kind" => "path_missing", "target" => b(@x)} in r.missing
      assert Enum.any?(r.missing, &(&1["kind"] == "turn_identity_unresolved"))
      assert %{historical: 1, unresolved_identity: 1} = Kumbukumbu.cutover_record(ctx.id)
      citations_untouched(ctx)
    end

    test "a historical recording's outputs are never read for citations", ctx do
      n = base(ctx)
      historical(ctx, "old", [use(b(@u), "used", "reply"), use(b(@x), "used", "reply")], n)
      assert edges(ctx) == %{}
      assert %{reading: "none", used: []} = record(ctx, "old")
    end

    test "example 29: run twice, the refold gives identical weights and records; a duplicate is skipped",
         ctx do
      returned(ctx, "t", seed(@s) ++ reached(@u) ++ random(@r))
      listed(ctx, "t", [@u, @r])
      # A second feedback for the same turn: recorded and skipped.
      listed(ctx, "t", [@u, @x])
      returned(ctx, "t-2", reached(@x))
      replied(ctx, "t-2", [@x, @y])
      replay(ctx)

      first = {edges(ctx), snapshot(ctx)}
      assert record(ctx, "t").duplicates == 1
      refute Map.has_key?(edges(ctx), {@u, @x})

      Scope.platform(fn ->
        t = EdgeTables.of(4)
        Repo.delete_all(from(x in t.edge, where: x.resident_id == type(^ctx.id, :binary_id)))
        Repo.delete_all(from(x in t.turn, where: x.resident_id == type(^ctx.id, :binary_id)))
        Repo.delete_all(from(p in "projection_versions", where: p.projection_name == @name))
      end)

      replay(ctx)
      assert {edges(ctx), snapshot(ctx)} == first
      citations_untouched(ctx)
    end

    test "the cutover record names each weight it set aside and could not reconstruct", ctx do
      Scope.platform(fn ->
        Repo.insert_all({EdgeTables.of(2).edge, Store.Edge}, [
          %{
            resident_id: ctx.id,
            from_number: @s,
            to_number: @x,
            w: 0.33,
            touched_at: Clock.now(),
            touched_count: 0
          },
          %{
            resident_id: ctx.id,
            from_number: @u,
            to_number: @r,
            w: 0.2,
            touched_at: Clock.now(),
            touched_count: 0
          }
        ])
      end)

      listed(ctx, "t", [@u, @r])
      replay(ctx)

      assert %{set_aside: 2, not_reconstructed: [%{from: @s, to: @x, w: 0.33}]} =
               Kumbukumbu.cutover_record(ctx.id)
    end
  end

  describe "readback (kumbukumbu#161)" do
    test "she reads what a turn used and learned; the witness reads it as he reads the turn",
         ctx do
      returned(ctx, "t", reached(@u) ++ random(@r))
      listed(ctx, "t", [@u, @r])
      configure(%{{:kumbukumbu, :edges_refold} => :on})
      replay(ctx)

      text =
        Tools.run("memory_use", Jason.encode!(%{turn: "t"}), %{
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: "t-read",
          started_at: Clock.now(),
          resident: ctx.brain
        })

      assert text =~ "Turn t: a list."
      assert text =~ "bookmark/#{@u} (list)"
      assert text =~ "##{@u} → ##{@r} co-use none → 0.100"
      assert text =~ "Waiting on turn identity"

      # The witness reads the same record, as he reads the turn.
      assert {:ok, %{reading: "list"}} =
               Kumbukumbu.turn_learning({:account, ctx.witness}, ctx.id, "t")

      assert {:error, %{kind: :kumbukumbu_no_learning}} =
               Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, "nope")
    end
  end

  describe "the setting (kumbukumbu#162)" do
    test "off by default: nothing subscribes; on or swapped it is a child; swapped moves the learned weights alone" do
      assert Oneiroi.Config.fetch!(:kumbukumbu, :edges_refold) == :off
      refute EdgesRefold in Kumbukumbu.children()

      configure(%{{:kumbukumbu, :edges_refold} => :on})
      assert EdgesRefold in Kumbukumbu.children()
      assert EdgeTables.read() == Map.take(EdgeTables.of(2), [:edge, :citation])

      configure(%{{:kumbukumbu, :edges_refold} => :swapped})

      assert EdgeTables.read() == %{
               edge: EdgeTables.of(4).edge,
               citation: EdgeTables.of(2).citation
             }

      configure(%{{:kumbukumbu, :edges_rebuild} => :swapped})

      assert EdgeTables.read() == %{
               edge: EdgeTables.of(4).edge,
               citation: EdgeTables.of(3).citation
             }
    end
  end

  defp snapshot(ctx) do
    Scope.platform(fn ->
      from(t in {EdgeTables.of(4).turn, Store.TurnLearning},
        where: t.resident_id == ^ctx.id,
        order_by: t.turn_ref
      )
      |> Repo.all()
      |> Enum.map(&Map.drop(Map.from_struct(&1), [:__meta__]))
    end)
  end
end
