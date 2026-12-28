defmodule Oneiroi.Kumbukumbu.SplatStoreTest do
  @moduledoc """
  Default context's splat over her real records (kumbukumbu/retrieval#11
  to #14, kumbukumbu/edges#2, kumbukumbu/edges#3 for default context,
  kumbukumbu/traversal#6): the acceptance examples of
  kumbukumbu/retrieval#16 that need the store and a turn.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.{Conversations, Readback, Traversal}
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRefold
  alias Oneiroi.Kumbukumbu.Events.RetrievalRecorded
  alias Oneiroi.Kumbukumbu.MemoryStore.TraversalRun
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: id) end)

    for ref <- ~w(t1 t2 t3 t4), do: capture(id, key, ref, "the words of #{ref}", brain)

    configure(%{
      {:kumbukumbu, :explore_lines} => 0,
      {:kumbukumbu, :madeleine_distance_percent} => 0
    })

    {:ok,
     id: id, key: key, actor: actor, brain: brain, slug: Traversal.slug(id), account: witness.id}
  end

  defp capture(id, key, ref, text, brain, opts \\ []) do
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        ref,
        at,
        [%{role: :assistant, content: text, sent_at: at, actor: brain}],
        brain,
        opts
      )
  end

  defp bookmark(ctx, key, ref, line) do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: key, anchor_ref: ref, line: line, summary: line, turns_back: 1},
        ctx.brain
      )

    n
  end

  defp learned(ctx, from, to, w) do
    Scope.resident(ctx.id, fn ->
      Repo.insert!(
        %RetrievalStore.Edge{
          resident_id: ctx.id,
          from_number: from,
          to_number: to,
          w: w,
          touched_at: Clock.now(),
          touched_count: 0
        },
        on_conflict: {:replace, [:w]},
        conflict_target: [:resident_id, :from_number, :to_number]
      )
    end)
  end

  defp b(ctx, n), do: "#{ctx.slug}:bookmark/#{n}"

  defp turn!(ctx, words) do
    Fake.reply("Yes.", for: ctx.id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(ctx.id, ctx.key, words, ctx.actor)
    {:ok, sections} = Conversations.context_of({:resident, ctx.id}, ref)
    {ref, sections}
  end

  defp index(sections), do: Enum.find(sections, &(&1.label == "index"))

  defp runs(ctx, ref) do
    Scope.resident(ctx.id, fn ->
      Repo.all(from(r in TraversalRun, where: r.turn_ref == ^ref, order_by: r.number))
    end)
  end

  defp uses(ctx, ref) do
    Scope.resident(ctx.id, fn ->
      Repo.all(
        from(u in RetrievalStore.RetrievalUse,
          where: u.turn_ref == ^ref,
          select: {u.stage, u.via, u.target}
        )
      )
    end)
  end

  defp recorded(ctx, ref) do
    id = ctx.id

    Oneiroi.EventStore.stream_all_forward()
    |> Enum.map(&Upcaster.upcast(&1.data, %{}))
    |> Enum.filter(&match?(%RetrievalRecorded{turn_ref: ^ref, resident_id: ^id}, &1))
  end

  defp anchor(ctx, n), do: %{citation: b(ctx, n), why: "similar", similarity: 0.7, paragraph: 1}

  defp placed(result), do: Enum.map(result.placed, & &1.citation)

  test "examples 1, 2, 24 and 25: one recall part, the citation arriving with its route, recorded, read back whole and projected",
       ctx do
    target = bookmark(ctx, ctx.key, "t2", "quiet orchard by the far wall")
    line = "A black heron crossed the water. See #{b(ctx, target)}"
    source = bookmark(ctx, ctx.key, "t3", line)
    learned(ctx, source, target, -0.8)

    {ref, sections} = turn!(ctx, "A black heron crossed the water.")
    labels = Enum.map(sections, & &1.label)
    refute "cited_memories" in labels
    assert %{text: text} = index(sections)
    assert text =~ "bookmark #{b(ctx, source)}"
    assert text =~ "— similar "
    assert text =~ "Reached from them:\n##{target} "
    assert text =~ "— from ##{source} by cites"

    # One return of the turn's retrieval, with its recorded path
    # (kumbukumbu#159), and the run on the turn (kumbukumbu/traversal#6).
    assert {"returned", "index", "bookmark/#{target}"} in uses(ctx, ref)
    assert [%{paths: paths}] = recorded(ctx, ref)
    assert [[hop]] = paths["bookmark/#{target}"] || paths[:"bookmark/#{target}"]
    hop = Map.new(hop, fn {k, v} -> {to_string(k), v} end)
    assert hop["type"] == "citation" and hop["label"] == "cites"

    assert [run] = runs(ctx, ref)
    assert run.origin == "default_context"
    her = Traversal.her_view(run)
    assert her.whose == "platform"
    assert [%{citation: a, why: "similar", similarity: s}] = her.start
    assert a == b(ctx, source) and is_number(s)
    assert [%{items: [%{citation: c, route: %{steps: [%{label: "cites"}]}}]}] = her.hops
    assert c == b(ctx, target)

    before = runs(ctx, ref)
    assert [witness] = Readback.witness_runs(ctx.account, ctx.id, ref)
    assert [%{items: [%{citation: ^c}]}] = witness.hops
    assert runs(ctx, ref) == before
  end

  test "examples 8 and 28: another domain's record is no waypoint, line, route or count", ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
    capture(ctx.id, ctx.key, "common-source", "the source before the duet", ctx.brain)
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "duet-target", nil, "duet", ctx.actor)
    capture(ctx.id, ctx.key, "duet-target", "the target during the duet", ctx.brain)

    beyond = bookmark(ctx, ctx.key, "t1", "beyond the duet")
    target = bookmark(ctx, ctx.key, "duet-target", "our duet cites #{b(ctx, beyond)}")
    source = bookmark(ctx, ctx.key, "common-source", "Common source cites #{b(ctx, target)}")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "back-to-common", nil, nil, ctx.actor)

    result = Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, source)])
    assert result.placed == []
    refute inspect(result.record) =~ b(ctx, target)
    refute inspect(result.record) =~ b(ctx, beyond)
    assert result.text == "Nothing was reached past the anchors."

    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "back-to-duet", nil, "duet", ctx.actor)

    assert placed(Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, source)])) == [
             b(ctx, target)
           ]
  end

  test "example 34: a sealed record is absent: no line, no route, no count", ctx do
    {:ok, target} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: "future", anchor_at: Clock.now(), line: "The words"},
        ctx.brain
      )

    source = bookmark(ctx, ctx.key, "t3", "Cites #{b(ctx, target)}")

    assert placed(Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, source)])) == [
             b(ctx, target)
           ]

    capture(ctx.id, ctx.key, "future", "a sealed answer", ctx.brain,
      sealed: ["resident:#{ctx.id}"]
    )

    result = Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, source)])
    assert result.placed == []
    refute inspect(result.record) =~ b(ctx, target)
  end

  test "example 13: the same memory, rights and settings give the same room in the same order",
       ctx do
    a = bookmark(ctx, ctx.key, "t1", "one")
    xs = for n <- 1..5, do: bookmark(ctx, ctx.key, "t2", "reached #{n}")
    for {x, i} <- Enum.with_index(xs), do: learned(ctx, a, x, 0.2 + i / 10)
    one = Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, a)])
    two = Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, a)])
    assert one.text == two.text
    assert placed(one) == placed(two)
    assert length(one.placed) == 3
  end

  test "examples 15 and 17: the walked learned connection is the turn's recorded path; a cut one is not",
       ctx do
    anchor = bookmark(ctx, ctx.key, "t1", "A black heron crossed the water.")
    reached = bookmark(ctx, ctx.key, "t2", "the far orchard")
    learned(ctx, anchor, reached, 0.7)

    {ref, sections} = turn!(ctx, "A black heron crossed the water.")
    # Reached, never an anchor: a learned connection scores no anchor
    # (kumbukumbu/retrieval#12); the splat follows it out of one.
    [anchors, reached_room] = String.split(index(sections).text, "Reached from them:")
    refute anchors =~ "bookmark/#{reached} "
    assert reached_room =~ "##{reached} "
    assert [%{paths: paths}] = recorded(ctx, ref)
    [[hop]] = paths["bookmark/#{reached}"] || paths[:"bookmark/#{reached}"]
    hop = Map.new(hop, fn {k, v} -> {to_string(k), v} end)
    assert {hop["type"], hop["label"], hop["from"]} == {"memory", "learned", "bookmark/#{anchor}"}

    # Her list leaves it out: the learner ticks and charges that
    # connection, and nothing else (kumbukumbu#160, kumbukumbu/edges#3).
    steps =
      Learning.steps(%{
        returned: %{"bookmark/#{anchor}" => "similar", "bookmark/#{reached}" => "reached"},
        paths: %{"bookmark/#{reached}" => [[Map.new(hop, fn {k, v} -> {k, v} end)]]},
        indexed: true,
        reading: "list",
        used: [],
        text: [],
        identity: nil
      })

    assert steps == %{"bookmark/#{anchor}>bookmark/#{reached}" => ["tick", "charge"]}
  end

  test "example 36: a record cited in the words anchors with no vector, and the splat spreads from it",
       ctx do
    target = bookmark(ctx, ctx.key, "t2", "the far orchard")
    cited = bookmark(ctx, ctx.key, "t1", "cites #{b(ctx, target)}")
    Fake.embed_fail(:transport)
    {_ref, sections} = turn!(ctx, "Thinking of #{b(ctx, cited)} today.")
    text = index(sections).text
    assert text =~ "bookmark #{b(ctx, cited)}"
    assert text =~ "— cited in this turn"
    assert text =~ "##{target} "
  end

  # The refold fed as its subscription would feed it (kumbukumbu#162):
  # every event since `head`, upcast, through its handler.
  defp replay(head) do
    (head + 1)
    |> Oneiroi.EventStore.stream_all_forward()
    |> Enum.each(fn r ->
      meta = %{
        handler_name: "kumbukumbu_edges_4",
        event_number: r.event_number,
        stream_id: r.stream_uuid,
        stream_version: r.stream_version
      }

      :ok = EdgesRefold.handle(Upcaster.upcast(r.data, meta), meta)
    end)

    Process.delete(:oneiroi_scope)
  end

  # A learned connection in the table the learner writes and, swapped
  # in, the graph reads (kumbukumbu#162).
  defp learned4(ctx, from, to, w) do
    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(4).edge, RetrievalStore.LearnedEdge}, [
        %{resident_id: ctx.id, from_number: from, to_number: to, w: w, touched_at: Clock.now()}
      ])
    end)
  end

  defp feedback(ctx, ref, args),
    do:
      Oneiroi.ToolCallFixture.execute("memory_feedback", Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: ref,
        started_at: Clock.now(),
        resident: ctx.brain
      })

  defp change(ctx, ref, from, to) do
    {:ok, record} = Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, ref)
    for c <- record.changes, c["from"] == from, c["to"] == to, do: c
  end

  test "example 23: feedback took effect: the learning record shows the connection before and after, and the next splat's record shows the new rating",
       ctx do
    configure(%{
      {:kumbukumbu, :edges_refold} => :swapped,
      {:kumbukumbu, :edges_rebuild_pace_ms} => 0
    })

    head = Notices.head()
    anchor = bookmark(ctx, ctx.key, "t1", "A black heron crossed the water.")
    far = bookmark(ctx, ctx.key, "t2", "the far orchard")
    other = bookmark(ctx, ctx.key, "t3", "a page she did use")
    learned4(ctx, anchor, far, 0.7)

    {ref, sections} = turn!(ctx, "A black heron crossed the water.")
    assert index(sections).text =~ "##{far} "
    assert index(sections).text =~ "learned 0.70"

    # Her list leaves #far out.
    _ = feedback(ctx, ref, %{used: [to_string(other)]})
    replay(head)

    steps = change(ctx, ref, anchor, far)
    assert Enum.map(steps, & &1["step"]) == ["tick", "charge"]
    assert_in_delta hd(steps)["before"], 0.7, 1.0e-9
    after_ = List.last(steps)["after"]
    assert after_ < 0.7

    # The next splat follows it at its new weight, and its record says so.
    {next, _sections} = turn!(ctx, "A black heron crossed the water.")
    assert [run] = runs(ctx, next)
    assert [%{items: items}] = Traversal.her_view(run).hops
    assert [%{route: %{steps: [step]}}] = Enum.filter(items, &(&1.citation == b(ctx, far)))
    assert step.label == "learned"
    assert_in_delta step.score, after_, 1.0e-9
  end

  test "example 4, other kinds: a document citing an anchor arrives by cited by, with its own line (kumbukumbu/retrieval#11, kumbukumbu/edges#2)",
       ctx do
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(ctx.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    n = bookmark(ctx, ctx.key, "t1", "the heron at the water")

    {:ok, _} =
      Oneiroi.Seshat.write(
        ctx.id,
        "writing/rye.md",
        "# Rye in the rain\n\nThe heron, see #{b(ctx, n)}.",
        ctx.brain
      )

    # Bound for following, as the binding pass leaves it (seshat#173).
    Scope.resident(ctx.id, fn ->
      Repo.update_all(Oneiroi.Seshat.Store.Reference, set: [binding: "bound"])
    end)

    doc = "#{ctx.slug}:writing/rye"
    result = Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, n)])
    assert [%{citation: ^doc, why: why, line: line}] = result.placed
    assert why == "from ##{n} by cited by"
    assert line =~ doc
    assert line =~ "Rye in the rain"
  end

  test "a graph whose reads fail fails the spread alone: the anchors stand and the room says so (kumbukumbu/retrieval#11)",
       ctx do
    n = bookmark(ctx, ctx.key, "t1", "the heron")
    _ = bookmark(ctx, ctx.key, "t2", "cites #{b(ctx, n)}")

    graph = %{
      nodes: fn _cs -> raise DBConnection.ConnectionError, "connection lost" end,
      conns: fn _sources, _dir -> raise DBConnection.ConnectionError, "connection lost" end,
      resolve: fn _els, _limit -> [] end
    }

    result = Kumbukumbu.memory_splat(ctx.id, ctx.key, [anchor(ctx, n)], graph: graph)
    assert result.failed
    assert result.placed == []
    assert result.text == Kumbukumbu.traversal_splat_failed_line()
    assert result.record["splat"]["failed"]
    assert [%{"citation" => a}] = result.record["splat"]["anchors"]
    assert a == b(ctx, n)
  end

  test "learned connections score no anchor: a strong one neither lifts a record nor reorders two (kumbukumbu/retrieval#11, kumbukumbu/retrieval#12)",
       ctx do
    configure(%{
      {:kumbukumbu, :edge_lambda_percent} => 100,
      {:kumbukumbu, :common_memory_relevance_threshold} => 1
    })

    first = bookmark(ctx, ctx.key, "t1", "A black heron crossed the water.")

    second =
      bookmark(ctx, ctx.key, "t2", "A black heron crossed the water at dusk past the orchard.")

    learned(ctx, first, second, 1.0)
    {_ref, sections} = turn!(ctx, "A black heron crossed the water.")
    text = index(sections).text
    {at_first, _} = :binary.match(text, "bookmark #{b(ctx, first)}")
    {at_second, _} = :binary.match(text, "bookmark #{b(ctx, second)}")
    assert at_first < at_second
  end

  test "example 12 and 32: nothing close enough: the room says so and nothing is listed by recency",
       ctx do
    configure(%{{:kumbukumbu, :common_memory_relevance_threshold} => 100})
    _ = bookmark(ctx, ctx.key, "t1", "A black heron crossed the water.")
    {ref, sections} = turn!(ctx, "Something else entirely.")
    assert index(sections).text =~ "No anchors: nothing was close enough."
    assert runs(ctx, ref) == []
    refute Enum.any?(uses(ctx, ref), &match?({"returned", "index", _}, &1))
  end
end
