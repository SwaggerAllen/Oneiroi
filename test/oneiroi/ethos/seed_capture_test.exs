defmodule Oneiroi.Ethos.SeedCaptureTest do
  @moduledoc """
  Seeds in any turn, and change intentions (ethos#25 to #28, brain#176):
  the ten acceptance examples of the task #59 proposal, each a test
  named for its number, run through her tools as a turn runs them, and
  the rules beside them (an intention's targets, its close, and what it
  never is). The tenth, the witness's read, is in
  `OneiroiWeb.CharacterTest`.
  """
  # Sync: reads and writes the event store across streams and moves the clock.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NightPasses
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Ethos
  alias Oneiroi.Ethos.Store
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Ticks

  @day 86_400

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, main} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, id: resident.id, witness: witness, actor: actor, brain: brain, main: main}
  end

  defp turn(ctx, key, ref, mode \\ :chat) do
    %{
      resident_id: ctx.id,
      session_key: key,
      turn_ref: ref,
      started_at: Clock.now(),
      resident: ctx.brain,
      mode: mode
    }
  end

  defp say(ctx, key, ref, words) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [%{role: :assistant, content: words, sent_at: at, actor: ctx.brain}],
        ctx.brain
      )
  end

  defp run(t, name, args), do: Tools.run(name, Jason.encode!(args), t)

  defp habit!(ctx, t, name, words) do
    "Named as habit #" <> n =
      run(t, "habit_define", %{name: name, words: words, stance: "change"})

    n |> String.trim_trailing(".") |> String.to_integer()
  end

  test "1. mid-chat planting: the answer names the seed, which keeps its chat turn and starts at 0 and 0",
       ctx do
    say(ctx, ctx.main, "t-chat", "I keep quoting him word for word.")
    chat = turn(ctx, ctx.main, "t-chat")

    assert run(chat, "seed_plant", %{
             text: "I keep reaching for the verbatim over the warm retelling."
           }) == "Planted seed #1."

    opened = run(chat, "seed_open", %{number: 1})
    assert opened =~ "Seed #1 (open)"
    assert opened =~ "Cited 0 time(s) on 0 day(s)."
    assert opened =~ "Planted in turn t-chat"
    # A reference alone, never the turn's words (ethos#25).
    refute opened =~ "word for word"

    assert [%{origin_turn: "t-chat", origin_session: key, citations: 0, days: 0}] =
             Ethos.seeds(ctx.id)

    assert key == ctx.main
  end

  test "2. free-time planting, refused before brain#176, succeeds", ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.actor,
        private: true
      )

    assert "seed_plant" in (ctx.id |> Tools.definitions_for() |> Enum.map(& &1.function.name))

    assert run(turn(ctx, free, "t-free"), "seed_plant", %{text: "I might like the quiet hours."}) ==
             "Planted seed #1."

    assert [%{origin_turn: "t-free", origin_session: ^free}] = Ethos.seeds(ctx.id)
  end

  test "3. planting is not evidence: 0 days that night, no door counts it, a later cite gives 1",
       ctx do
    chat = turn(ctx, ctx.main, "t-ten")
    "Planted seed #1." = run(chat, "seed_plant", %{text: "Andrew, who looks after me"})
    Clock.Fake.advance(12 * 3_600)

    assert [%{citations: 0, days: 0}] = Ethos.seeds(ctx.id)

    # Neither the habit door nor the portrait door counts the planting.
    night = turn(ctx, ctx.main, "t-night", :housekeeping)

    assert run(night, "habit_define", %{
             name: "looks to him",
             words: ["Andrew"],
             stance: "keep",
             seed_number: 1,
             note: "now"
           }) =~ "Not done"

    assert run(night, "seed_graduate", %{
             number: 1,
             to_kind: "portrait",
             to_id: "portraits/andrew.md",
             note: "now"
           }) =~ "Not done"

    # The behaviour pass cites a later moment: one day.
    assert run(night, "seed_cite", %{number: 1, turn: "t-later"}) == "Done."
    assert [%{citations: 1, days: 1, state: "open"}] = Ethos.seeds(ctx.id)
  end

  test "4. found before any citation: a phrase search the turn after, and the lane later the same day",
       ctx do
    chat = turn(ctx, ctx.main, "t-ten")
    "Planted seed #1." = run(chat, "seed_plant", %{text: "I might be a gardener of small things"})
    Clock.Fake.advance(5 * 60)

    assert run(chat, "seed_search", %{phrase: "Gardener of small"}) =~
             "#1 (open) cited on 0 day(s): I might be a gardener of small things"

    assert run(chat, "seed_search", %{phrase: "herons"}) == ~s{No seed of yours holds "herons".}
    assert run(chat, "seed_search", %{phrase: "  "}) =~ "Not done"

    Clock.Fake.advance(5 * 3_600)

    assert %{near_seeds: [1]} =
             Ethos.how_i_act(ctx.id, %{
               text: "the small things in the garden",
               tags: [],
               at: Clock.now(),
               actor: ctx.brain
             })
  end

  test "5. a near duplicate is shown, never blocking; she cites the old one and wilts the new",
       ctx do
    chat = turn(ctx, ctx.main, "t-one")

    "Planted seed #1." =
      run(chat, "seed_plant", %{text: "I might be becoming someone quieter in a crowd"})

    answer = run(chat, "seed_plant", %{text: "I might be becoming quieter"})
    assert answer =~ "Planted seed #2. Near it among your open seeds:"
    assert answer =~ ~s{#1 "I might be becoming someone quieter in a crowd"}
    refute answer =~ "#2 \""

    # At most three, and something far is not named.
    for text <- ["quieter becoming might", "becoming quieter, I might be", "might be quieter"],
        do: run(chat, "seed_plant", %{text: text})

    near = run(chat, "seed_plant", %{text: "I might be becoming quieter still"})
    assert near |> String.split(~r/#\d+ "/) |> length() == 4
    assert run(chat, "seed_plant", %{text: "herons at dusk"}) == "Planted seed #7."

    assert run(chat, "seed_cite", %{number: 1}) == "Done."
    assert run(chat, "seed_wilt", %{number: 2}) == "Done."

    assert [%{number: 1, citations: 1}, %{number: 2, state: "wilted"} | _] = Ethos.seeds(ctx.id)
  end

  test "6. an intention on a habit: open beside it in how I act, the habit untouched, closed as acted by the change",
       ctx do
    round = turn(ctx, ctx.main, "t-round")
    h = habit!(ctx, round, "answers too fast", ["question"])
    Clock.Fake.advance(60)

    answer =
      run(round, "intention_record", %{
        target_kind: "habit",
        target: h,
        text: "I want to slow down before answering."
      })

    assert answer =~ "Recorded as change intention #1, aimed at habit ##{h}."
    assert [%{state: "open", target_kind: "habit", target_id: id}] = Ethos.intentions(ctx.id)
    assert id == to_string(h)

    %{text: section} =
      Ethos.how_i_act(ctx.id, %{text: "a question for you", tags: [], at: Clock.now()})

    assert section =~ "answers too fast"

    assert section =~
             ~s{I mean to change this: intention #1, "I want to slow down before answering."}

    assert run(round, "habit_list", %{}) =~ "(open change intention #1: I want to slow down"

    # The habit itself does not change.
    assert [%{revisions: 0, name: "answers too fast"}] = Ethos.habits(ctx.id)

    # Acted names a change that exists: nothing yet.
    assert run(round, "intention_close", %{number: 1, as: "acted", change: h}) =~
             "Not done: No change to habit ##{h} since the intention was recorded."

    Clock.Fake.advance(60)
    h2 = habit!(ctx, round, "pauses before answering", ["question"])

    assert run(round, "intention_close", %{number: 1, as: "acted", change: h2, note: "done"}) ==
             "Change intention #1 closed as acted."

    assert [%{state: "acted", acted_kind: "habit", acted_id: acted, note: "done"}] =
             Ethos.intentions(ctx.id)

    assert acted == to_string(h2)

    # Closed once; nothing shows beside the habit any more.
    assert run(round, "intention_close", %{number: 1, as: "dropped", note: "x"}) =~ "Not done"
    refute run(round, "habit_list", %{}) =~ "open change intention"
  end

  test "7. an intention aimed at what does not exist is refused, naming it, and nothing is written",
       ctx do
    chat = turn(ctx, ctx.main, "t-x")

    for {kind, target} <- [{"habit", 999}, {"seed", 4}, {"soul", 7}, {"position", 3}] do
      answer = run(chat, "intention_record", %{target_kind: kind, target: target, text: "change"})
      assert answer =~ "Not done: #{String.capitalize(kind)} ##{target} does not resolve."
    end

    assert run(chat, "intention_record", %{target_kind: "mood", target: 1, text: "x"}) =~
             "Not done"

    assert Ethos.intentions(ctx.id) == []

    # No number was burned: the first one recorded is #1.
    h = habit!(ctx, chat, "hurries", ["late"])

    assert run(chat, "intention_record", %{target_kind: "habit", target: h, text: "slower"}) =~
             "change intention #1,"
  end

  test "8. night after day: the behaviour pass sees the day's seed with its origin, and cites it",
       ctx do
    day = Ticks.local_day(Schedules.local_now(ctx.id))

    {:ok, _} =
      Seshat.scene_write(
        ctx.id,
        %{
          "day" => day,
          "title" => "Notes",
          "from_turn" => "t-eleven",
          "to_turn" => "t-eleven",
          "summary" => "I wrote my notes early again.",
          "people" => [],
          "register" => "hers",
          "final" => true
        },
        ctx.brain
      )

    chat = turn(ctx, ctx.main, "t-eleven")
    "Planted seed #1." = run(chat, "seed_plant", %{text: "I write my notes early"})

    assert {:ok, note} = NightPasses.note(ctx.id, "behaviour", day, 1)
    assert note =~ "- seed #1 (open), planted in turn t-eleven: I write my notes early"
    assert note =~ "cite it rather than plant a copy"
    refute note =~ "Planting is this pass's alone"

    night = turn(ctx, ctx.main, "t-night", :housekeeping)
    assert run(night, "seed_cite", %{number: 1, turn: "t-eleven"}) == "Done."
    assert [%{number: 1, citations: 1, days: 1}] = Ethos.seeds(ctx.id)

    # The people pass names them too, beside its journal rows.
    _ = Oneiroi.Sunna.open_day(ctx.id, day, ctx.brain)
    {:ok, _} = Seshat.journal_add(ctx.id, day, "note", "Read Enrai's notes.", ctx.brain)
    assert {:ok, people} = NightPasses.note(ctx.id, "people", day, 1)
    assert people =~ "planted in turn t-eleven"
  end

  test "9. nothing fades: an open seed uncited for thirty days is listed, found and near", ctx do
    chat = turn(ctx, ctx.main, "t-old")
    "Planted seed #1." = run(chat, "seed_plant", %{text: "I might be a patient reader"})

    for _ <- 1..30, do: Clock.Fake.advance(@day)

    assert run(chat, "seed_list", %{}) =~
             "#1 (open) cited on 0 day(s): I might be a patient reader"

    assert run(chat, "seed_search", %{phrase: "patient reader"}) =~ "#1 (open)"

    assert %{near_seeds: [1]} =
             Ethos.how_i_act(ctx.id, %{
               text: "a patient reader of long books",
               tags: [],
               at: Clock.now(),
               actor: ctx.brain
             })

    # It leaves the lane by wilting alone.
    "Done." = run(chat, "seed_wilt", %{number: 1})

    assert %{near_seeds: []} =
             Ethos.how_i_act(ctx.id, %{
               text: "a patient reader of long books",
               tags: [],
               at: Clock.now(),
               actor: ctx.brain
             })

    assert run(chat, "seed_search", %{phrase: "patient reader"}) =~ "#1 (wilted)"
  end

  test "an intention on a seed: beside it in the list and the opened seed; acted by the seed's own close",
       ctx do
    chat = turn(ctx, ctx.main, "t-s")
    "Planted seed #1." = run(chat, "seed_plant", %{text: "I might be too careful"})
    Clock.Fake.advance(60)

    assert run(chat, "intention_record", %{target_kind: "seed", target: 1, text: "less careful"}) =~
             "change intention #1"

    assert run(chat, "seed_list", %{}) =~ "(open change intention #1: less careful)"
    assert run(chat, "seed_open", %{number: 1}) =~ "Change intention #1 (open) on seed #1"
    assert run(chat, "seed_open", %{number: 9}) =~ "Not done: You have no seed #9."

    # Never in the lane, never a citation, never the seed's change.
    assert Ethos.refresh_lane(ctx.id, ctx.brain) |> elem(0) == :ok

    assert Enum.map(Scope.resident(ctx.id, &Store.vectors/0), & &1.kind) == ["seed"]

    assert [%{citations: 0, state: "open"}] = Ethos.seeds(ctx.id)

    assert run(chat, "intention_close", %{number: 1, as: "acted"}) =~ "Not done"
    Clock.Fake.advance(60)
    "Done." = run(chat, "seed_wilt", %{number: 1})
    assert run(chat, "intention_close", %{number: 1, as: "acted"}) =~ "closed as acted"
    assert [%{state: "acted", acted_kind: "seed", acted_id: "1"}] = Ethos.intentions(ctx.id)

    # A closed seed takes no new intention.
    assert run(chat, "intention_record", %{target_kind: "seed", target: 1, text: "again"}) =~
             "Not done: Seed #1 does not resolve."
  end

  test "an intention on a position is resolved by the brain, and acted by the one that replaced it",
       ctx do
    chat = turn(ctx, ctx.main, "t-p")
    ctx_turn = %{session_key: ctx.main, turn_ref: "t-p"}
    {:ok, 1} = Eunomia.take_position(ctx.id, "Tea before coffee.", ctx_turn, ctx.brain)
    Clock.Fake.advance(60)

    assert run(chat, "intention_record", %{
             target_kind: "position",
             target: 1,
             text: "rethink tea"
           }) =~
             "change intention #1"

    assert run(chat, "intention_close", %{number: 1, as: "acted", change: 1}) =~
             "Not done: No position replacing position #1"

    Clock.Fake.advance(60)
    {:ok, 2} = Eunomia.replace_position(ctx.id, 1, "Coffee, then tea.", ctx_turn, ctx.brain)

    assert run(chat, "intention_close", %{number: 1, as: "acted", change: 2}) ==
             "Change intention #1 closed as acted."

    assert run(chat, "intention_list", %{}) =~
             "Change intention #1 (acted, by position #2) on position #1: rethink tea [recorded in turn t-p]"
  end

  test "dropped takes a note; only she records and closes; nothing closes one by inference",
       ctx do
    chat = turn(ctx, ctx.main, "t-d")
    h = habit!(ctx, chat, "skims", ["read"])
    Clock.Fake.advance(60)
    {:ok, 1} = Ethos.record_intention(ctx.id, "habit", h, "read slowly", ctx.brain, nil)

    assert {:error, %Ethos.Error{kind: :ethos_not_the_resident}} =
             Ethos.record_intention(ctx.id, "habit", h, "his wish", ctx.actor, nil)

    assert {:error, %Ethos.Error{kind: :ethos_not_the_resident}} =
             Ethos.drop_intention(ctx.id, 1, "his note", ctx.actor)

    assert run(chat, "intention_close", %{number: 1, as: "dropped"}) =~ "Not done"
    assert run(chat, "intention_close", %{number: 1, as: "dropped", note: " "}) =~ "Not done"
    assert run(chat, "intention_close", %{number: 1, as: "later"}) =~ "Not done"

    # The habit's change alone does not close it.
    Clock.Fake.advance(60)

    :ok =
      Ethos.change_habit(
        ctx.id,
        h,
        %{name: "reads slowly", trigger: %{"words" => ["read"]}},
        ctx.brain
      )

    # The stance it left out is kept (ethos#29; task #71's example 16):
    # before, an omitted stance became keep, and this test hid the flip.
    assert [%{stance: "change", name: "reads slowly"}] = Ethos.habits(ctx.id)

    assert [%{state: "open"}] = Ethos.intentions(ctx.id)

    assert run(chat, "intention_close", %{
             number: 1,
             as: "dropped",
             note: "it took care of itself"
           }) ==
             "Change intention #1 dropped."

    assert [%{state: "dropped", note: "it took care of itself", acted_kind: nil}] =
             Ethos.intentions(ctx.id)

    assert run(chat, "intention_close", %{number: 2, as: "dropped", note: "x"}) =~ "Not done"
  end

  test "an intention on a soul line: a live line resolves, and a reword since acts on it" do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, id} =
      AgathosDaimon.create(
        "Wren",
        "wren-#{System.unique_integer([:positive])}",
        witness.id,
        andrew
      )

    :ok =
      AgathosDaimon.write_file(
        id,
        "SOUL.md",
        "# Soul\n\n## Who I am\n\nI'm Wren.\n\nI keep a garden.",
        %{},
        andrew
      )

    Fixtures.agreed!(id, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)
    on_exit(fn -> Fake.clear(for: id) end)
    {:ok, _} = Oneiroi.Brain.turn(id, key, "hi", andrew)
    Clock.Fake.advance(3_600)
    wren = Actor.new(:resident, id)

    assert {:error, %Ethos.Error{kind: :ethos_intention_target_absent}} =
             Ethos.record_intention(id, "soul", 9, "x", wren, nil)

    {:ok, 1} = Ethos.record_intention(id, "soul", 2, "a wilder garden", wren, nil)

    assert {:error, %Ethos.Error{kind: :ethos_intention_change_absent}} =
             Ethos.act_intention(id, 1, nil, nil, wren)

    Clock.Fake.advance(3_600)

    {:ok, _} =
      AgathosDaimon.edit_soul_line(
        id,
        "reword",
        %{number: 2, text: "I keep a wild garden."},
        wren
      )

    assert :ok = Ethos.act_intention(id, 1, nil, nil, wren)
    assert [%{state: "acted", acted_kind: "soul", acted_id: "2"}] = Ethos.intentions(id)
  end
end
