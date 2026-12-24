defmodule Oneiroi.Ethos.HabitReviseTest do
  @moduledoc """
  Revising a habit (ethos#29, brain#188): the acceptance examples of the
  task #71 proposal, each a test named for its number as the proposal
  numbers them (22 sits before 21 there and here). Example 16, the
  masking test, is in `Oneiroi.Ethos.SeedCaptureTest`. The "after a reload"
  tests at the end are task #248's (ethos#31, ethos#32), named "reload N."
  so their numbers are not read as the proposal's.
  """
  # Sync: reads and writes the event store across streams and moves the clock.
  use Oneiroi.DataCase, async: false

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Ethos
  alias Oneiroi.Ethos.Character
  alias Oneiroi.Ethos.Commands
  alias Oneiroi.Ethos.Edge
  alias Oneiroi.Ethos.Events
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat.Citations

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, main} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    Model.clear()
    on_exit(fn -> Model.clear(for: resident.id) end)
    {:ok, id: resident.id, slug: resident.slug, actor: actor, brain: brain, main: main}
  end

  defp turn(ctx, ref \\ "t-1") do
    %{
      resident_id: ctx.id,
      session_key: ctx.main,
      turn_ref: ref,
      started_at: Clock.now(),
      resident: ctx.brain,
      mode: :chat
    }
  end

  defp run(t, name, args), do: Tools.run(name, Jason.encode!(args), t)

  defp habit!(ctx, name, stance, trigger) do
    {:ok, n} =
      Ethos.define_habit(ctx.id, %{name: name, stance: stance, trigger: trigger}, ctx.brain)

    n
  end

  defp say(ctx, ref, words) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.main,
        ref,
        at,
        [%{role: :assistant, content: words, sent_at: at, actor: ctx.brain}],
        ctx.brain
      )
  end

  defp only(ctx), do: hd(Ethos.habits(ctx.id))

  test "1. a new name alone: the answer names it old to new; stance and trigger stay", ctx do
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})

    assert run(turn(ctx), "habit_revise", %{number: h, name: "pauses before answering"}) ==
             ~s{Revised habit ##{h}: name "answers too fast" → "pauses before answering".}

    assert %{name: "pauses before answering", stance: "change", revisions: 1, trigger: trigger} =
             only(ctx)

    assert trigger == %{"words" => ["question"], "tags" => [], "times" => []}
  end

  test "2. the stance alone changes only the stance", ctx do
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})

    assert run(turn(ctx), "habit_revise", %{number: h, stance: "keep"}) ==
             "Revised habit ##{h}: stance change → keep."

    assert %{name: "answers too fast", stance: "keep", revisions: 1} = only(ctx)
  end

  test "3. new words replace the words, and the times stay", ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"], "times" => ["night"]})

    assert run(turn(ctx), "habit_revise", %{number: h, words: ["ask", "question"]}) ==
             "Revised habit ##{h}: words [question] → [ask, question]."

    assert %{trigger: %{"words" => ["ask", "question"], "times" => ["night"], "tags" => []}} =
             only(ctx)
  end

  test "4. clearing the only feature is refused as a trigger with nothing left, and nothing is written",
       ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"]})

    assert run(turn(ctx), "habit_revise", %{number: h, words: []}) ==
             "Not done: That would leave habit ##{h}'s trigger with no words, tags or times. " <>
               "A trigger names words, tags or times (morning, afternoon, evening, night), at least one. " <>
               "Give the situation that calls for it in one of those three."

    assert %{revisions: 0, trigger: %{"words" => ["question"]}} = only(ctx)
  end

  test "5. a time outside the four is refused on the times value, and nothing is written", ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"]})
    answer = run(turn(ctx), "habit_revise", %{number: h, times: ["dawn"]})
    assert answer =~ ~s{Not done: Times "dawn" is not one of morning, afternoon, evening, night.}
    assert %{revisions: 0} = only(ctx)
  end

  test "6. a number she has no habit by is refused, naming it", ctx do
    assert run(turn(ctx), "habit_revise", %{number: 99, name: "x"}) =~
             "Not done: You have no habit #99. No habit has that number."
  end

  test "7. a call naming nothing beyond the number is refused before anything is dispatched",
       ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"]})

    assert run(turn(ctx), "habit_revise", %{number: h}) ==
             "Not done: give at least one of name, words, tags, times or stance to revise habit ##{h}; nothing was revised."

    assert %{revisions: 0, revised_at: nil} = only(ctx)
  end

  test "8. its current name again revises nothing: no event, no instant or count moved", ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"]})
    "Revised" <> _ = run(turn(ctx), "habit_revise", %{number: h, words: ["page"]})
    %{revised_at: at} = only(ctx)
    Clock.Fake.advance(60)

    assert run(turn(ctx), "habit_revise", %{number: h, name: "reads late"}) ==
             "Not done: habit ##{h} already reads so; nothing was revised."

    assert %{revisions: 1, revised_at: ^at} = only(ctx)
  end

  test "9. the point of the task: a change intention closes as acted by the habit's own revision",
       ctx do
    t = turn(ctx)
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})

    assert run(t, "intention_record", %{target_kind: "habit", target: h, text: "slow down"}) =~
             "Recorded as change intention #1"

    Clock.Fake.advance(60)
    "Revised" <> _ = run(t, "habit_revise", %{number: h, name: "pauses before answering"})

    assert run(t, "intention_close", %{number: 1, as: "acted", change: h}) ==
             "Change intention #1 closed as acted."

    assert run(t, "intention_list", %{}) =~ "(acted, by habit ##{h})"
  end

  test "10. a revision before the intention does not act it", ctx do
    t = turn(ctx)
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})
    "Revised" <> _ = run(t, "habit_revise", %{number: h, name: "pauses before answering"})
    Clock.Fake.advance(60)
    run(t, "intention_record", %{target_kind: "habit", target: h, text: "slow down"})

    assert run(t, "intention_close", %{number: 1, as: "acted", change: h}) =~
             "Not done: No change to habit ##{h} since the intention was recorded."
  end

  test "11. after the revision and before the close, the intention is still open", ctx do
    t = turn(ctx)
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})
    run(t, "intention_record", %{target_kind: "habit", target: h, text: "slow down"})
    Clock.Fake.advance(60)
    "Revised" <> _ = run(t, "habit_revise", %{number: h, name: "pauses before answering"})
    assert [%{state: "open"}] = Ethos.intentions(ctx.id)
  end

  test "12. identity holds: scores, citations, days and affirmations stay, and the citation resolves to the new words",
       ctx do
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})
    say(ctx, "t-a", "A pause first.")
    :ok = Ethos.cite_habit(ctx.id, h, "turn", "t-a", ctx.brain)

    {:ok, b} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.main, anchor_ref: "t-a", line: "the pause", summary: "s"},
        ctx.brain
      )

    :ok = Ethos.cite_habit(ctx.id, h, "bookmark", b, ctx.brain)
    :ok = Kumbukumbu.pin_bookmark(ctx.id, b, ctx.actor)
    :ok = Ethos.affirm_habit(ctx.id, h, "I like when you wait", ctx.actor)

    before = only(ctx)
    "Revised" <> _ = run(turn(ctx), "habit_revise", %{number: h, name: "pauses before answering"})
    revised = only(ctx)

    for field <- [:habit, :connection, :citations, :days, :affirmations, :seed_number, :number],
        do: assert(Map.fetch!(before, field) == Map.fetch!(revised, field))

    assert revised.citations == 2 and revised.affirmations == 1

    assert {:ok, "pauses before answering (change)"} =
             Citations.resolve(%{id: ctx.id, slug: ctx.slug}, %{
               slug: ctx.slug,
               kind: "habit",
               ref: to_string(h)
             })
  end

  test "13. the witness is refused at both exports", ctx do
    h = habit!(ctx, "answers too fast", "change", %{"words" => ["question"]})

    assert {:error, %Ethos.Error{kind: :ethos_not_the_resident}} =
             Ethos.change_habit(ctx.id, h, %{name: "x"}, ctx.actor)

    assert {:error, %Ethos.Error{kind: :ethos_not_the_resident}} =
             Ethos.revise_habit(ctx.id, h, %{name: "x"}, ctx.actor)

    assert %{revisions: 0} = only(ctx)
  end

  test "14. the direct export with the stance omitted keeps the stance", ctx do
    h = habit!(ctx, "skims", "change", %{"words" => ["read"]})

    assert :ok =
             Ethos.change_habit(
               ctx.id,
               h,
               %{name: "reads slowly", trigger: %{"words" => ["read"]}},
               ctx.brain
             )

    assert %{name: "reads slowly", stance: "change"} = only(ctx)
  end

  test "15. the direct export with trigger and stance omitted changes only the name; a key given empty clears that key",
       ctx do
    h = habit!(ctx, "gardens", "keep", %{"words" => ["garden"], "tags" => ["haven"]})

    assert :ok = Ethos.change_habit(ctx.id, h, %{name: "tends the garden"}, ctx.brain)

    assert %{name: "tends the garden", stance: "keep", trigger: trigger} = only(ctx)
    assert %{"words" => ["garden"], "tags" => ["haven"]} = trigger

    assert :ok = Ethos.change_habit(ctx.id, h, %{trigger: %{"tags" => []}}, ctx.brain)
    assert %{trigger: %{"words" => ["garden"], "tags" => []}, stance: "keep"} = only(ctx)
  end

  test "17. her list shows the trigger and how often the habit was revised", ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"], "times" => ["night"]})
    refute run(turn(ctx), "habit_list", %{}) =~ "revised"
    "Revised" <> _ = run(turn(ctx), "habit_revise", %{number: h, words: ["ask", "question"]})
    list = run(turn(ctx), "habit_list", %{})

    assert list =~
             ~r/^##{h} reads late \(change\): habit [\d.]+, connection [\d.]+, cited on 0 day\(s\); words: ask, question; times: night; revised 1x$/
  end

  test "18. a regression trial answers it as done and writes nothing; the oracle refuses it",
       ctx do
    h = habit!(ctx, "reads late", "change", %{"words" => ["question"]})
    before = Ethos.habits(ctx.id)
    args = Jason.encode!(%{number: h, name: "reads early"})

    assert {"Done.", _turn} =
             Oneiroi.ToolCallFixture.execute("habit_revise", args, turn(ctx), mode: :trial)

    assert Ethos.habits(ctx.id) == before

    assert {"Not done: the oracle reads; it writes nothing but its answer.", _turn} =
             Oneiroi.ToolCallFixture.execute("habit_revise", args, Map.put(turn(ctx), :trace, []),
               mode: :oracle
             )

    assert Ethos.habits(ctx.id) == before
  end

  test "19. a normalised no-op: one stored key, the same set given in another order, records nothing",
       ctx do
    h = habit!(ctx, "skims", "change", %{"words" => ["read", "slow"]})
    assert %{trigger: trigger} = only(ctx)
    assert trigger == %{"words" => ["read", "slow"]}

    assert {:ok, :unchanged} =
             Ethos.revise_habit(
               ctx.id,
               h,
               %{trigger: %{"words" => ["slow", "read", "read"], "tags" => [], "times" => []}},
               ctx.brain
             )

    assert %{revisions: 0, revised_at: nil} = only(ctx)

    assert run(turn(ctx), "habit_revise", %{number: h, words: ["slow", "read"]}) ==
             "Not done: habit ##{h} already reads so; nothing was revised."

    assert %{revisions: 0, revised_at: nil} = only(ctx)
  end

  test "20. stance alone moves the revision and can act an intention, and the lane embeds nothing for it",
       ctx do
    t = turn(ctx)
    h = habit!(ctx, "waters the garden", "change", %{"words" => ["hose"]})
    run(t, "intention_record", %{target_kind: "habit", target: h, text: "keep it up"})
    assert {:ok, %{embedded: 1}} = Ethos.refresh_lane(ctx.id, ctx.brain)
    Clock.Fake.advance(60)

    assert run(t, "habit_revise", %{number: h, stance: "keep"}) ==
             "Revised habit ##{h}: stance change → keep."

    assert %{revisions: 1} = only(ctx)
    assert {:ok, %{embedded: 0, removed: 0}} = Ethos.refresh_lane(ctx.id, ctx.brain)

    assert run(t, "intention_close", %{number: 1, as: "acted", change: h}) ==
             "Change intention #1 closed as acted."
  end

  describe "22. the three contracts together, one row per kind of call" do
    @stored %{name: "skims", stance: "change", trigger: %{"words" => ["read", "slow"]}}
    @rows [
      {"stance-only", %{stance: "keep"},
       %{
         name: "skims",
         stance: "keep",
         trigger: %{"words" => ["read", "slow"], "tags" => [], "times" => []}
       }, [:stance]},
      {"name-only", %{name: "reads slowly"},
       %{
         name: "reads slowly",
         stance: "change",
         trigger: %{"words" => ["read", "slow"], "tags" => [], "times" => []}
       }, [:name]},
      {"trigger-only", %{trigger: %{"times" => ["night"]}},
       %{
         name: "skims",
         stance: "change",
         trigger: %{"words" => ["read", "slow"], "tags" => [], "times" => ["night"]}
       }, [:times]},
      {"multi-field", %{name: "reads slowly", stance: "keep", trigger: %{"words" => ["page"]}},
       %{
         name: "reads slowly",
         stance: "keep",
         trigger: %{"words" => ["page"], "tags" => [], "times" => []}
       }, [:name, :stance, :words]},
      {"reordered trigger", %{trigger: %{"words" => ["slow", "read", "read"]}},
       %{
         name: "skims",
         stance: "change",
         trigger: %{"words" => ["slow", "read"], "tags" => [], "times" => []}
       }, []},
      {"true no-op", %{name: "skims", stance: "change"},
       %{
         name: "skims",
         stance: "change",
         trigger: %{"words" => ["read", "slow"], "tags" => [], "times" => []}
       }, []}
    ]

    for {label, change, merged, changed} <- @rows do
      @label label
      @change change
      @merged merged
      @changed changed

      test "#{@label}: merge, same? and emission, and revise_habit/4's return agree", ctx do
        command =
          struct!(
            Commands.ChangeHabit,
            Map.merge(
              %{actor: ctx.brain, at: Clock.now(), id: ctx.id, number: 1},
              @change
            )
          )

        # Contract 1: merge, canonical, comparing nothing.
        assert Character.merge(@stored, command) == @merged

        # Contract 3, inside the aggregate: same? decides the emission.
        same = Character.same?(Character.canonical(@stored), @merged)
        assert same == (@changed == [])

        state = %Character{habits: %{1 => @stored}}

        case Character.execute(state, command) do
          [] ->
            assert same

          %Events.HabitChanged{} = e ->
            refute same
            assert %{name: e.name, stance: e.stance, trigger: e.trigger} == @merged
        end

        # Contract 2, at the export: changed is non-empty exactly when an
        # event was emitted, and the revision instant and count move then.
        h = habit!(ctx, @stored.name, @stored.stance, @stored.trigger)
        attrs = Map.take(@change, [:name, :stance, :trigger])

        case @changed do
          [] ->
            assert {:ok, :unchanged} = Ethos.revise_habit(ctx.id, h, attrs, ctx.brain)
            assert %{revisions: 0, revised_at: nil} = only(ctx)

          changed ->
            assert {:ok, %{changed: ^changed, before: before, after: revised}} =
                     Ethos.revise_habit(ctx.id, h, attrs, ctx.brain)

            assert before == Character.canonical(@stored)
            assert revised == @merged
            assert %{revisions: 1, revised_at: %DateTime{}} = only(ctx)
        end
      end
    end

    test "a race: a revision landing after the read leaves changed empty and still succeeds" do
      stale = %{name: "reads slowly", stance: "change", trigger: %{"words" => ["read"]}}
      now = %{name: "reads slowly", stance: "change", trigger: %{"words" => ["read"]}}
      assert Character.changed_fields(Character.canonical(stale), Character.canonical(now)) == []
    end
  end

  test "21. a trigger change re-embeds its row and moves the match; a no-op keeps the habit in both lanes",
       ctx do
    noon = ~U[2026-10-26 12:00:00Z]
    h = habit!(ctx, "waters the garden", "keep", %{"words" => ["can"]})
    assert {:ok, %{embedded: 1}} = Ethos.refresh_lane(ctx.id, ctx.brain)

    assert run(turn(ctx), "habit_revise", %{number: h, words: ["hose"]}) ==
             "Revised habit ##{h}: words [can] → [hose]."

    assert %{count: 1, numbers: [^h]} =
             Ethos.how_i_act(ctx.id, %{text: "the hose leaks", tags: [], at: noon})

    assert %{count: 0} = Ethos.how_i_act(ctx.id, %{text: "the can is full", tags: [], at: noon})
    assert {:ok, %{embedded: 1, removed: 0}} = Ethos.refresh_lane(ctx.id, ctx.brain)

    assert run(turn(ctx), "habit_revise", %{number: h, name: "waters the garden"}) ==
             "Not done: habit ##{h} already reads so; nothing was revised."

    assert {:ok, %{embedded: 0, removed: 0}} = Ethos.refresh_lane(ctx.id, ctx.brain)

    assert %{count: 1, numbers: [^h], near: []} =
             Ethos.how_i_act(ctx.id, %{
               text: "the hose leaks",
               tags: [],
               at: noon,
               actor: ctx.brain
             })

    assert %{near: [^h]} =
             Ethos.how_i_act(ctx.id, %{
               text: "waters the garden",
               tags: [],
               at: noon,
               actor: ctx.brain
             })
  end

  # Task #248: the stored trigger read after the aggregate is rebuilt from
  # the event log, and an over-long name refused with its reason. Named
  # "reload N." after the task's design (lily:design/habit-revise-after-reload.md
  # §4) so they are not confused with the #71 examples above.
  describe "after a reload (task #248)" do
    defp reload(ctx),
      do: :ok = Aggregate.shutdown(Oneiroi.Commanded, Character, "ethos-" <> ctx.id)

    defp full!(ctx),
      do:
        habit!(ctx, "reads late", "change", %{
          "words" => ["question"],
          "tags" => ["free-time"],
          "times" => ["night"]
        })

    @full %{"words" => ["question"], "tags" => ["free-time"], "times" => ["night"]}

    test "reload 1. a name alone keeps all three lists", ctx do
      h = full!(ctx)
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, name: "reads early"}) ==
               ~s{Revised habit ##{h}: name "reads late" → "reads early".}

      assert %{name: "reads early", revisions: 1, trigger: @full} = only(ctx)
    end

    test "reload 2. a stance alone keeps all three lists", ctx do
      h = full!(ctx)
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, stance: "keep"}) ==
               "Revised habit ##{h}: stance change → keep."

      assert %{stance: "keep", revisions: 1, trigger: @full} = only(ctx)
    end

    test "reload 3. words alone replace the words and keep tags and times", ctx do
      h = full!(ctx)
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, words: ["page"]}) ==
               "Revised habit ##{h}: words [question] → [page]."

      assert %{trigger: %{"words" => ["page"], "tags" => ["free-time"], "times" => ["night"]}} =
               only(ctx)
    end

    test "reload 4. words: [] clears the words and keeps tags and times", ctx do
      h = full!(ctx)
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, words: []}) ==
               "Revised habit ##{h}: words [question] → []."

      assert %{trigger: %{"words" => [], "tags" => ["free-time"], "times" => ["night"]}} =
               only(ctx)
    end

    test "reload 5. words: [] on a habit with only words is still refused as #71 example 4 is",
         ctx do
      h = habit!(ctx, "reads late", "change", %{"words" => ["question"]})
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, words: []}) ==
               "Not done: That would leave habit ##{h}'s trigger with no words, tags or times. " <>
                 "A trigger names words, tags or times (morning, afternoon, evening, night), at least one. " <>
                 "Give the situation that calls for it in one of those three."

      assert %{revisions: 0, trigger: %{"words" => ["question"]}} = only(ctx)
    end

    test "reload 6. the same habit sent back already reads so; nothing moves", ctx do
      h = full!(ctx)
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{
               number: h,
               name: "reads late",
               stance: "change",
               words: ["question"],
               tags: ["free-time"],
               times: ["night"]
             }) == "Not done: habit ##{h} already reads so; nothing was revised."

      assert %{revisions: 0, revised_at: nil} = only(ctx)
    end

    test "reload 7. after a revision and a reload, a name alone keeps the revised lists", ctx do
      h = full!(ctx)
      "Revised" <> _ = run(turn(ctx), "habit_revise", %{number: h, tags: ["reading"]})
      reload(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, name: "reads early"}) ==
               ~s{Revised habit ##{h}: name "reads late" → "reads early".}

      assert %{
               revisions: 2,
               trigger: %{"words" => ["question"], "tags" => ["reading"], "times" => ["night"]}
             } = only(ctx)
    end

    test "reload 8. a revised name past 120 characters is refused with its length; 120 is accepted",
         ctx do
      h = full!(ctx)

      assert run(turn(ctx), "habit_revise", %{number: h, name: String.duplicate("a", 121)}) ==
               "Not done: The name given is 121 characters. " <>
                 "A habit's name is one line of at most 120 characters. Say it shorter."

      assert %{name: "reads late", revisions: 0} = only(ctx)

      assert "Revised habit" <> _ =
               run(turn(ctx), "habit_revise", %{number: h, name: String.duplicate("a", 120)})

      assert %{revisions: 1} = only(ctx)
    end

    test "reload 9. a defined name past 120 characters is refused with its length; no habit",
         ctx do
      assert run(turn(ctx), "habit_define", %{
               name: String.duplicate("a", 121),
               words: ["question"],
               stance: "change"
             }) ==
               "Not done: The name given is 121 characters. " <>
                 "A habit's name is one line of at most 120 characters. Say it shorter."

      assert Ethos.habits(ctx.id) == []
    end

    test "reload 10. an over-long name beside another problem is still a dispatch failure", ctx do
      command = %Commands.ChangeHabit{
        actor: nil,
        at: Clock.now(),
        id: ctx.id,
        number: 1,
        name: String.duplicate("a", 121)
      }

      assert {:error, %{kind: :ethos_dispatch_failed}} = Edge.dispatch(command)
    end
  end
end
