defmodule Oneiroi.Brain.SplatToolTest do
  @moduledoc """
  The splat as her tool (brain/bookmarks#2), for a named audience
  (kumbukumbu/retrieval#15), in the turn's ledger (kumbukumbu/domains#17),
  teaching by default context's rule (kumbukumbu/edges#3), and her own
  default expression: the acceptance examples of kumbukumbu/retrieval#16
  that need the tool.
  """
  # Sync: the turn reads live in one ETS table and the default expression
  # is read off its projection; both shared with the turns it runs.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Bookmarks.Traversal, as: BookmarksTraversal
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.SplatTool
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.Run
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.{Conversations, Readback, Traversal}
  alias Oneiroi.Kumbukumbu.ConversationStore.ToolCall
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRefold
  alias Oneiroi.Kumbukumbu.MemoryStore.TraversalRun
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(duet))
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(id)
    brain = Actor.new(:resident, id, "fake/model")

    on_exit(fn ->
      Fake.clear(for: id)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    configure(%{
      {:kumbukumbu, :explore_lines} => 0,
      {:kumbukumbu, :madeleine_distance_percent} => 0
    })

    ctx = %{
      id: id,
      key: key,
      actor: andrew,
      account: witness.id,
      brain: brain,
      slug: slug,
      house: Kumbukumbu.audience("household", Gaia.household_of(andrew))
    }

    capture(ctx, "c-1", "the common words", nil)
    capture(ctx, "d-1", "the duet words", "duet")
    capture(ctx, "c-2", "back in the common room", nil)
    {:ok, ctx}
  end

  defp capture(ctx, ref, text, domain) do
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, ref, nil, domain, ctx.actor)
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        ref,
        at,
        [%{role: :assistant, content: text, sent_at: at, actor: ctx.brain}],
        ctx.brain
      )
  end

  defp bookmark(ctx, ref, line) do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: ref, line: line, summary: line, turns_back: 1},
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

  defp turn(ctx, ref \\ "t-now"),
    do: %{resident_id: ctx.id, session_key: ctx.key, turn_ref: ref, resident: ctx.brain}

  defp splat(ctx, args, turn \\ nil), do: SplatTool.deliver(args, turn || turn(ctx))
  defp text(out), do: Toolkit.delivery_text(out)

  defp runs(ctx) do
    Scope.resident(ctx.id, fn ->
      Repo.all(from(r in TraversalRun, where: r.origin == "tool", order_by: r.number))
    end)
  end

  defp reached(out) do
    out
    |> text()
    |> String.split("Reached from them:")
    |> Enum.at(1, "")
    |> String.split("\nWithheld")
    |> hd()
  end

  defp house_check(ctx, ref), do: Kumbukumbu.delivery_check(ctx.id, nil, ref, ctx.house)

  test "example 19: her own expression runs in place of the default; a malformed one is refused with the language's reason alone",
       ctx do
    target = bookmark(ctx, "c-1", "quiet orchard by the far wall")
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water. See #{b(ctx, target)}")
    later = bookmark(ctx, "c-1", "a later page")
    learned(ctx, anchor, later, 0.9)

    out =
      splat(ctx, %{
        "words" => "A black heron crossed the water.",
        "expression" => "<anchors> | {memory=off} **"
      })

    assert text(out) =~ "Expression (yours):"
    assert reached(out) =~ b(ctx, target)
    refute reached(out) =~ b(ctx, later)
    assert [%{origin: "tool", record: %{"splat" => %{"whose" => "hers"}}}] = runs(ctx)

    refused = splat(ctx, %{"words" => "A black heron", "expression" => "{memroy=0.2} **"})
    assert refused =~ "Not done: an unknown key: memroy"
    assert length(runs(ctx)) == 1
  end

  defp into_duet(ctx),
    do: :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "d-2", nil, "duet", ctx.actor)

  # #212 in duet, which the household is denied, anchors near the words;
  # #98 is reached only from it; #150 (common room) from a common anchor.
  defp ostrom(ctx) do
    beyond = bookmark(ctx, "c-1", "ninety-eight beyond")
    duet = bookmark(ctx, "d-1", "Ostrom on the commons, our duet. Cites #{b(ctx, beyond)}")
    common = bookmark(ctx, "c-1", "one hundred fifty in the common room")
    anchor = bookmark(ctx, "c-2", "Ostrom on the commons, the book. Cites #{b(ctx, common)}")
    into_duet(ctx)
    %{duet: duet, beyond: beyond, common: common, anchor: anchor}
  end

  @ostrom "Ostrom on the commons"

  test "examples 40 and 44: for an audience, a withheld record never anchors, nothing arrives through it, and one line to her alone names it",
       ctx do
    m = ostrom(ctx)
    whole = splat(ctx, %{"words" => @ostrom})
    assert text(whole) =~ ~r{#{b(ctx, m.duet)} — [^\n]* — similar}
    assert reached(whole) =~ b(ctx, m.beyond)

    out = splat(ctx, %{"words" => @ostrom, "audience" => "household"})
    words = text(out)
    assert words =~ "Audience: household"
    refute words =~ "#{b(ctx, m.duet)} — "
    refute words =~ b(ctx, m.beyond)
    assert reached(out) =~ b(ctx, m.common)

    assert [line] = Enum.filter(String.split(words, "\n"), &String.starts_with?(&1, "Withheld"))
    assert line =~ "#{b(ctx, m.duet)} (duet; decision "
    refute line =~ "our duet"

    # The run keeps it marked as withheld; withheld records teach nothing:
    # they are no returned unit, so no path of the turn's record names them.
    [_whole, run] = runs(ctx)

    assert [%{"citation" => c, "domains" => ["duet"], "decision" => d}] =
             run.record["splat"]["withheld"]

    assert c == b(ctx, m.duet) and is_binary(d)
    assert run.record["splat"]["audience"] == "household"
    uses = Tools.Runtime.uses("memory_splat", "{}", out, ctx.slug)
    refute Enum.any?(uses, &(&1.target in ["bookmark/#{m.duet}", "bookmark/#{m.beyond}"]))
    assert Enum.any?(uses, &(&1.target == "bookmark/#{m.common}" and &1.via == "splat"))
  end

  test "example 13: the same words, memory, rights, audience and settings give the same splat; the audience alone changes it",
       ctx do
    _ = ostrom(ctx)
    one = text(splat(ctx, %{"words" => @ostrom, "audience" => "household"}))
    two = text(splat(ctx, %{"words" => @ostrom, "audience" => "household"}))
    whole = text(splat(ctx, %{"words" => @ostrom}))
    strip = &String.replace(&1, ~r/run: \d+/, "")
    assert strip.(one) == strip.(two)
    refute strip.(one) == strip.(whole)
  end

  test "examples 49, 50 and 42: a filtered splat joins the ledger under each record's own labels, beside what the turn holds; the withheld line joins nothing",
       ctx do
    m = ostrom(ctx)
    _ = splat(ctx, %{"words" => @ostrom, "audience" => "household"}, turn(ctx, "t-49"))
    # #150 and its anchor joined as common room, nothing for #212: a post
    # to the household from them passes.
    assert {:ok, _} = house_check(ctx, "t-49")

    # She then opens #212 by hand: it joins as duet, and the post is held.
    _ = Tools.run("bookmark_open", Jason.encode!(%{number: m.duet}), turn(ctx, "t-49"))

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy, details: details}} =
             house_check(ctx, "t-49")

    assert details[:conflicts] == ["duet"]

    # Example 50: opened by hand first, a clean splat clears nothing.
    _ = Tools.run("bookmark_open", Jason.encode!(%{number: m.duet}), turn(ctx, "t-50"))

    out =
      splat(
        ctx,
        %{"words" => "one hundred fifty in the common room", "audience" => "household"},
        turn(ctx, "t-50")
      )

    refute text(out) =~ "Withheld"

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy, details: details}} =
             house_check(ctx, "t-50")

    assert details[:conflicts] == ["duet"]
  end

  test "examples 18, 45, 46 and 47: the tool's returns are the turn's returned items with their paths, and teach by default context's one rule",
       ctx do
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    reached = bookmark(ctx, "c-1", "the far orchard")
    learned(ctx, anchor, reached, 0.7)
    out = splat(ctx, %{"words" => "A black heron crossed the water."}, turn(ctx, "t-18"))
    assert reached(out) =~ b(ctx, reached)

    uses = Tools.Runtime.uses("memory_splat", "{}", out, ctx.slug)

    assert %{via: "splat", paths: [[hop]]} =
             Enum.find(uses, &(&1.target == "bookmark/#{reached}"))

    assert {hop["type"], hop["label"], hop["from"]} == {"memory", "learned", "bookmark/#{anchor}"}

    # Recorded on the turn, the path rides on the turn's retrieval record
    # (kumbukumbu#159); the draw and default context are untouched.
    :ok = Tools.Runtime.record_uses("memory_splat", "{}", out, turn(ctx, "t-18"))

    paths =
      Scope.resident(ctx.id, fn ->
        Repo.all(
          from(u in RetrievalStore.RetrievalUse,
            where: u.turn_ref == "t-18" and u.via == "splat",
            select: {u.stage, u.target}
          )
        )
      end)

    assert {"returned", "bookmark/#{reached}"} in paths

    walked = %{"bookmark/#{reached}" => [[hop]]}
    key = "bookmark/#{anchor}>bookmark/#{reached}"

    steps = fn reading, used ->
      Learning.steps(%{
        returned: %{"bookmark/#{anchor}" => "similar", "bookmark/#{reached}" => "reached"},
        paths: walked,
        indexed: true,
        reading: reading,
        used: used,
        text: [],
        identity: nil
      })
    end

    # 18: named in feedback, the walked connection is ticked and paid.
    assert steps.("list", ["bookmark/#{reached}"])[key] == ["tick", "bonus"]
    # 47: left out of her list, charged once; with no list or the flag, not.
    assert steps.("list", [])[key] == ["tick", "charge"]
    assert steps.(nil, []) == %{}
    refute "charge" in (steps.("flag", [])[key] || [])

    # 45: default context and the tool both walked it: one key, one tick.
    both = %{"bookmark/#{reached}" => [[hop], [hop]]}

    assert Learning.steps(%{
             returned: %{"bookmark/#{reached}" => "reached"},
             paths: both,
             indexed: true,
             reading: "list",
             used: [],
             text: [],
             identity: nil
           })[key] == ["tick", "charge"]

    # 46: a written traversal's returns go through its own via, never one
    # the learner reads.
    traverse =
      BookmarksTraversal.deliver(
        %{"expression" => "#{b(ctx, anchor)} | **"},
        turn(ctx, "t-46")
      )

    assert Enum.all?(
             Tools.Runtime.uses("memory_traverse", "{}", traverse, ctx.slug),
             &(&1.via == "memory_traverse")
           )
  end

  test "60.8/q3: the splat's own continuation brings what its limits left out, past what it showed, and teaches as the splat does (kumbukumbu/edges#3)",
       ctx do
    configure(%{
      {:kumbukumbu, :edges_refold} => :swapped,
      {:kumbukumbu, :edges_rebuild_pace_ms} => 0
    })

    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")
    head = Notices.head()

    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(4).edge, RetrievalStore.LearnedEdge}, [
        %{
          resident_id: ctx.id,
          from_number: anchor,
          to_number: first,
          w: 0.9,
          touched_at: Clock.now()
        },
        %{
          resident_id: ctx.id,
          from_number: anchor,
          to_number: rest,
          w: 0.5,
          touched_at: Clock.now()
        }
      ])
    end)

    out =
      splat(
        ctx,
        %{"words" => "A black heron crossed the water.", "lines" => 1},
        turn(ctx, "t-q3")
      )

    assert reached(out) =~ b(ctx, first)
    refute reached(out) =~ b(ctx, rest)
    [run] = runs(ctx)
    assert text(out) =~ "memory_splat with continue: #{run.number} continues them."

    more = splat(ctx, %{"continue" => run.number}, turn(ctx, "t-q3"))
    assert text(more) =~ "continues run #{run.number}"
    assert reached(more) =~ ~r{#{b(ctx, rest)} — [^\n]* — from ##{anchor} by learned 0.50}
    refute reached(more) =~ b(ctx, first)

    :ok =
      Tools.Runtime.record_uses(
        "memory_splat",
        Jason.encode!(%{continue: run.number}),
        more,
        turn(ctx, "t-q3")
      )

    _ =
      Oneiroi.ToolCallFixture.execute(
        "memory_feedback",
        Jason.encode!(%{used: [to_string(rest)]}),
        Map.put(turn(ctx, "t-q3"), :started_at, Clock.now())
      )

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

    {:ok, record} = Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, "t-q3")
    steps = for c <- record.changes, c["from"] == anchor, c["to"] == rest, do: c
    assert Enum.map(steps, & &1["step"]) == ["tick", "bonus"]
  end

  test "60.8/q3: default context's cut offers the splat's own continuation, and continue: 0 takes it up inside the turn, naming the run it continues",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_lines} => 1})
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")
    learned(ctx, anchor, first, 0.9)
    learned(ctx, anchor, rest, 0.5)

    {more, index} = in_turn(ctx, "t-in", %{continue: 0})
    assert index =~ "memory (action: splat, continue: 0) continues them."
    refute index =~ b(ctx, rest)

    # The call the model made while the turn ran, as she was given it.
    assert reached(more) =~ b(ctx, rest)
    refute reached(more) =~ b(ctx, first)

    # Default context's run is recorded once, and the continuation names it.
    assert [default] = default_runs(ctx, "t-in")
    assert more =~ "continues run #{default.number}"
    assert [%{record: %{"splat" => %{"continues" => continues}}}] = runs(ctx)
    assert continues == default.number

    assert splat(ctx, %{"continue" => 0}, turn(ctx, "no-such-turn")) =~
             "this turn has no default context's splat to continue"
  end

  test "default context's run is recorded once when the turn opens, so a turn that fails or is stopped keeps it too (kumbukumbu/traversal#6)",
       ctx do
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    first = bookmark(ctx, "c-1", "the far orchard")
    learned(ctx, anchor, first, 0.9)

    Fake.fail(:transport, for: ctx.id)

    {:error, _} =
      Run.run(ctx.id, ctx.key, "A black heron crossed the water.", ctx.actor, turn_ref: "t-fail")

    assert [%{record: %{"splat" => %{"anchors" => [_ | _]}}}] = default_runs(ctx, "t-fail")

    # Stopped by her safe word inside a call: the turn ends through its
    # capture, which records nothing again.
    Fake.calls(
      [%{name: "bookmark", arguments: %{action: "add", line: String.upcase("ouroboros")}}],
      "Yes.",
      for: ctx.id
    )

    {:ok, _} =
      Run.run(ctx.id, ctx.key, "A black heron crossed the water.", ctx.actor,
        turn_ref: "t-stop",
        surface_kind: :chat
      )

    assert [_one] = default_runs(ctx, "t-stop")
  end

  test "an adapter's turn records default context's run as it starts, so its first call continues it (kumbukumbu/traversal#6)",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_lines} => 1})
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")
    learned(ctx, anchor, first, 0.9)
    learned(ctx, anchor, rest, 0.5)

    {:ok, key} =
      Kumbukumbu.open_adapter(ctx.id, "coder-claude", [ctx.account], Actor.new(:resident, ctx.id),
        runtime: "claude-code",
        label: "lily-code"
      )

    {:ok, %{turn_ref: ref}} =
      Brain.adapter_turn(ctx.id, key, "A black heron crossed the water.", ctx.brain,
        runtime: "claude-code"
      )

    # The first call of the turn, straight after its start: the run is
    # read back, not waited for.
    more = splat(ctx, %{"continue" => 0}, %{turn(ctx, ref) | session_key: key})
    assert [default] = default_runs(ctx, ref)
    assert text(more) =~ "continues run #{default.number}"
    assert reached(more) =~ b(ctx, rest)
    refute reached(more) =~ b(ctx, first)
  end

  # A turn of default context in which the model itself calls memory
  # (action: splat) with `args`, scripted as example 52's raw-view test
  # scripts its call: the call's answer as she was given it, off the
  # turn's call record, and the index default context showed.
  defp in_turn(ctx, ref, args) do
    Fake.calls([%{name: "memory", arguments: Map.put(args, :action, "splat")}], "Yes.",
      for: ctx.id
    )

    {:ok, _} =
      Run.run(ctx.id, ctx.key, "A black heron crossed the water.", ctx.actor,
        turn_ref: ref,
        surface_kind: :chat
      )

    {:ok, call} = Brain.tool_call({:resident, ctx.id}, ctx.id, ref, 1)
    {:ok, sections} = Conversations.context_of({:resident, ctx.id}, ref)
    {call.result.text, Enum.find(sections, &(&1.label == "index")).text}
  end

  defp default_runs(ctx, ref) do
    Scope.resident(ctx.id, fn ->
      Repo.all(
        from(r in TraversalRun,
          where: r.origin == "default_context" and r.turn_ref == ^ref,
          order_by: r.number
        )
      )
    end)
  end

  # Default context's run whose anchor cites three records in word order,
  # the first kept out or carried, a limit of one line placing the second
  # and cutting the third.
  defp cut_room(ctx, kept_out) do
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")

    anchor =
      bookmark(
        ctx,
        "c-2",
        "A black heron crossed the water. See #{b(ctx, kept_out)}, #{b(ctx, first)} and #{b(ctx, rest)}"
      )

    %{anchor: anchor, first: first, rest: rest}
  end

  defp default_turn(ctx, opts) do
    Fake.reply("Yes.", for: ctx.id)

    {:ok, %{turn_ref: ref}} =
      Run.run(ctx.id, ctx.key, "A black heron crossed the water.", ctx.actor, opts)

    {:ok, sections} = Conversations.context_of({:resident, ctx.id}, ref)
    index = Enum.find(sections, &(&1.label == "index"))
    {ref, index.text |> String.split("Reached from them:") |> Enum.at(1, "")}
  end

  test "continue: 0 keeps default context's room: in a common-room conversation the duet record an anchor cites stays out, the cut common one comes, and the ledger gains no duet (kumbukumbu/traversal#6)",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_lines} => 1})
    # Cited while the conversation is in the duet, so the citation is
    # bound for following (seshat#173); then back to the common room.
    into_duet(ctx)
    duet = bookmark(ctx, "d-1", "a page of the duet")
    m = cut_room(ctx, duet)
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-3", nil, nil, ctx.actor)
    assert Kumbukumbu.domain_now(ctx.id, ctx.key) == nil

    # The model takes up the rest inside the turn itself.
    {more, index} = in_turn(ctx, "t-room", %{continue: 0})
    room = index |> String.split("Reached from them:") |> Enum.at(1, "")
    assert room =~ ~r{^##{m.first} }m
    refute room =~ ~r{^##{m.rest} }m
    refute room =~ ~r{^##{duet} }m

    refute reached(more) =~ b(ctx, duet)
    assert reached(more) =~ b(ctx, m.rest)
    refute Enum.any?(Kumbukumbu.turn_ledger(ctx.id, nil, "t-room"), &(inspect(&1) =~ "duet"))
  end

  test "a continuation takes up its run's draws as citation sources: a record cut from a drawn record comes (kumbukumbu/traversal#6)",
       ctx do
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    drawn = bookmark(ctx, "c-1", "a drawn page. See #{b(ctx, first)} and #{b(ctx, rest)}")

    room =
      Kumbukumbu.memory_splat(
        ctx.id,
        ctx.key,
        [%{citation: b(ctx, anchor), why: "similar", similarity: 0.7, paragraph: 1}],
        draws: [b(ctx, drawn)],
        limits: %{lines: 1}
      )

    assert Enum.map(room.placed, & &1.citation) == [b(ctx, first)]
    assert b(ctx, rest) in Enum.map(room.cuts, & &1.citation)

    {:ok, n} =
      Kumbukumbu.traversal_record_splat(
        ctx.id,
        %{session_key: ctx.key, turn_ref: "t-draw", actor: ctx.brain, record: true},
        room.expression,
        room.record
      )

    more = splat(ctx, %{"continue" => n}, turn(ctx, "t-draw"))
    assert reached(more) =~ ~r{#{b(ctx, rest)} — [^\n]* — from ##{drawn}}
    refute reached(more) =~ b(ctx, first)
  end

  test "a drawn record a continued or read-back run's route starts from joins that turn's ledger under its own labels (kumbukumbu/domains#17)",
       ctx do
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    drawn = bookmark(ctx, "d-1", "a drawn page. See #{b(ctx, first)} and #{b(ctx, rest)}")

    room =
      Kumbukumbu.memory_splat(
        ctx.id,
        ctx.key,
        [%{citation: b(ctx, anchor), why: "similar", similarity: 0.7, paragraph: 1}],
        draws: [b(ctx, drawn)],
        room: :all,
        limits: %{lines: 1}
      )

    assert b(ctx, rest) in Enum.map(room.cuts, & &1.citation)

    {:ok, n} =
      Kumbukumbu.traversal_record_splat(
        ctx.id,
        %{session_key: ctx.key, turn_ref: "t-draw", actor: ctx.brain, record: true},
        room.expression,
        room.record
      )

    duet_draw? = fn ref ->
      Enum.any?(
        Kumbukumbu.turn_ledger(ctx.id, nil, ref),
        &(&1["ref"] == "bookmark/#{drawn}" and String.starts_with?(&1["id"], "read/") and
            inspect(&1) =~ "duet")
      )
    end

    more = splat(ctx, %{"continue" => n}, turn(ctx, "t-later"))
    assert reached(more) =~ ~r{#{b(ctx, rest)} — [^\n]* — from ##{drawn}}
    assert duet_draw?.("t-later")

    continued = runs(ctx) |> Enum.filter(&(&1.number != n)) |> List.last()
    assert [%{"citation" => c, "labels" => labels}] = continued.record["splat"]["draw_labels"]
    assert c == b(ctx, drawn)
    assert inspect(labels) =~ "duet"

    refute duet_draw?.("t-read")
    _ = BookmarksTraversal.deliver(%{"run" => continued.number}, turn(ctx, "t-read"))
    assert duet_draw?.("t-read")
  end

  test "a continuation never brings what its run carried: a pin an anchor cites stays out of default context's rest (kumbukumbu/retrieval#11)",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_lines} => 1})
    pinned = bookmark(ctx, "c-1", "the lantern on the sill")
    :ok = Kumbukumbu.pin_bookmark(ctx.id, pinned, ctx.brain)
    m = cut_room(ctx, pinned)

    {ref, room} = default_turn(ctx, turn_ref: "t-pin")
    assert room =~ ~r{^##{m.first} }m
    refute room =~ ~r{^##{m.rest} }m

    more = splat(ctx, %{"continue" => 0}, turn(ctx, ref))
    refute reached(more) =~ b(ctx, pinned)
    assert reached(more) =~ b(ctx, m.rest)
  end

  test "a continuation's anchors are its run's own, checked again now: one she can no longer open in the run's room is dropped, never replaced (kumbukumbu/traversal#6)",
       ctx do
    into_duet(ctx)
    duet = bookmark(ctx, "d-1", "a page of the duet")
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-3", nil, nil, ctx.actor)
    a = &%{citation: b(ctx, &1), why: "similar", similarity: 0.7, paragraph: 1}
    room = Kumbukumbu.memory_splat(ctx.id, ctx.key, [a.(anchor), a.(duet)], room: nil)

    {:ok, n} =
      Kumbukumbu.traversal_record_splat(
        ctx.id,
        %{session_key: ctx.key, turn_ref: "t-anchors", actor: ctx.brain, record: true},
        room.expression,
        room.record
      )

    more = splat(ctx, %{"continue" => n}, turn(ctx, "t-anchors"))
    assert text(more) =~ "continues run #{n}"
    [_first, run] = Enum.sort_by(runs_all(ctx), & &1.number)
    assert Enum.map(run.record["splat"]["anchors"], & &1["citation"]) == [b(ctx, anchor)]
    assert room.record["splat"]["room"] == %{"common" => true}

    # With none left to open, nothing is continued.
    only = Kumbukumbu.memory_splat(ctx.id, ctx.key, [a.(duet)], room: nil)

    {:ok, m} =
      Kumbukumbu.traversal_record_splat(
        ctx.id,
        %{session_key: ctx.key, turn_ref: "t-anchors", actor: ctx.brain, record: true},
        only.expression,
        only.record
      )

    assert splat(ctx, %{"continue" => m}, turn(ctx, "t-anchors")) =~
             "none of the anchors of the run continued can be opened now"
  end

  defp runs_all(ctx) do
    Scope.resident(ctx.id, fn -> Repo.all(from(r in TraversalRun, order_by: r.number)) end)
  end

  defp record_run(ctx, room, ref) do
    {:ok, n} =
      Kumbukumbu.traversal_record_splat(
        ctx.id,
        %{session_key: ctx.key, turn_ref: ref, actor: ctx.brain, record: true},
        room.expression,
        room.record
      )

    n
  end

  test "a continuation for an audience names on the withheld line what its recheck drops: an anchor and a draw reclassified since (kumbukumbu/retrieval#15)",
       ctx do
    capture(ctx, "c-4", "the heron's own turn", nil)
    capture(ctx, "c-5", "the drawn turn", nil)
    kept = bookmark(ctx, "c-2", "A black heron crossed the water.")
    moved = bookmark(ctx, "c-4", "A grey heron stood in the reeds.")
    drawn = bookmark(ctx, "c-5", "a drawn page")
    a = &%{citation: b(ctx, &1), why: "similar", similarity: 0.7, paragraph: 1}

    room =
      Kumbukumbu.memory_splat(ctx.id, ctx.key, [a.(kept), a.(moved)],
        draws: [b(ctx, drawn)],
        audience: ctx.house,
        room: :all
      )

    assert room.record["splat"]["withheld"] == []
    n = record_run(ctx, room, "t-moved")

    # Both reclassified into the duet, which the household is denied.
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-4", nil, "duet", ctx.actor)
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-5", nil, "duet", ctx.actor)

    words = text(splat(ctx, %{"continue" => n}, turn(ctx, "t-moved")))
    assert words =~ "continues run #{n}"
    refute words =~ "#{b(ctx, moved)} — "
    assert [line] = Enum.filter(String.split(words, "\n"), &String.starts_with?(&1, "Withheld"))
    assert line =~ "#{b(ctx, moved)} (duet; decision "
    assert line =~ "#{b(ctx, drawn)} (duet; decision "

    [_first, run] = Enum.sort_by(runs_all(ctx), & &1.number)
    assert Enum.map(run.record["splat"]["anchors"], & &1["citation"]) == [b(ctx, kept)]
    assert run.record["splat"]["draws"] == []

    assert Enum.sort(Enum.map(run.record["splat"]["withheld"], & &1["citation"])) ==
             Enum.sort([b(ctx, moved), b(ctx, drawn)])
  end

  test "a continuation left with draws and no anchors is kept, offers its own continuation, and continues by number (kumbukumbu/traversal#6)",
       ctx do
    capture(ctx, "c-4", "the heron's own turn", nil)
    first = bookmark(ctx, "c-1", "the far orchard")
    rest = bookmark(ctx, "c-1", "the old mill by the weir")
    last = bookmark(ctx, "c-1", "the ford below the mill")
    anchor = bookmark(ctx, "c-4", "A grey heron stood in the reeds.")

    drawn =
      bookmark(
        ctx,
        "c-1",
        "a drawn page. See #{b(ctx, first)}, #{b(ctx, rest)} and #{b(ctx, last)}"
      )

    room =
      Kumbukumbu.memory_splat(
        ctx.id,
        ctx.key,
        [%{citation: b(ctx, anchor), why: "similar", similarity: 0.7, paragraph: 1}],
        draws: [b(ctx, drawn)],
        room: nil,
        limits: %{lines: 1}
      )

    assert Enum.map(room.placed, & &1.citation) == [b(ctx, first)]
    n = record_run(ctx, room, "t-draws")

    # The anchor's turn moves into the duet, out of the run's common room.
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-4", nil, "duet", ctx.actor)

    more = splat(ctx, %{"continue" => n, "lines" => 1}, turn(ctx, "t-draws"))
    assert text(more) =~ "continues run #{n}"
    [_first, run] = Enum.sort_by(runs_all(ctx), & &1.number)
    assert run.record["splat"]["anchors"] == []
    assert run.record["splat"]["draws"] == [b(ctx, drawn)]
    assert reached(more) =~ b(ctx, rest)
    assert text(more) =~ "memory_splat with continue: #{run.number} continues them."

    again = splat(ctx, %{"continue" => run.number}, turn(ctx, "t-draws"))
    assert text(again) =~ "continues run #{n}"
    assert reached(again) =~ ~r{#{b(ctx, last)} — [^\n]* — from ##{drawn}}
  end

  test "a default-context run composed for an audience records it, and its continuation stays filtered for it (kumbukumbu/traversal#6)",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_lines} => 1})
    # In the duet conversation the duet record is in the room; the
    # household's decision withholds it.
    into_duet(ctx)
    duet = bookmark(ctx, "d-1", "a page of the duet")
    m = cut_room(ctx, duet)

    {ref, _index} =
      default_turn(ctx, audience: ctx.house, composed_for: ctx.house, turn_ref: "t-for")

    [row] =
      ctx.id
      |> Kumbukumbu.traversal_on_turn(ref)
      |> Enum.filter(&(&1.origin == "default_context"))

    refute Enum.any?(row.record["splat"]["placed"], &(&1["citation"] == b(ctx, duet)))

    more = splat(ctx, %{"continue" => 0}, turn(ctx, ref))
    refute reached(more) =~ b(ctx, duet)
    assert reached(more) =~ b(ctx, m.rest)
    assert row.record["splat"]["audience_for"] == %{"kind" => "household", "id" => ctx.house.id}
  end

  test "60.8/q2: a tool splat's record from another domain teaches: used, its walked connection is strengthened across the domains (kumbukumbu/edges#3)",
       ctx do
    configure(%{
      {:kumbukumbu, :edges_refold} => :swapped,
      {:kumbukumbu, :edges_rebuild_pace_ms} => 0
    })

    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    into_duet(ctx)
    reached = bookmark(ctx, "d-1", "the far orchard, our duet")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-3", nil, nil, ctx.actor)
    assert Kumbukumbu.domain_now(ctx.id, ctx.key) == nil
    head = Notices.head()

    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(4).edge, RetrievalStore.LearnedEdge}, [
        %{
          resident_id: ctx.id,
          from_number: anchor,
          to_number: reached,
          w: 0.5,
          touched_at: Clock.now()
        }
      ])
    end)

    out = splat(ctx, %{"words" => "A black heron crossed the water."}, turn(ctx, "t-q2"))
    assert reached(out) =~ "learned 0.50"
    :ok = Tools.Runtime.record_uses("memory_splat", "{}", out, turn(ctx, "t-q2"))

    kept =
      Scope.resident(ctx.id, fn ->
        Repo.all(
          from(u in RetrievalStore.RetrievalUse,
            where: u.turn_ref == "t-q2" and u.via == "splat",
            select: {u.stage, u.target}
          )
        )
      end)

    assert {"returned", "bookmark/#{reached}"} in kept

    _ =
      Oneiroi.ToolCallFixture.execute(
        "memory_feedback",
        Jason.encode!(%{used: [to_string(reached)]}),
        Map.put(turn(ctx, "t-q2"), :started_at, Clock.now())
      )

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

    {:ok, record} = Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, "t-q2")
    steps = for c <- record.changes, c["from"] == anchor, c["to"] == reached, do: c
    assert Enum.map(steps, & &1["step"]) == ["tick", "bonus"]

    # The domain moves only to the turn: the turn's ledger holds the duet
    # record under its own label.
    assert Enum.any?(
             Kumbukumbu.turn_ledger(ctx.id, nil, "t-q2"),
             &(&1["ref"] == "bookmark/#{reached}" and inspect(&1) =~ "duet")
           )
  end

  test "example 18 end to end: she splats, names the reached record in her feedback, and the learning record shows the walked connection strengthened",
       ctx do
    configure(%{
      {:kumbukumbu, :edges_refold} => :swapped,
      {:kumbukumbu, :edges_rebuild_pace_ms} => 0
    })

    head = Notices.head()
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    reached = bookmark(ctx, "c-1", "the far orchard")

    Scope.platform(fn ->
      Repo.insert_all({EdgeTables.of(4).edge, RetrievalStore.LearnedEdge}, [
        %{
          resident_id: ctx.id,
          from_number: anchor,
          to_number: reached,
          w: 0.5,
          touched_at: Clock.now()
        }
      ])
    end)

    out = splat(ctx, %{"words" => "A black heron crossed the water."}, turn(ctx, "t-18e"))
    assert reached(out) =~ "learned 0.50"
    :ok = Tools.Runtime.record_uses("memory_splat", "{}", out, turn(ctx, "t-18e"))

    _ =
      Oneiroi.ToolCallFixture.execute(
        "memory_feedback",
        Jason.encode!(%{used: [to_string(reached)]}),
        Map.put(turn(ctx, "t-18e"), :started_at, Clock.now())
      )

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

    {:ok, record} = Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, "t-18e")
    steps = for c <- record.changes, c["from"] == anchor, c["to"] == reached, do: c
    assert Enum.map(steps, & &1["step"]) == ["tick", "bonus"]
    assert List.last(steps)["after"] > 0.5

    # The tool ran no default context for the turn.
    refute Enum.any?(
             Scope.resident(ctx.id, fn ->
               Repo.all(from(r in TraversalRun, where: r.turn_ref == "t-18e"))
             end),
             &(&1.origin == "default_context")
           )
  end

  test "examples 24 and 51: she reads a run back whole, the withheld line and labels included; read back later it joins that turn's ledger, the withheld line adding nothing",
       ctx do
    m = ostrom(ctx)
    _ = splat(ctx, %{"words" => @ostrom, "audience" => "household"}, turn(ctx, "t-49"))
    [run] = runs(ctx)

    back =
      text(BookmarksTraversal.deliver(%{"run" => run.number}, turn(ctx, "t-51")))

    assert back =~ "Audience: household"
    assert back =~ "Expression (the platform's): "
    assert back =~ ~r{#{b(ctx, m.anchor)} — [^\n]* — similar}
    assert back =~ "(paragraph 1) · labels: common room"
    assert back =~ "#{b(ctx, m.common)} — "
    assert back =~ "Withheld for the audience, told to you alone"
    assert back =~ "#{b(ctx, m.duet)} (duet; decision "

    assert {:ok, _} = house_check(ctx, "t-51")
    inputs = Kumbukumbu.turn_ledger(ctx.id, nil, "t-51")
    assert Enum.any?(inputs, &(&1["ref"] == "bookmark/#{m.common}"))
    refute Enum.any?(inputs, &(&1["ref"] == "bookmark/#{m.duet}"))
  end

  test "example 52: the witness reads a filtered run: the audience, each record with its label, and the withheld entry he could open by hand",
       ctx do
    m = ostrom(ctx)
    capture(ctx, "t-52", "the turn of the splat", "duet")
    _ = splat(ctx, %{"words" => @ostrom, "audience" => "household"}, turn(ctx, "t-52"))
    assert [his] = Readback.witness_runs(ctx.account, ctx.id, "t-52")
    assert his.audience == "household"
    assert [%{citation: c, labels: [%{"kind" => "common_room"}]} | _] = hd(his.hops).items
    assert c == b(ctx, m.common)
    assert [%{"citation" => w, "domains" => ["duet"]}] = his.withheld
    assert w == b(ctx, m.duet)
  end

  test "example 52, the raw view: the witness opens the call and sees what she saw, the entry he could open by hand included",
       ctx do
    m = ostrom(ctx)

    Fake.script(fn _request ->
      case Process.get(:splat_script, :call) do
        :call ->
          Process.put(:splat_script, :done)

          {:calls,
           [
             %{
               name: "memory",
               arguments: Jason.encode!(%{action: "splat", words: @ostrom, audience: "household"})
             }
           ]}

        :done ->
          {:ok, "done"}
      end
    end)

    ref = Kumbukumbu.turn_ref()

    {:ok, _} =
      Run.run(ctx.id, ctx.key, ref, ctx.actor, surface_kind: :chat)

    ref =
      Scope.resident(ctx.id, fn ->
        Repo.one(
          from(c in ToolCall,
            where: c.resident_id == ^ctx.id,
            select: c.turn_ref,
            limit: 1
          )
        )
      end)

    {:ok, his} = Brain.tool_call({:account, ctx.account}, ctx.id, ref, 1)
    {:ok, hers} = Brain.tool_call({:resident, ctx.id}, ctx.id, ref, 1)
    assert hers.result.text =~ "#{b(ctx, m.duet)} (duet; decision "
    assert his.result.text == hers.result.text
  end

  test "example 52, sealed from him: a withheld entry whose record is sealed from the witness is absent from his raw view and his projection, with nothing saying so",
       ctx do
    m = ostrom(ctx)

    # A turn of another conversation of hers, in the duet, that the words
    # cite outright: withheld for the household and named to her.
    {:ok, other} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.brain)

    :ok = Kumbukumbu.tag_domain(ctx.id, other, "p-1", nil, "duet", ctx.actor)
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        other,
        "p-1",
        at,
        [%{role: :assistant, content: "a duet turn elsewhere", sent_at: at, actor: ctx.brain}],
        ctx.brain
      )

    turn_cite = "#{ctx.slug}:transcript/#{other}/p-1"
    words = @ostrom <> ", and " <> turn_cite

    Fake.script(fn _request ->
      case Process.get(:splat_script, :call) do
        :call ->
          Process.put(:splat_script, :done)

          {:calls,
           [
             %{
               name: "memory",
               arguments: Jason.encode!(%{action: "splat", words: words, audience: "household"})
             }
           ]}

        :done ->
          {:ok, "done"}
      end
    end)

    {:ok, _} = Run.run(ctx.id, ctx.key, Kumbukumbu.turn_ref(), ctx.actor, surface_kind: :chat)

    ref =
      Scope.resident(ctx.id, fn ->
        Repo.one(
          from(c in ToolCall, where: c.resident_id == ^ctx.id, select: c.turn_ref, limit: 1)
        )
      end)

    {:ok, hers} = Brain.tool_call({:resident, ctx.id}, ctx.id, ref, 1)
    assert hers.result.text =~ "#{turn_cite} (duet; decision "
    assert hers.result.text =~ "#{b(ctx, m.duet)} (duet; decision "

    # Before the conversation is private, he sees both entries.
    {:ok, open} = Brain.tool_call({:account, ctx.account}, ctx.id, ref, 1)
    assert open.result.text =~ turn_cite

    # The conversation becomes private and unshared: sealed from him.
    Scope.platform(fn ->
      Repo.update_all(
        from(s in Oneiroi.Kumbukumbu.ConversationStore.Session,
          where: s.resident_id == ^ctx.id and s.key == ^other
        ),
        set: [private: true, shared: false]
      )
    end)

    {:ok, his} = Brain.tool_call({:account, ctx.account}, ctx.id, ref, 1)
    refute his.result.text =~ turn_cite
    refute his.result.text =~ other
    assert his.result.text =~ "#{b(ctx, m.duet)} (duet; decision "

    # His projection of the stored run, by the same rule.
    [stored] = runs(ctx)
    run = Readback.witness_view(ctx.id, stored)
    refute inspect(run) =~ other
    assert [%{"citation" => w}] = run.withheld
    assert w == b(ctx, m.duet)

    # The witness's endpoint carries it as projected: the expression,
    # whose it is, the audience and the withheld line, once.
    [json] = OneiroiWeb.TraversalJSON.runs([run]).runs
    # She named no expression: the tool ran the platform's default.
    assert json.splat.whose == "platform"
    assert json.splat.audience == "household"
    assert [%{citation: ^w, domains: ["duet"]}] = json.splat.withheld
    refute inspect(json) =~ other
    refute Enum.any?(json.notices, &String.starts_with?(&1, "Withheld: "))
    assert json.expression =~ "**"

    # She still reads hers whole.
    assert Enum.any?(Traversal.her_view(stored).withheld, &(&1["citation"] == turn_cite))

    # Read back through the traversal tool by its number, the same line
    # is printed, and his raw view of that call is filtered the same way.
    Fake.script(fn _request ->
      case Process.get(:readback_script, :call) do
        :call ->
          Process.put(:readback_script, :done)

          {:calls,
           [
             %{
               name: "memory",
               arguments: Jason.encode!(%{action: "traverse", run: stored.number})
             }
           ]}

        :done ->
          {:ok, "done"}
      end
    end)

    back_ref = Kumbukumbu.turn_ref()
    {:ok, _} = Run.run(ctx.id, ctx.key, back_ref, ctx.actor, surface_kind: :chat)

    back =
      Scope.resident(ctx.id, fn ->
        Repo.one(
          from(c in ToolCall,
            where: c.resident_id == ^ctx.id and c.turn_ref != ^ref,
            select: c.turn_ref,
            limit: 1
          )
        )
      end)

    {:ok, hers_back} = Brain.tool_call({:resident, ctx.id}, ctx.id, back, 1)
    assert hers_back.result.text =~ "#{turn_cite} (duet; decision "
    {:ok, his_back} = Brain.tool_call({:account, ctx.account}, ctx.id, back, 1)
    refute his_back.result.text =~ turn_cite
    assert his_back.result.text =~ "#{b(ctx, m.duet)} (duet; decision "
  end

  test "example 27: her own default runs from her next turn and every readback names it as hers; the witness writes none",
       ctx do
    target = bookmark(ctx, "c-1", "quiet orchard by the far wall")
    _anchor = bookmark(ctx, "c-2", "A black heron crossed the water. See #{b(ctx, target)}")

    assert SplatTool.call("memory_splat_default", %{"expression" => "{memroy=1} **"}, turn(ctx)) =~
             "Not done: an unknown key: memroy"

    assert SplatTool.call(
             "memory_splat_default",
             %{"expression" => "{citation=all, memory=off} **"},
             turn(ctx)
           ) =~
             "Your default expression is set"

    assert %{branches: ["{citation=all, memory=off} **"], by: "resident"} =
             Kumbukumbu.splat_default(ctx.id)

    Fake.reply("Yes.", for: ctx.id)

    {:ok, %{turn_ref: ref}} =
      Oneiroi.Brain.turn(ctx.id, ctx.key, "A black heron crossed the water.", ctx.actor)

    [run] =
      Scope.resident(ctx.id, fn ->
        Repo.all(from(r in TraversalRun, where: r.turn_ref == ^ref))
      end)

    assert run.origin == "default_context"
    assert Traversal.her_view(run).whose == "hers"
    assert run.expression =~ "{citation=all, memory=off} **"

    tool = text(splat(ctx, %{"words" => "A black heron crossed the water."}))
    assert tool =~ "Expression (yours): "

    assert SplatTool.call("memory_splat_default", %{"clear" => true}, turn(ctx)) =~ "cleared"
    assert Kumbukumbu.splat_default(ctx.id) == nil
    _ = Conversations
  end

  defp noun(ctx, name, ref) do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "create",
          "text" => name,
          "kind" => "person",
          "source" => "transcript/#{ctx.key}/#{ref}"
        },
        ctx.brain
      )

    row["id"]
  end

  defp observe(ctx, noun, text, ref) do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "observe",
          "noun" => noun,
          "text" => text,
          "source" => "transcript/#{ctx.key}/#{ref}"
        },
        ctx.brain
      )

    row["id"]
  end

  test "example 41: for an audience a noun is decided part by part: it arrives with its admitted observations, and a withheld observation's link is not followed",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_per_anchor} => 8})
    m = ostrom(ctx)
    beside = bookmark(ctx, "c-1", "two hundred one beside it")
    private = bookmark(ctx, "c-1", "seventy seven, said in the duet")
    ray = noun(ctx, "Ray", "c-1")
    _common = observe(ctx, ray, "Ray first said #{b(ctx, m.anchor)} and #{b(ctx, beside)}", "c-1")
    duet = observe(ctx, ray, "later, #{b(ctx, private)}", "d-1")
    noun = "#{ctx.slug}:#{ray}"

    whole = splat(ctx, %{"words" => @ostrom})
    assert reached(whole) =~ noun
    assert reached(whole) =~ b(ctx, private)

    out = splat(ctx, %{"words" => @ostrom, "audience" => "household"})
    assert reached(out) =~ noun
    assert reached(out) =~ b(ctx, beside)
    refute reached(out) =~ b(ctx, private)

    # The run keeps the noun with its own labels; the duet part's
    # domain is in none of them.
    [_whole, run] = runs(ctx)
    assert [placed] = Enum.filter(run.record["splat"]["placed"], &(&1["citation"] == noun))
    refute inspect(placed["labels"]) =~ "duet"
    _ = duet

    # A noun first named in the duet and named again in the common room
    # is there for the audience by its common-room name.
    first_duet = noun(ctx, "Rosa", "d-1")

    {:ok, _} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "alias",
          "noun" => first_duet,
          "text" => "Rosie",
          "source" => "transcript/#{ctx.key}/c-1"
        },
        ctx.brain
      )

    _ = observe(ctx, first_duet, "Rosa read #{b(ctx, m.anchor)}", "c-1")
    rosa = "#{ctx.slug}:#{first_duet}"
    assert reached(splat(ctx, %{"words" => @ostrom, "audience" => "household"})) =~ rosa
  end

  test "example 20: with no audience, in a common-room conversation, duet records she can open by hand anchor and arrive; default context keeps the door",
       ctx do
    # Written in the duet, so its citation is bound for following
    # (seshat#173); then the conversation goes back to the common room.
    into_duet(ctx)
    reached_duet = bookmark(ctx, "d-1", "a page of the duet")
    duet = bookmark(ctx, "d-1", "Ostrom on the commons, our duet. Cites #{b(ctx, reached_duet)}")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-3", nil, nil, ctx.actor)
    assert Kumbukumbu.domain_now(ctx.id, ctx.key) == nil

    out = splat(ctx, %{"words" => @ostrom})
    words = text(out)
    assert words =~ ~r{#{b(ctx, duet)} — [^\n]* — similar}
    assert reached(out) =~ b(ctx, reached_duet)
    refute words =~ "another domain"

    # Default context in the same conversation keeps the room's door:
    # nothing arrives from the duet record.
    room =
      Kumbukumbu.memory_splat(ctx.id, ctx.key, [
        %{citation: b(ctx, duet), why: "similar", similarity: 0.7, paragraph: 1}
      ])

    assert room.placed == []

    # Another domain's records teach from the tool as any return does
    # (60.8/q2, example 61), and they join the turn's ledger under their
    # own labels (kumbukumbu/domains#17): a post to the household is held
    # for them.
    inputs = Kumbukumbu.turn_ledger(ctx.id, nil, "t-now")

    duet_inputs =
      Enum.filter(inputs, &(&1["ref"] in ["bookmark/#{duet}", "bookmark/#{reached_duet}"]))

    assert length(Enum.uniq_by(duet_inputs, & &1["ref"])) == 2
    assert Enum.all?(duet_inputs, &(inspect(&1) =~ "duet"))

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy, details: details}} =
             house_check(ctx, "t-now")

    assert details[:conflicts] == ["duet"]
  end

  test "the tool's lines carry each record's words, read under her rights at the answer and again at the readback; the run keeps no words (brain/bookmarks#2)",
       ctx do
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    far = bookmark(ctx, "c-1", "the far orchard")
    learned(ctx, anchor, far, 0.7)
    out = splat(ctx, %{"words" => "A black heron crossed the water."}, turn(ctx, "t-w"))

    assert reached(out) =~
             ~r{bookmark #{b(ctx, far)} — [^\n]*the far orchard — from ##{anchor} by learned 0.70}

    assert text(out) =~
             ~r{bookmark #{b(ctx, anchor)} — [^\n]*A black heron crossed the water. — similar}

    [run] = runs(ctx)
    refute inspect(run.record) =~ "the far orchard"
    back = text(BookmarksTraversal.deliver(%{"run" => run.number}, turn(ctx, "t-w2")))
    assert back =~ ~r{bookmark #{b(ctx, far)} — [^\n]*the far orchard — from ##{anchor}}
  end

  test "a reached record's every route rides on the turn's record, later branches included; continue on a splat's run is refused by name (kumbukumbu/edges#3)",
       ctx do
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water. See #{b(ctx, 0)}")
    far = bookmark(ctx, "c-1", "the far orchard")
    anchor2 = bookmark(ctx, "c-2", "A black heron crossed the water. See #{b(ctx, far)}")
    learned(ctx, anchor2, far, 0.7)
    _ = anchor

    out =
      splat(
        ctx,
        %{
          "words" => "A black heron crossed the water.",
          "expression" => "<anchors> | {memory=off} **\n<anchors> | {citation=off} **"
        },
        turn(ctx, "t-r")
      )

    uses = Tools.Runtime.uses("memory_splat", "{}", out, ctx.slug)
    assert %{paths: paths} = Enum.find(uses, &(&1.target == "bookmark/#{far}"))
    labels = paths |> Enum.map(&hd(&1)["label"]) |> Enum.sort()
    assert labels == ["cites", "learned"]

    [run] = runs(ctx)
    refused = BookmarksTraversal.deliver(%{"continue" => run.number}, turn(ctx, "t-r2"))
    assert refused =~ "Not done: "
    assert refused =~ "run #{run.number} is a splat's run"
    assert refused =~ "memory_splat with continue: #{run.number}"
    refute refused =~ "parse"
  end

  test "a waypoint a route names joins the ledger under its own labels, though a limit cut its own line (kumbukumbu/domains#17)",
       ctx do
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    beside = bookmark(ctx, "c-1", "the far orchard")
    learned(ctx, anchor, beside, 0.9)
    nadia = noun(ctx, "Nadia", "d-1")
    _ = observe(ctx, nadia, "Nadia saw #{b(ctx, anchor)} and #{b(ctx, beside)}", "d-1")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-4", nil, nil, ctx.actor)

    out =
      splat(ctx, %{"words" => "A black heron crossed the water.", "lines" => 1}, turn(ctx, "t-n"))

    assert reached(out) =~ b(ctx, beside)
    refute reached(out) =~ nadia
    assert text(out) =~ "Left out: "

    [run] = runs(ctx)
    assert Enum.any?(run.record["splat"]["cuts"], &(&1["citation"] == "#{ctx.slug}:#{nadia}"))

    assert [w] =
             Enum.filter(
               run.record["splat"]["waypoints"],
               &(&1["citation"] == "#{ctx.slug}:#{nadia}")
             )

    assert inspect(w["labels"]) =~ "duet"

    inputs = Kumbukumbu.turn_ledger(ctx.id, nil, "t-n")
    assert Enum.any?(inputs, &(&1["ref"] == nadia and inspect(&1) =~ "duet"))

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} = house_check(ctx, "t-n")
  end

  test "in default context too, a waypoint a route names joins the turn's ledger under its own labels, though a limit cut its own line (kumbukumbu/domains#17)",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_lines} => 1})
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")
    beside = bookmark(ctx, "c-1", "the far orchard")
    learned(ctx, anchor, beside, 0.9)
    nadia = noun(ctx, "Nadia", "d-1")
    _ = observe(ctx, nadia, "Nadia saw #{b(ctx, anchor)} and #{b(ctx, beside)}", "d-1")
    into_duet(ctx)

    Fake.reply("Yes.", for: ctx.id)

    {:ok, %{turn_ref: ref}} =
      Oneiroi.Brain.turn(ctx.id, ctx.key, "A black heron crossed the water.", ctx.actor)

    [run] =
      Scope.resident(ctx.id, fn ->
        Repo.all(from(r in TraversalRun, where: r.turn_ref == ^ref))
      end)

    splat = run.record["splat"]
    noun = "#{ctx.slug}:#{nadia}"
    assert Enum.map(splat["placed"], & &1["citation"]) == [b(ctx, beside)]
    assert [w] = Enum.filter(splat["waypoints"], &(&1["citation"] == noun))
    assert inspect(w["labels"]) =~ "duet"

    inputs = Kumbukumbu.turn_ledger(ctx.id, nil, ref)
    assert Enum.any?(inputs, &(&1["ref"] == nadia and inspect(&1) =~ "duet"))
  end

  test "the tool's answer names the filing that brought an anchor (kumbukumbu/retrieval#11)",
       ctx do
    anchor = bookmark(ctx, "c-2", "A black heron crossed the water.")

    record = %{
      "splat" => %{
        "expression" => "#{b(ctx, anchor)} | **",
        "whose" => "platform",
        "audience" => nil,
        "anchors" => [
          %{
            "citation" => b(ctx, anchor),
            "why" => "report",
            "similarity" => nil,
            "paragraph" => 1,
            "filing" => 7
          }
        ],
        "draws" => [],
        "placed" => [],
        "cuts" => [],
        "waypoints" => [],
        "time_cut" => false,
        "failed" => false,
        "doors" => [],
        "withheld" => []
      },
      "branches" => []
    }

    view = Kumbukumbu.traversal_splat_her_view(record)
    words = text(BookmarksTraversal.splat_answer(turn(ctx, "t-f"), nil, view, nil))
    assert words =~ "— brought by report 7 (paragraph 1)"
  end

  test "example 43: the dyad, a conversation and an audience that does not resolve are refused by name, nothing embedded or run",
       ctx do
    _ = bookmark(ctx, "c-1", "A black heron crossed the water.")

    for kind <- ~w(dyad conversation) do
      assert splat(ctx, %{"words" => "heron", "audience" => kind}) =~
               "Not done: #{kind} is no audience"
    end

    assert splat(ctx, %{"words" => "heron", "audience" => "person", "to" => "Nobody"}) =~
             "Not done: no such audience: person:Nobody. Nothing was embedded or run."

    assert splat(ctx, %{"words" => "heron", "audience" => "planet"}) =~
             "Not done: no such audience: planet."

    assert splat(ctx, %{"words" => "heron", "k" => 99}) =~ "k is at most 12, the house maximum"
    assert runs(ctx) == []
  end

  # ---- #485: his goal words through a splat ----

  # His statement part's citation is a route of its goal's (kumbukumbu/traversal#5),
  # open only where the part is admitted: his narrowing closes it for the household.
  test "a goal's statement part he narrowed reaches the household through no splat, and the route its citation makes is closed there",
       ctx do
    configure(%{{:kumbukumbu, :splat_reached_per_anchor} => 8})
    m = ostrom(ctx)

    {:ok, [goal | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "create",
          "text" => "Haven",
          "kind" => "goal",
          "source" => "transcript/#{ctx.key}/c-1"
        },
        ctx.brain
      )

    haven = goal["noun"]

    {:ok, [part]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "state",
          "noun" => haven,
          "part" => "why",
          "text" => "Haven keeps me steady, as #{b(ctx, m.anchor)} says"
        },
        ctx.actor
      )

    assert part["links"] == []

    assert {:ok, [%{"op" => "narrow"}]} =
             Nouns.write(
               ctx.id,
               %{"op" => "domain", "noun" => haven, "part" => part["id"], "domain" => "duet"},
               ctx.actor
             )

    out = splat(ctx, %{"words" => @ostrom, "audience" => "household"})
    refute reached(out) =~ "keeps me steady"
    refute reached(out) =~ "#{ctx.slug}:#{part["id"]}"
    refute reached(out) =~ "#{ctx.slug}:#{haven}"

    [run] = runs(ctx)
    refute inspect(run.record) =~ "keeps me steady"
    refute inspect(run.record) =~ part["id"]
    refute inspect(run.record) =~ haven
  end

  defp goal(ctx, name) do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "create",
          "text" => name,
          "kind" => "goal",
          "source" => "transcript/#{ctx.key}/c-1"
        },
        ctx.brain
      )

    row["noun"]
  end

  defp state(ctx, noun, text, extra \\ %{}) do
    {:ok, rows} =
      Nouns.write(
        ctx.id,
        Map.merge(%{"op" => "state", "noun" => noun, "part" => "what", "text" => text}, extra),
        ctx.actor
      )

    List.last(rows)
  end

  defp spread(ctx, citation, opts \\ []) do
    anchor = %{citation: citation, why: "similar", similarity: 0.7, paragraph: 1}

    ctx.id
    |> Kumbukumbu.memory_splat(ctx.key, [anchor], opts)
    |> Map.fetch!(:placed)
    |> Enum.map(& &1.citation)
  end

  test "a splat anchored on a project or the goal its current statement cites reaches the other; withdrawn or reworded, it does not",
       ctx do
    haven = goal(ctx, "Haven")
    tools = goal(ctx, "Small tools")
    goal_c = "#{ctx.slug}:#{haven}"
    project = "#{ctx.slug}:#{tools}"
    part = state(ctx, tools, "it serves #{goal_c}")

    assert goal_c in spread(ctx, project)
    assert project in spread(ctx, goal_c)

    _ = state(ctx, tools, "it is mine alone", %{"revises" => part["id"]})
    refute goal_c in spread(ctx, project)
    refute project in spread(ctx, goal_c)

    again = state(ctx, tools, "it serves #{goal_c} still", %{"part" => "why"})
    assert goal_c in spread(ctx, project)

    {:ok, _} =
      Nouns.write(
        ctx.id,
        %{"op" => "withdraw", "noun" => tools, "part" => again["id"]},
        ctx.actor
      )

    refute goal_c in spread(ctx, project)
    refute project in spread(ctx, goal_c)
  end

  test "for the household his recovery statement part never anchors, is never reached and gives no route; her withheld line alone names it",
       ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet recovery))
    configure(%{{:kumbukumbu, :splat_reached_per_anchor} => 8})
    m = ostrom(ctx)
    haven = goal(ctx, "Haven")
    words = "Sobriety circle on tuesdays keeps me steady"
    part = state(ctx, haven, "#{words}, as #{b(ctx, m.anchor)} says")

    {:ok, _} =
      Nouns.write(
        ctx.id,
        %{"op" => "domain", "noun" => haven, "part" => part["id"], "domain" => "recovery"},
        ctx.actor
      )

    :ok = NounBook.import_history(ctx.id)

    {:ok, _} =
      RecordChunks.refresh(
        ctx.id,
        Recall.embeddable(ctx.id),
        Actor.new(:job, "brain_record_chunks")
      )

    cited = "#{ctx.slug}:#{part["id"]}"

    # For her own reading it anchors, and its citation is a route of the goal.
    whole = splat(ctx, %{"words" => words})
    assert text(whole) =~ cited
    assert "#{ctx.slug}:#{haven}" in spread(ctx, b(ctx, m.anchor), room: :all)

    out = splat(ctx, %{"words" => words, "audience" => "household"})
    [answer | withheld] = String.split(text(out), "\nWithheld")
    refute answer =~ "Sobriety"
    refute answer =~ part["id"]
    assert Enum.join(withheld) =~ part["id"]
    refute Enum.join(withheld) =~ "Sobriety"

    refute "#{ctx.slug}:#{haven}" in spread(ctx, b(ctx, m.anchor), audience: ctx.house)
    refute cited in spread(ctx, b(ctx, m.anchor), audience: ctx.house)

    # Nothing anchored for the household, so no run of its is kept: the
    # one run is her own reading's.
    assert [%{record: %{"splat" => splat}}] = runs(ctx)
    refute splat["audience"]
  end

  test "his statement part a report holds makes no connection", ctx do
    # Filed in the common room, where the conversation is, so the hold is the room's.
    m = %{anchor: bookmark(ctx, "c-1", "the commons, the book")}
    haven = goal(ctx, "Haven")
    part = state(ctx, haven, "the commons, as #{b(ctx, m.anchor)} says")
    :ok = NounBook.import_history(ctx.id)
    goal_c = "#{ctx.slug}:#{haven}"
    assert goal_c in spread(ctx, b(ctx, m.anchor))

    report = %{
      "kind" => "handling",
      "reason" => "wrong_match",
      "subject" => part["id"],
      "account" => "The retrieved part was not the one meant."
    }

    turn = %{turn(ctx, "c-2") | session_key: ctx.key}

    assert {:ok, %{filed: false, preview: p}} =
             Seshat.memory_report(ctx.id, report, ctx.brain, Map.put(turn, :slug, ctx.slug))

    assert {:ok, %{filed: true}} =
             Seshat.memory_report(
               ctx.id,
               Map.put(report, "confirm", p.confirm),
               ctx.brain,
               Map.put(turn, :slug, ctx.slug)
             )

    refute goal_c in spread(ctx, b(ctx, m.anchor))
  end
end
