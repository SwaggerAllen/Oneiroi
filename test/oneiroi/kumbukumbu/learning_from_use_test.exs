defmodule Oneiroi.Kumbukumbu.LearningFromUseTest do
  @moduledoc """
  Learning from use (kumbukumbu#156, #160, #161) and the cutover refold
  (kumbukumbu#162), against the acceptance examples of the frozen
  proposal (house/strut:doc/shared/lily/design/retrieval-tuning-behavior.md@364920c,
  §9), numbers as written, at the witness's starting values: r = 0.9,
  B = 0.10, D = 0.10, E = 0.05, A = 0.20, ε = 0.01.

  Each test names its example. A return is recorded as the index records
  it (kumbukumbu#159): `along/2` with the paths it came along, `near/1`
  by similarity with an empty path, and `reached/1` with no paths known,
  path missing. A turn has a citable identity (kumbukumbu#163) only once
  her conversation knows it (`spoken/2`); a turn it does not know is
  never given one.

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
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgeLearn
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRefold
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Kumbukumbu.Traversal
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
      Repo.insert_all({EdgeTables.of(2).citation, RetrievalStore.CitationEdge}, [
        %{resident_id: resident.id, source: "writing/x", from_number: @u, to_number: @r, w: 0.05}
      ])
    end)

    ctx = %{
      id: resident.id,
      key: key,
      actor: actor,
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

  # A return the index brought along recorded paths (kumbukumbu#159):
  # each path a list of hops `{from, to}`, a learned connection followed
  # out, an end a bookmark's number or a turn's citation.
  defp along(n, paths),
    do: [
      use(b(n), "considered", "index"),
      Map.put(
        use(b(n), "returned", "index"),
        :paths,
        Enum.map(paths, &Enum.map(&1, fn h -> hop(h) end))
      )
    ]

  # A return no connection brought: similar, its path empty.
  defp near(n),
    do: [use(b(n), "considered", "index"), Map.put(use(b(n), "returned", "index"), :paths, [])]

  defp hop({from, to}),
    do: %{"from" => hop_end(from), "to" => hop_end(to), "type" => "memory", "label" => "learned"}

  defp hop_end(n) when is_integer(n), do: b(n)
  defp hop_end(turn) when is_binary(turn), do: turn

  # A turn her conversation knows: captured, so it is citable.
  defp spoken(ctx, turn) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        turn,
        at,
        [%{role: :user, content: "turn #{turn}", sent_at: at, actor: ctx.actor}],
        ctx.brain
      )

    "transcript/#{ctx.key}/#{turn}"
  end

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
      Oneiroi.ToolCallFixture.execute("memory_feedback", Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: turn,
        started_at: Clock.now(),
        resident: ctx.brain
      })
      |> elem(0)

  test "positive 24: journal and bookmark co-use survives refold with both citation routes",
       ctx do
    turn = spoken(ctx, "garden")
    journal = "journal/2026-01-01/1"
    given(ctx, "garden", "list", [b(@u), journal])
    returned(ctx, "garden", [use(journal, "used", "reply")])
    replay(ctx)
    assert {"garden", journal, "both"} in cited(ctx)
    assert {"garden", b(@u), "list"} in cited(ctx)

    pairs =
      Scope.resident(ctx.id, fn ->
        Repo.all(from(e in RetrievalStore.RecordEdge, select: {e.source, e.destination}))
      end)

    assert Enum.sort(pairs) ==
             Enum.sort([{journal, b(@u)}, {b(@u), journal}, {turn, journal}, {journal, turn}])

    citations_untouched(ctx)
  end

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
      Repo.insert_all({EdgeTables.of(4).edge, RetrievalStore.LearnedEdge}, [
        %{resident_id: ctx.id, from_number: from, to_number: to, w: w, touched_at: Clock.now()}
      ])
    end)
  end

  defp edges(ctx) do
    Scope.platform(fn ->
      from(e in {EdgeTables.of(4).edge, RetrievalStore.LearnedEdge},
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
          from(c in {EdgeTables.of(2).citation, RetrievalStore.CitationEdge},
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
                from(s in {EdgeTables.of(g).source, RetrievalStore.EdgeSource},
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

  # The turn connections (kumbukumbu#158): `{number, ref, toward} => w`.
  defp turn_edges(ctx) do
    Scope.platform(fn ->
      from(e in {EdgeTables.of(4).turn_edge, RetrievalStore.TurnEdge},
        where: e.resident_id == ^ctx.id,
        select: {{e.number, e.turn_ref, e.toward}, e.w}
      )
      |> Repo.all()
      |> Map.new()
    end)
  end

  # The use-citations (kumbukumbu#157): `{ref, target, source}`, sorted.
  defp cited(ctx) do
    Scope.platform(fn ->
      from(c in {EdgeTables.of(4).use_citation, RetrievalStore.UseCitation},
        where: c.resident_id == ^ctx.id,
        order_by: [c.turn_ref, c.target],
        select: {c.turn_ref, c.target, c.source}
      )
      |> Repo.all()
    end)
  end

  defp put_turn(ctx, n, turn, toward, w) do
    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(4).turn_edge, RetrievalStore.TurnEdge}, [
        %{
          resident_id: ctx.id,
          number: n,
          session_key: ctx.key,
          turn_ref: turn,
          toward: toward,
          w: w,
          touched_at: Clock.now()
        }
      ])
    end)
  end

  @journal "journal/2020-02-01/5"

  test "positive 20 a read later cited has no invented return", c do
    spoken(c, "cite")
    returned(c, "cite", [use(@journal, "read", "journal_read")])
    returned(c, "cite", [use(@journal, "used", "reply")])
    replay(c)
    assert [{"cite", @journal, "text"}] == cited(c)

    assert [%{read: 1, used: 1, returned: 0, considered: 0}] =
             Kumbukumbu.retrieval({:resident, c.id}, target: @journal)
  end

  test "negative 20a empty feedback after an open teaches nothing", c do
    spoken(c, "read")
    returned(c, "read", [use(@journal, "read", "journal_read")])
    given(c, "read", "list", [])
    replay(c)
    assert [%{read: 1, used: 0}] = Kumbukumbu.retrieval({:resident, c.id}, target: @journal)
    assert cited(c) == []
    assert record(c, "read").changes == []
  end

  test "paragraph candidates, co-reading and placement alone teach nothing, unreturned feedback is still use",
       c do
    spoken(c, "paragraphs")
    put(c, @s, @x, 0.4)

    returned(c, "paragraphs", [
      Map.put(use(b(@x), "considered", "index"), :evidence, %{pairs: [%{paragraph: 1}]}),
      use(b(@x), "read", "bookmark_open"),
      use(b(@y), "read", "bookmark_open") | reached(@z)
    ])

    listed(c, "paragraphs", [])
    spoken(c, "named")
    returned(c, "named", [use(b(@x), "considered", "index")])
    listed(c, "named", [@x])
    replay(c)
    assert record(c, "paragraphs").changes == []
    assert [{"named", _, _}] = cited(c)
    refute Enum.any?(record(c, "named").changes, &(&1["step"] == "charge"))
  end

  test "positive 21 correcting a returned stance counts as use", c do
    spoken(c, "correct")

    returned(c, "correct", [
      Map.put(use("position/3", "returned", "index"), :paths, []),
      use("position/3", "used", "document_write")
    ])

    replay(c)
    assert [{"correct", "position/3", "text"}] == cited(c)
    assert Enum.map(record(c, "correct").changes, & &1["step"]) == ["turn", "turn"]
  end

  test "positive 22 flag and absence suppress unused charges while an empty list permits them",
       c do
    for {n, turn} <- [{@x, "flag"}, {@y, "absent"}, {@z, "empty"}] do
      put(c, @s, n, 0.4)
      spoken(c, turn)
      returned(c, turn, along(n, [[{@s, n}]]))
    end

    flagged(c, "flag")
    listed(c, "empty", [])
    replay(c)
    assert Enum.map(record(c, "empty").changes, & &1["step"]) == ["tick", "charge"]
    assert Enum.map(record(c, "flag").changes, & &1["step"]) == ["tick"]
    assert record(c, "absent").changes == []
    assert tool(c, "invalid", %{used: [1], no_memory: true}) =~ "Not done"
  end

  test "negative 23 one bad name preserves valid list and output evidence", c do
    spoken(c, "mixed")
    assert tool(c, "mixed", %{used: [1, 1, "bookmark/97531"]}) =~ "97531"
    replied(c, "mixed", [1, 1])
    replay(c)
    assert cited(c) == [{"mixed", "bookmark/1", "both"}]
    assert length(record(c, "mixed").refused) == 1
    assert [%{used: 1}] = Kumbukumbu.retrieval({:resident, c.id}, target: "bookmark/1")
  end

  test "positive 25 walked typed edges tick once before pay or charge", c do
    spoken(c, "walk")
    put_turn(c, @s, "unused", "turn", 0.3)

    for target <- [@journal, "position/8"] do
      Scope.resident(c.id, fn ->
        Repo.insert!(%RetrievalStore.RecordEdge{
          resident_id: c.id,
          source: b(@s),
          destination: target,
          w: 0.4,
          touched_at: Clock.now()
        })
      end)

      path = [hop({@s, target})]
      returned(c, "walk", [Map.put(use(target, "returned", "index"), :paths, [path, path])])
    end

    given(c, "walk", "list", [@journal])
    replay(c)
    changes = record(c, "walk").changes

    assert for(%{"from" => @s, "to" => @journal, "step" => s} <- changes, do: s) == [
             "tick",
             "bonus"
           ]

    assert for(%{"from" => @s, "to" => "position/8", "step" => s} <- changes, do: s) == [
             "tick",
             "charge"
           ]

    assert turn_edges(c)[{@s, "unused", "turn"}] == 0.3
  end

  test "negative 26 missing path and identity are explicit and neutral", c do
    returned(c, "missing", [use(@journal, "returned", "index")])
    given(c, "missing", "list", [@journal])
    replay(c)
    row = record(c, "missing")

    assert Enum.sort(Enum.map(row.missing, & &1["kind"])) == [
             "path_missing",
             "turn_identity_unresolved"
           ]

    assert row.changes == []
    assert cited(c) == []
  end

  test "positive 28 journal provenance and deltas agree for both parties", c do
    spoken(c, "view")
    given(c, "view", "list", [@journal, b(@s)])
    replay(c)
    row = record(c, "view")
    assert {:ok, ^row} = Kumbukumbu.turn_learning({:account, c.witness}, c.id, "view")
    assert %{target: @journal, source: "list"} in row.cited

    assert Enum.any?(
             row.changes,
             &match?(%{"from" => @journal, "before" => nil, "after" => 0.1}, &1)
           )

    citations_untouched(c)
  end

  test "negative 35 disabled learning stamps no effects for later refolds", c do
    event = %Events.RetrievalRecorded{
      learning: false,
      at: Clock.now(),
      actor: c.brain,
      resident_id: c.id,
      turn_ref: "off",
      uses: [use(@journal, "used", "reply")],
      outputs: [@journal]
    }

    assert :ok = EdgeLearn.retrieval(Repo, event, EdgeTables.of(4))
    assert cited(c) == []
    assert edges(c) == %{}
    citations_untouched(c)
  end

  test "positive 45a lexical read remains an unused reach", c do
    spoken(c, "reach")

    returned(c, "reach", [
      Map.put(use(@journal, "returned", "index"), :paths, []),
      use(@journal, "read", "journal_read")
    ])

    given(c, "reach", "list", [])
    replay(c)

    assert %{returned: %{@journal => "similar"}, reading: "none", changes: []} =
             record(c, "reach")

    assert [%{returned: 1, read: 1, used: 0}] =
             Kumbukumbu.retrieval({:account, c.witness}, target: @journal)
  end

  # ---- examples ----

  describe "the three readings (kumbukumbu#156)" do
    # Example 5, the readings' part: the numbers wait on the tick.
    test "example 5: an empty list, no call and the flag are three readings on the record", ctx do
      for turn <- ~w(t-empty t-flag t-none),
          do: returned(ctx, turn, seed(@s) ++ reached(@x))

      listed(ctx, "t-empty", [])
      flagged(ctx, "t-flag")
      replay(ctx)

      assert record(ctx, "t-empty").reading == "none"
      assert record(ctx, "t-flag").reading == "flag"
      assert record(ctx, "t-none").reading == "no_call"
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
    test "example 4: no learning record: no weight, charge or opportunity change, except co-use D from citations in her own outputs (#156); a bookkeeping row reading 'no_call' may be written",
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
        assert %{reading: "no_call", used: [], refused: [], changes: []} = r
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
      assert %{reading: "no_call", changes: []} = record(ctx, "t")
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

      assert Enum.sort(Enum.map(r.changes, &{&1["from"], &1["to"]})) ==
               Enum.sort([{@u, @r}, {@r, @u}])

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
      assert %{reading: "no_call", used: [%{source: "text"}]} = record(ctx, "t-2")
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
        assert r.reading == "no_call"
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
      assert tool(ctx, "t-2", %{used: [%{}]}) =~ "used[1]"
      assert tool(ctx, "t-2", %{no_memory: "yes"}) =~ "no_memory"
      assert tool(ctx, "t-2", %{}) =~ "at least one of used and no_memory"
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

  describe "walked paths: the tick, the bonus and the charge (kumbukumbu#159, #160)" do
    test "example 1: tick before bonus", ctx do
      put(ctx, @s, @u, 0.50)
      returned(ctx, "t", seed(@s) ++ along(@u, [[{@s, @u}]]))
      listed(ctx, "t", [@u])
      replay(ctx)

      # Tick 0.45, then B: 0.45 + 0.1·0.55. Bonus first would be 0.495.
      assert_w(ctx, @s, @u, 0.505)

      assert ["tick", "bonus"] ==
               for(c <- record(ctx, "t").changes, c["from"] == @s, c["to"] == @u, do: c["step"])

      citations_untouched(ctx)
    end

    test "example 2: tick before E", ctx do
      put(ctx, @s, @x, 0.50)
      returned(ctx, "t", seed(@s) ++ along(@x, [[{@s, @x}]]))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert_w(ctx, @s, @x, 0.3775)
      citations_untouched(ctx)
    end

    test "examples 3, 4 and 5: an empty list, the flag and no call, three readings and three weights",
         ctx do
      for {turn, from} <- [{"t-empty", @s}, {"t-flag", @x}, {"t-none", @y}] do
        put(ctx, from, @z, 0.50)
        returned(ctx, turn, seed(from) ++ along(@z, [[{from, @z}]]))
      end

      listed(ctx, "t-empty", [])
      flagged(ctx, "t-flag")
      replay(ctx)

      assert_w(ctx, @s, @z, 0.3775)
      # The flag suppresses E only: ticked, never charged; no use-citation
      # and no turn connection.
      assert_w(ctx, @x, @z, 0.45)
      # No call: nothing ticked or charged.
      assert_w(ctx, @y, @z, 0.50)
      assert record(ctx, "t-none").changes == []
      assert cited(ctx) == [] and turn_edges(ctx) == %{}
      citations_untouched(ctx)
    end

    test "example 7: what the search read and did not return along is not walked", ctx do
      put(ctx, @v, @y, 0.40)
      put(ctx, @s, @y, 0.30)
      returned(ctx, "t", seed(@s) ++ along(@y, [[{@s, @y}]]))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert_w(ctx, @v, @y, 0.40)
      citations_untouched(ctx)
    end

    test "example 8: a negative edge on a walked path decays toward zero", ctx do
      variants = [
        {"t-used", @s, &listed(ctx, &1, [@x])},
        {"t-unused", @u, &listed(ctx, &1, [@m])},
        {"t-flag", @c, &flagged(ctx, &1)}
      ]

      for {turn, from, give} <- variants do
        put(ctx, from, @x, -0.40)
        returned(ctx, turn, seed(from) ++ along(@x, [[{from, @x}]]))
        give.(turn)
      end

      replay(ctx)
      assert_w(ctx, @s, @x, -0.224)
      assert_w(ctx, @u, @x, -0.392)
      assert_w(ctx, @c, @x, -0.36)
      citations_untouched(ctx)
    end

    test "example 15: walking through a turn is co-use, and it decays; paid when what it reached is used",
         ctx do
      earlier = spoken(ctx, "t-1")
      returned(ctx, "t-1", reached(@u) ++ reached(@y))
      listed(ctx, "t-1", [@u, @y])

      for {turn, list} <- [{"t-2", [@u]}, {"t-3", [@u, @y]}] do
        returned(ctx, turn, seed(@u) ++ along(@y, [[{@u, earlier}, {earlier, @y}]]))
        listed(ctx, turn, list)
      end

      replay(ctx)

      # A at 0.20; t-2 ticks both to 0.18 and charges both (nothing used was
      # reached through them): 0.18 − 0.05·1.18 = 0.121; t-3 ticks to
      # 0.1089 and pays: 0.1089 + 0.1·0.8911 = 0.19801.
      e = turn_edges(ctx)
      assert_in_delta e[{@u, "t-1", "turn"}], 0.19801, 1.0e-9
      assert_in_delta e[{@y, "t-1", "record"}], 0.19801, 1.0e-9
      # The turn's use-citation of Y is unchanged.
      assert {"t-1", b(@y), "list"} in cited(ctx)
      citations_untouched(ctx)
    end

    test "example 18: one tick per edge per turn, however many paths cross it", ctx do
      put(ctx, @s, @u, 0.50)
      put(ctx, @u, @v, 0.30)

      returned(
        ctx,
        "t",
        seed(@s) ++ along(@u, [[{@s, @u}]]) ++ along(@v, [[{@s, @u}, {@u, @v}]])
      )

      listed(ctx, "t", [@u, @v])
      replay(ctx)

      assert_w(ctx, @s, @u, 0.505)

      assert ["tick", "bonus"] ==
               for(c <- record(ctx, "t").changes, c["from"] == @s, c["to"] == @u, do: c["step"])

      citations_untouched(ctx)
    end

    test "example 20: paid through an unused middle", ctx do
      put(ctx, @s, @x, 0.50)
      put(ctx, @x, @y, 0.30)
      t = spoken(ctx, "t")

      returned(
        ctx,
        "t",
        seed(@s) ++ along(@x, [[{@s, @x}]]) ++ along(@y, [[{@s, @x}, {@x, @y}]])
      )

      listed(ctx, "t", [@y])
      replay(ctx)

      assert_w(ctx, @s, @x, 0.505)
      assert_w(ctx, @x, @y, 0.343)
      # X gets no turn connection and no citation.
      refute Map.has_key?(turn_edges(ctx), {@x, "t", "turn"})
      assert cited(ctx) == [{"t", b(@y), "list"}]
      assert t =~ "/t"
      citations_untouched(ctx)
    end

    test "example 21: mixed, walked and unwalked in one turn", ctx do
      put(ctx, @s, @u, 0.50)
      put(ctx, @u, @v, 0.30)
      put(ctx, @v, @u, 0.30)
      put(ctx, @s, @y, 0.20)
      spoken(ctx, "t")
      returned(ctx, "t", seed(@s) ++ along(@u, [[{@s, @u}]]) ++ near(@v))
      listed(ctx, "t", [@u, @v])
      replay(ctx)

      assert_w(ctx, @s, @u, 0.505)
      assert_w(ctx, @u, @v, 0.37)
      assert_w(ctx, @v, @u, 0.37)
      assert_w(ctx, @s, @y, 0.20)

      assert turn_edges(ctx) == %{
               {@u, "t", "turn"} => 0.2,
               {@u, "t", "record"} => 0.2,
               {@v, "t", "turn"} => 0.2,
               {@v, "t", "record"} => 0.2
             }

      assert record(ctx, "t").returned[b(@v)] == "similar"
      citations_untouched(ctx)
    end

    test "example 22: branched, the shared prefix ticked and paid once, each branch judged by what it reached",
         ctx do
      put(ctx, @s, @x, 0.50)
      put(ctx, @x, @y, 0.30)
      put(ctx, @x, @z, 0.30)

      returned(
        ctx,
        "t",
        seed(@s) ++
          along(@x, [[{@s, @x}]]) ++
          along(@y, [[{@s, @x}, {@x, @y}]]) ++
          along(@z, [[{@s, @x}, {@x, @z}], [{@s, @x}, {@x, @z}]])
      )

      listed(ctx, "t", [@y])
      replay(ctx)

      assert_w(ctx, @s, @x, 0.505)
      assert_w(ctx, @x, @y, 0.343)
      assert_w(ctx, @x, @z, 0.2065)
      citations_untouched(ctx)
    end

    test "example 23: no correction exemption, with the walked route's numbers", ctx do
      for {turn, from} <- [{"t-a", @s}, {"t-b", @x}, {"t-f", @y}] do
        put(ctx, from, @c, 0.40)
        returned(ctx, turn, seed(from) ++ along(@c, [[{from, @c}]]))
      end

      listed(ctx, "t-a", [@c, @u])
      listed(ctx, "t-b", [@u])
      flagged(ctx, "t-f")
      replay(ctx)

      assert_w(ctx, @s, @c, 0.424)
      assert_w(ctx, @x, @c, 0.292)
      assert_w(ctx, @y, @c, 0.36)
      citations_untouched(ctx)
    end

    test "example 24: used to correct it is use, cited, with its turn connections", ctx do
      put(ctx, @s, @m, 0.50)
      spoken(ctx, "t")
      returned(ctx, "t", seed(@s) ++ along(@m, [[{@s, @m}]]) ++ near(@u))
      listed(ctx, "t", [@m, @u])
      replay(ctx)

      assert_w(ctx, @s, @m, 0.505)
      assert_w(ctx, @m, @u, 0.10)
      assert {"t", b(@m), "list"} in cited(ctx)
      assert turn_edges(ctx)[{@m, "t", "turn"}] == 0.2
      assert turn_edges(ctx)[{@m, "t", "record"}] == 0.2
      citations_untouched(ctx)
    end

    test "example 25: a text citation is cited and taught; with no call, B and the tick on its path alone",
         ctx do
      put(ctx, @s, @x, 0.50)
      put(ctx, @s, @y, 0.50)
      spoken(ctx, "t")
      returned(ctx, "t", seed(@s) ++ near(@u))
      listed(ctx, "t", [@u])
      replied(ctx, "t", [@cited])

      # No call: her reply cites X, which came along S→X; Y came along S→Y
      # and is not cited.
      spoken(ctx, "t-2")
      returned(ctx, "t-2", seed(@s) ++ along(@x, [[{@s, @x}]]) ++ along(@y, [[{@s, @y}]]))
      replied(ctx, "t-2", [@x, @cited])
      replay(ctx)

      assert {"t", b(@cited), "text"} in cited(ctx)
      assert {"t", b(@u), "list"} in cited(ctx)
      assert turn_edges(ctx)[{@cited, "t", "turn"}] == 0.2
      # The supported path ticks and pays; no other route ticks; nothing
      # is charged.
      assert_w(ctx, @s, @x, 0.505)
      assert_w(ctx, @s, @y, 0.50)
      assert {"t-2", b(@x), "text"} in cited(ctx)
      refute Enum.any?(record(ctx, "t-2").changes, &(&1["step"] == "charge"))
      citations_untouched(ctx)
    end

    test "example 27: path missing and an empty path are named apart", ctx do
      put(ctx, @s, @x, 0.50)
      returned(ctx, "t", seed(@s) ++ reached(@x) ++ near(@y))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert_w(ctx, @s, @x, 0.50)
      r = record(ctx, "t")
      assert r.returned[b(@x)] == "reached" and r.returned[b(@y)] == "similar"
      assert %{"kind" => "path_missing", "target" => b(@x)} in r.missing
      refute Enum.any?(r.missing, &(&1["target"] == b(@y)))
      citations_untouched(ctx)
    end

    test "a later recording of the turn folds it again in the decision's order", ctx do
      # The list first, co-use D on U↔V at once; the index after, which
      # walked U→V: tick, then B, then D, from where the turn began.
      put(ctx, @u, @v, 0.30)
      listed(ctx, "t", [@u, @v])
      returned(ctx, "t", seed(@u) ++ along(@v, [[{@u, @v}]]))
      replay(ctx)

      # 0.30 → 0.27 → 0.27 + 0.1·0.73 = 0.343 → 0.343 + 0.1·0.657 = 0.4087.
      assert_w(ctx, @u, @v, 0.4087)

      assert ["tick", "bonus", "co-use"] ==
               for(c <- record(ctx, "t").changes, c["from"] == @u, c["to"] == @v, do: c["step"])
    end
  end

  describe "use is citation (kumbukumbu#157, #158)" do
    test "example 11: random co-use creates an association and the turn connections, never a route",
         ctx do
      spoken(ctx, "t")
      returned(ctx, "t", seed(@s) ++ near(@u) ++ random(@r))
      listed(ctx, "t", [@u, @r])
      replay(ctx)

      assert_w(ctx, @u, @r, 0.10)
      assert_w(ctx, @r, @u, 0.10)

      assert turn_edges(ctx) == %{
               {@u, "t", "turn"} => 0.2,
               {@u, "t", "record"} => 0.2,
               {@r, "t", "turn"} => 0.2,
               {@r, "t", "record"} => 0.2
             }

      r = record(ctx, "t")
      assert r.returned[b(@r)] == "random"
      refute Map.has_key?(r.paths, b(@r))
      refute Enum.any?(r.missing, &(&1["kind"] == "turn_identity_unresolved"))
      citations_untouched(ctx)
    end

    test "example 12: use is citation, and survives its weight", ctx do
      t = spoken(ctx, "t")
      returned(ctx, "t", near(@u) ++ near(@r))
      listed(ctx, "t", [@u, @r])

      # Later walks charge T→R until the floor deletes it.
      for i <- 1..40 do
        turn = "later-#{i}"
        returned(ctx, turn, seed(@u) ++ along(@r, [[{t, @r}]]))
        listed(ctx, turn, [@m])
      end

      replay(ctx)
      refute Map.has_key?(turn_edges(ctx), {@r, "t", "record"})
      assert {"t", b(@r), "list"} in cited(ctx)

      {:ok, %{view: view}} =
        Traversal.run(
          ctx.id,
          "#{ctx.slug}:#{t} | {citation=all, memory=off} #{ctx.slug}:bookmark/*",
          %{session_key: nil, turn_ref: nil, actor: ctx.brain, record: false}
        )

      items = view.hops |> List.last() |> Map.fetch!(:items) |> Enum.map(& &1.citation)
      assert items == ["#{ctx.slug}:bookmark/#{@u}", "#{ctx.slug}:bookmark/#{@r}"]
    end

    test "example 13: a stretch of turns traces what each used, and nothing unused", ctx do
      spoken(ctx, "t-1")
      spoken(ctx, "t-2")
      returned(ctx, "t-1", near(@u) ++ near(@x))
      listed(ctx, "t-1", [@u])
      returned(ctx, "t-2", near(@v) ++ near(@y))
      listed(ctx, "t-2", [@v])
      replay(ctx)

      {:ok, %{view: view}} =
        Traversal.run(
          ctx.id,
          "#{ctx.slug}:transcript/#{ctx.key}/* | {citation=all, memory=off} #{ctx.slug}:bookmark/*",
          %{session_key: nil, turn_ref: nil, actor: ctx.brain, record: false}
        )

      items = view.hops |> List.last() |> Map.fetch!(:items) |> Enum.map(& &1.citation)

      assert Enum.sort(items) ==
               Enum.sort(["#{ctx.slug}:bookmark/#{@u}", "#{ctx.slug}:bookmark/#{@v}"])
    end

    test "example 19: used without being returned is cited, with its turn connections and co-use",
         ctx do
      spoken(ctx, "t")
      returned(ctx, "t", seed(@s) ++ near(@x))
      listed(ctx, "t", [@u, @x])
      replay(ctx)

      assert {"t", b(@u), "list"} in cited(ctx)
      assert turn_edges(ctx)[{@u, "t", "turn"}] == 0.2
      assert_w(ctx, @u, @x, 0.10)
      citations_untouched(ctx)
    end

    test "a pin is cited and learns nothing", ctx do
      spoken(ctx, "t")
      returned(ctx, "t", near(@u))
      listed(ctx, "t", [@u, @pin])
      replay(ctx)

      assert {"t", b(@pin), "list"} in cited(ctx)
      refute Map.has_key?(turn_edges(ctx), {@pin, "t", "turn"})
      assert edges(ctx) == %{}
    end

    test "a turn her conversation does not know gets no citation and no turn connection, and says so",
         ctx do
      returned(ctx, "never-spoken", near(@u))
      listed(ctx, "never-spoken", [@u])
      replay(ctx)

      assert cited(ctx) == [] and turn_edges(ctx) == %{}

      assert Enum.any?(
               record(ctx, "never-spoken").missing,
               &(&1["kind"] == "turn_identity_unresolved")
             )
    end

    test "her readback names what the turn cited", ctx do
      spoken(ctx, "t")
      returned(ctx, "t", near(@u))
      listed(ctx, "t", [@u])
      replay(ctx)

      assert {:ok, %{cited: [%{target: target, source: "list"}]}} =
               Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, "t")

      assert target == b(@u)

      text =
        Tools.run("memory_use", Jason.encode!(%{turn: "t"}), %{
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: "t-read",
          started_at: Clock.now(),
          resident: ctx.brain
        })

      assert text =~ "Cited: bookmark/#{@u} (list)."
      assert text =~ "##{@u} → transcript/#{ctx.key}/t turn none → 0.200"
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

    test "positive 41 legacy numeric feedback upcasts once and opens never teach", c do
      n = base(c)
      historical(c, "old", [use(5, "used", "feedback"), use("bookmark/5", "used", "feedback")], n)
      assert [%{target: "bookmark/5"}] = record(c, "old").used

      opens =
        for via <- ~w(bookmark_open library_read source_read repo_read),
            do: use("bookmark/1", "used", via)

      historical(c, "opened", opens, n + 1)
      assert record(c, "opened").used == []
      assert cited(c) == []
      assert edges(c) == %{}
    end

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

    test "example 28: a historical turn her transcript holds is cited and gets its turn connections",
         ctx do
      n = base(ctx)
      spoken(ctx, "old-spoken")
      historical(ctx, "old-spoken", reached(@x) ++ reached(@y), n)

      historical(
        ctx,
        "old-spoken",
        [use(b(@x), "used", "feedback"), use(b(@y), "used", "feedback")],
        n + 1
      )

      assert_w(ctx, @x, @y, 0.10)
      assert {"old-spoken", b(@x), "list"} in cited(ctx)
      assert turn_edges(ctx)[{@y, "old-spoken", "record"}] == 0.2
      r = record(ctx, "old-spoken")
      assert r.identity == "transcript/#{ctx.key}/old-spoken"
      refute Enum.any?(r.missing, &(&1["kind"] == "turn_identity_unresolved"))
    end

    test "a historical recording's outputs are never read for citations", ctx do
      n = base(ctx)
      historical(ctx, "old", [use(b(@u), "used", "reply"), use(b(@x), "used", "reply")], n)
      assert edges(ctx) == %{}
      assert %{reading: "no_call", used: []} = record(ctx, "old")
    end

    test "example 29: run twice, the refold gives identical weights and records; a duplicate is skipped",
         ctx do
      put(ctx, @s, @u, 0.50)
      spoken(ctx, "t")
      returned(ctx, "t", seed(@s) ++ along(@u, [[{@s, @u}]]) ++ random(@r))
      listed(ctx, "t", [@u, @r])
      # A second feedback for the same turn: recorded and skipped.
      listed(ctx, "t", [@u, @x])
      returned(ctx, "t-2", reached(@x))
      replied(ctx, "t-2", [@x, @y])
      replay(ctx)

      first = {edges(ctx), snapshot(ctx), turn_edges(ctx), cited(ctx)}
      assert turn_edges(ctx) != %{} and cited(ctx) != []
      assert record(ctx, "t").duplicates == 1
      refute Map.has_key?(edges(ctx), {@u, @x})

      Scope.platform(fn ->
        t = EdgeTables.of(4)
        Repo.delete_all(from(x in t.edge, where: x.resident_id == type(^ctx.id, :binary_id)))
        Repo.delete_all(from(x in t.turn, where: x.resident_id == type(^ctx.id, :binary_id)))

        Repo.delete_all(from(x in t.turn_edge, where: x.resident_id == type(^ctx.id, :binary_id)))

        Repo.delete_all(
          from(x in t.use_citation, where: x.resident_id == type(^ctx.id, :binary_id))
        )

        Repo.delete_all(from(p in "projection_versions", where: p.projection_name == @name))
      end)

      # The learned weight the turn began from, as it stood.
      put(ctx, @s, @u, 0.50)
      replay(ctx)
      assert {edges(ctx), snapshot(ctx), turn_edges(ctx), cited(ctx)} == first
      citations_untouched(ctx)
    end

    test "the cutover record names each weight it set aside and could not reconstruct", ctx do
      Scope.platform(fn ->
        Repo.insert_all({EdgeTables.of(2).edge, RetrievalStore.Edge}, [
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
      from(t in {EdgeTables.of(4).turn, RetrievalStore.TurnLearning},
        where: t.resident_id == ^ctx.id,
        order_by: t.turn_ref
      )
      |> Repo.all()
      |> Enum.map(&Map.drop(Map.from_struct(&1), [:__meta__]))
    end)
  end
end
