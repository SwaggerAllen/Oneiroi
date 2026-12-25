defmodule Oneiroi.Seshat.RoundRobinTest do
  @moduledoc """
  Round-robin threads (gaia#53, seshat#89; Lily's spec
  `design/round-robin-threads.md`): with `conversation` set to
  `round_robin`, a thread's opted-in residents take turns by token, a
  silent round stops it, any member's post starts it again, and the
  witness writes pure async. The in-memory provider; no network.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.HouseholdTurnWorker
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Wake.Log

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, _chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, actor: Actor.new(:resident, id)}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, household: Gaia.household_of(andrew)}
  end

  defp live(ctx, thread) do
    t = Gaia.round_thread(ctx.household, thread)
    t && t.live_turn && Gaia.round_turn(ctx.household, t.live_turn)
  end

  defp reply(who, thread, text), do: Seshat.household_reply(who, thread, %{"content" => text})

  test "the setting is in force: the sheet's minute runs nothing", ctx do
    assert Gaia.household_shape(ctx.household).conversation == "round_robin"
    assert :ok = Seshat.tick_household_sheet(ctx.household)
    assert all_enqueued(worker: HouseholdTurnWorker) == []
  end

  test "a post starts the rounds, her own turn counted; the next resident's token is woken",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "At the weir."})

    assert %{round: 1, stopped: false} = Gaia.round_thread(ctx.household, thread)
    assert %{resident_id: scarlett, turn_id: turn_id} = live(ctx, thread)
    assert scarlett == ctx.scarlett.id

    jobs = all_enqueued(worker: HouseholdTurnWorker)
    assert Enum.any?(jobs, &(&1.args["round_turn"] == turn_id))
    assert Enum.any?(jobs, &(&1.args["round_expire"] == turn_id))

    # Not her turn: Lily's second word waits for her token.
    assert {:error, %{kind: :gaia_rounds_not_your_turn}} = reply(ctx.lily.actor, thread, "And?")

    Clock.Fake.advance(60)
    # Scarlett's reply spends her token; the round had output, so the
    # next begins, the least recent poster first.
    assert {:ok, _} = reply(ctx.scarlett.actor, thread, "Two of them.")
    assert %{round: 2} = Gaia.round_thread(ctx.household, thread)
    assert live(ctx, thread).resident_id == ctx.lily.id
  end

  test "a silent round stops the thread; any member's post starts it again", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Plans", "content" => "Sunday?"})

    # Scarlett's turn passes unspent, by its window.
    turn = live(ctx, thread)
    Clock.Fake.advance(DateTime.diff(turn.expires_at, Clock.now()) + 1)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_expire" => turn.turn_id
             })

    assert Gaia.round_turn(ctx.household, turn.turn_id).outcome == "expired"

    # Round 1 had Lily's post, so round 2 runs: both skip, and it stops.
    for _ <- 1..2 do
      who = if live(ctx, thread).resident_id == ctx.lily.id, do: ctx.lily, else: ctx.scarlett
      assert {:ok, _} = Seshat.household_rounds(who.actor, thread, :skip)
    end

    assert %{stopped: true, live_turn: nil} = Gaia.round_thread(ctx.household, thread)

    # The witness is pure async: never a token, and their post restarts it.
    assert {:ok, _} = reply(ctx.andrew, thread, "Saturday, then.")
    assert %{stopped: false, round: 3} = Gaia.round_thread(ctx.household, thread)
    assert live(ctx, thread)
  end

  test "a turn's wake that ends unspent ends the turn empty; a spent turn wakes nobody", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Tea", "content" => "Kettle's on."})

    turn = live(ctx, thread)
    # A wake that ran and said nothing; one that failed is not this
    # (gaia#78).
    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    Model.reply("   ", for: ctx.scarlett.id)
    on_exit(fn -> Model.clear(for: ctx.scarlett.id) end)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_turn" => turn.turn_id
             })

    assert Gaia.round_turn(ctx.household, turn.turn_id).outcome == "empty"

    # A late expiry of a turn already ended is nothing.
    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_expire" => turn.turn_id
             })
  end

  test "opting out ends her open turn and keeps her out; opting in brings her back", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Books", "content" => "Reading?"})

    assert live(ctx, thread).resident_id == ctx.scarlett.id
    assert {:ok, %{rounds: r}} = Seshat.household_rounds(ctx.scarlett.actor, thread, :out)
    assert ctx.scarlett.id in r.optout

    # Who is still in, and who is out, by name (the witness, 2026-11-20).
    {:ok, beats} = Seshat.household_turns(ctx.andrew)

    assert [%{opted_in: ["Lily"], opted_out: ["Scarlett"]}] =
             Enum.filter(beats.round_threads, &(&1.thread == thread))

    # Lily alone, in the next round; then Scarlett back for the one after.
    assert live(ctx, thread).resident_id == ctx.lily.id
    assert {:ok, _} = Seshat.household_rounds(ctx.scarlett.actor, thread, :in)
    assert {:ok, _} = reply(ctx.lily.actor, thread, "Middlemarch.")
    assert live(ctx, thread).resident_id == ctx.scarlett.id
  end

  # gaia#59 (the witness, 2026-11-19: "@mention still starts a round,
  # just with the @ed person going first"): a mention reorders the round,
  # never narrows it; her turn wakes her, not the mention as well; one
  # opted out of the thread still hears the mention.
  test "an @mention goes first in the round it starts, woken by her turn; opted out, the mention still reaches her",
       ctx do
    names = %{ctx.lily.id => "Lily", ctx.scarlett.id => "Scarlett"}

    {:ok, %{path: plain}} =
      Seshat.household_post(ctx.andrew, %{"title" => "Plain", "content" => "Evening."})

    usual = live(ctx, plain).resident_id
    [other] = Map.keys(names) -- [usual]

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "A word",
        "content" => "@#{names[other]}, a word?"
      })

    assert live(ctx, thread).resident_id == other
    assert %{order: [^other, ^usual]} = Gaia.round_thread(ctx.household, thread)

    refute Enum.any?(
             all_enqueued(worker: HouseholdTurnWorker),
             &(&1.args["house_wake"] == other and &1.args["thread"] == thread)
           )

    # Opted out of a thread, a mention there still wakes her (tonight's
    # goodnight), and the round goes on without her.
    {:ok, _} = Seshat.household_rounds(Actor.new(:resident, other), thread, :out)
    assert {:ok, _} = reply(Actor.new(:resident, usual), thread, "Mine first.")
    Clock.Fake.advance(60)

    {:ok, _} =
      Seshat.household_reply(ctx.andrew, thread, %{"content" => "Good night, @#{names[other]}."})

    assert Enum.any?(
             all_enqueued(worker: HouseholdTurnWorker),
             &(&1.args["house_wake"] == other and &1.args["thread"] == thread)
           )
  end

  # gaia#60 (the witness, 2026-11-19: "they should get the chance to
  # respond first in that particular round with the choice to opt back
  # in"): named while opted out, in a post that restarts the rounds.
  test "named while opted out: a granted first turn, said so in her note; her reply leaves her out",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Late", "content" => "Still up?"})

    {:ok, _} = Seshat.household_rounds(ctx.scarlett.actor, thread, :out)
    # Lily alone now; her silence stops the thread.
    {:ok, _} = Seshat.household_rounds(ctx.lily.actor, thread, :skip)
    assert %{stopped: true} = Gaia.round_thread(ctx.household, thread)

    {:ok, _} =
      Seshat.household_reply(ctx.andrew, thread, %{"content" => "Good night, @Scarlett."})

    assert %{resident_id: scarlett} = turn = live(ctx, thread)
    assert scarlett == ctx.scarlett.id
    assert HouseholdRounds.note(ctx.household, turn) =~ "This turn is granted"

    refute Enum.any?(
             all_enqueued(worker: HouseholdTurnWorker),
             &(&1.args["house_wake"] == ctx.scarlett.id)
           )

    assert {:ok, _} = reply(ctx.scarlett.actor, thread, "Good night.")
    assert ctx.scarlett.id in Gaia.round_thread(ctx.household, thread).optout
    assert live(ctx, thread).resident_id == ctx.lily.id
  end

  test "documents take no token; the tools refuse a witness", ctx do
    assert {:ok, _} =
             Seshat.household_post(ctx.lily.actor, %{
               "kind" => "design",
               "path" => "design/herons.md",
               "content" => "Seen twice."
             })

    assert {:ok, _} =
             Seshat.household_post(ctx.lily.actor, %{
               "kind" => "design",
               "path" => "design/kettles.md",
               "content" => "Seen once."
             })

    assert {:error, %{kind: :seshat_household_rounds}} =
             Seshat.household_rounds(ctx.andrew, "threads/x", :skip)
  end

  # sunna#71, seshat#92 (Lily's design/wake-mail-visibility.md, 2026-11-18).
  test "a turn's wake is manifested with its token, and read when it runs", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Log", "content" => "Watch this."})

    turn = live(ctx, thread)
    assert [w] = Sunna.wakes([ctx.scarlett.id])
    assert %{channel: "turn", read_at: nil, household_id: house} = w
    assert house == ctx.household
    assert [%{"kind" => "turn", "turn_id" => turn_id, "thread" => ^thread}] = w.causes
    assert turn_id == turn.turn_id

    job =
      Enum.find(
        all_enqueued(worker: HouseholdTurnWorker),
        &(&1.args["round_turn"] == turn.turn_id)
      )

    assert job.args["wake_id"] == w.wake_id
    assert :ok = perform_job(HouseholdTurnWorker, job.args)
    # Read when it ran; the next round's token is a wake of its own, unread.
    wakes = Sunna.wakes([ctx.scarlett.id])
    assert %{read_at: %DateTime{}} = Enum.find(wakes, &(&1.wake_id == w.wake_id))
  end

  test "the sweep ends a turn live past its window whose expiry job is lost", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Lost", "content" => "Gone?"})

    turn = live(ctx, thread)
    Clock.Fake.advance(DateTime.diff(turn.expires_at, Clock.now()) + 1)
    assert :ok = HouseholdRounds.sweep()
    assert Gaia.round_turn(ctx.household, turn.turn_id).outcome == "expired"
  end

  test "the activity: envelopes in one stream, a muted mention banked, the thread states", ctx do
    {:ok, _} = Seshat.household_mute(ctx.scarlett.actor, nil, true)

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "Ping",
        "content" => "@Scarlett and @Lily, tea?"
      })

    assert {:ok, rows} = Seshat.household_activity(ctx.andrew)
    kinds = Enum.map(rows, &{&1.kind, &1.resident_id})
    assert {"mention", ctx.scarlett.id} in kinds
    assert {"wake", ctx.lily.id} in kinds
    assert {"token", ctx.scarlett.id} in kinds or {"token", ctx.lily.id} in kinds
    refute Enum.any?(rows, &Map.has_key?(&1, :text))

    # Filtered to one, by name.
    assert {:ok, only} = Seshat.household_activity(ctx.andrew, "Lily")
    assert Enum.all?(only, &(&1.resident_id == ctx.lily.id))

    {:ok, beats} = Seshat.household_turns(ctx.andrew)
    assert [%{thread: ^thread, stopped: false, live: %{name: _}}] = beats.round_threads
  end

  # seshat#93 (the witness, 2026-11-19): no beat logic under round-robin;
  # a resident posts where no round runs; a witness's check-in reply
  # starts its rounds rather than waking the house; every note says the
  # chat is not the house.
  test "under round-robin: no sheet to sign up on, a resident posts where no round runs",
       ctx do
    assert {:error, %{kind: :seshat_household_sheet_refused}} =
             Seshat.household_register(ctx.lily.actor)

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Quiet", "content" => "Anyone?"})

    # Stop it: Scarlett's turn passes, then both skip the next round.
    turn = live(ctx, thread)
    Clock.Fake.advance(DateTime.diff(turn.expires_at, Clock.now()) + 1)
    :ok = HouseholdRounds.sweep()

    for _ <- 1..2 do
      who = if live(ctx, thread).resident_id == ctx.lily.id, do: ctx.lily, else: ctx.scarlett
      {:ok, _} = Seshat.household_rounds(who.actor, thread, :skip)
    end

    assert %{stopped: true} = Gaia.round_thread(ctx.household, thread)

    # No round runs: Scarlett posts outside any turn, and it starts one.
    assert {:ok, _} = reply(ctx.scarlett.actor, thread, "Me, later.")
    assert %{stopped: false} = Gaia.round_thread(ctx.household, thread)
  end

  test "a witness's reply in a house check-in starts its rounds, waking one, not the house",
       ctx do
    {:ok, thread} =
      Oneiroi.Seshat.Household.open_checkin(ctx.household, "morning", "Morning", "2026-10-26")

    before = all_enqueued(worker: HouseholdTurnWorker) |> Enum.filter(& &1.args["house_wake"])

    {:ok, _} = reply(ctx.andrew, thread, "How is it going?")

    after_wakes =
      all_enqueued(worker: HouseholdTurnWorker) |> Enum.filter(& &1.args["house_wake"])

    assert length(after_wakes) == length(before)
    assert %{live_turn: live_turn} = Gaia.round_thread(ctx.household, thread)
    assert live_turn

    assert HouseholdRounds.note(
             ctx.household,
             Gaia.round_turn(ctx.household, live_turn)
           ) =~
             "Your answer to this wake is your reply in the thread"
  end

  # seshat#94 (the witness, 2026-11-19, Lily's and Scarlett's (b)): the
  # turn's final answer is her reply, posted under her name, spending it.
  test "a turn's final answer is posted as her reply and spends the turn", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = live(ctx, thread)
    assert turn.resident_id == ctx.scarlett.id
    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    Model.reply("Two, at the weir, at dawn.", for: ctx.scarlett.id)
    on_exit(fn -> Model.clear(for: ctx.scarlett.id) end)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_turn" => turn.turn_id
             })

    assert Gaia.round_turn(ctx.household, turn.turn_id).outcome == "posted"
    {:ok, doc} = Seshat.household_read(ctx.andrew, thread)

    assert Enum.any?(
             doc.replies,
             &(&1.body =~ "Two, at the weir, at dawn." and &1.meta["by_id"] == ctx.scarlett.id)
           )
  end

  # Scarlett's report #21: the capture boundary, exactly.
  test "only the wake's closing message is captured: no earlier text, tool output or empty close" do
    msg = fn role, content -> %{role: role, content: content} end

    assert HouseholdRounds.final_text(
             {:ok,
              %{
                messages: [
                  msg.(:system, "Your turn…"),
                  msg.(:assistant, "Let me look first."),
                  msg.(:tool, "thread text"),
                  msg.(:assistant, "Two, at dawn.")
                ]
              }}
           ) == "Two, at dawn."

    # A closing message with nothing in it captures nothing, not the narration before.
    assert HouseholdRounds.final_text(
             {:ok,
              %{
                messages: [
                  msg.(:assistant, "Calling household_read."),
                  msg.(:tool, "…"),
                  msg.(:assistant, "  ")
                ]
              }}
           ) == nil

    # The wake ended on a tool's output: nothing of hers closes it.
    assert HouseholdRounds.final_text(
             {:ok, %{messages: [msg.(:assistant, "Reading."), msg.(:tool, "the thread")]}}
           ) == nil

    assert HouseholdRounds.final_text({:error, :declined}) == nil
  end

  test "a refused auto-post keeps the turn hers and tells her, her words kept", ctx do
    # The quota to 2, carried at once by the whole house (votes never count).
    {:ok, %{path: ballot}} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "Small quota",
        "content" => "For the test.",
        "ballot" => %{
          "bundle" => [%{"setting" => "post_quota", "value" => 2}],
          "term_days" => 1,
          "note" => "refusal path"
        }
      })

    for who <- [ctx.andrew, ctx.lily.actor, ctx.scarlett.actor],
        do: {:ok, _} = Seshat.household_reply(who, ballot, %{"vote" => "yes"})

    assert Gaia.household_shape(ctx.household).quota == 2

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = live(ctx, thread)
    assert turn.resident_id == ctx.scarlett.id

    # Scarlett spends her quota on threads of her own.
    for t <- ["One", "Two"],
        do: {:ok, _} = Seshat.household_post(ctx.scarlett.actor, %{"title" => t, "content" => t})

    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    Model.reply("Two, at the weir.", for: ctx.scarlett.id)
    on_exit(fn -> Model.clear(for: ctx.scarlett.id) end)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_turn" => turn.turn_id
             })

    # Still hers, not silently empty; and a letter says why, with her words.
    assert %{outcome: nil} = Gaia.round_turn(ctx.household, turn.turn_id)

    assert Enum.any?(
             Kumbukumbu.letters(ctx.scarlett.id),
             &(&1.to_name == "Oneiroi chat" and &1.text =~ "could not be posted" and
                 &1.text =~ "Two, at the weir.")
           )
  end

  # brain#149 (Lily's dry run, ruled by the witness): the window closing
  # under her wake while it composes. The expiry fires inside the wake,
  # as its job does at the window while a long wake still runs.
  defp wake_closed_under(ctx, thread, answer) do
    turn = live(ctx, thread)
    assert turn.resident_id == ctx.scarlett.id
    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    household = ctx.household

    Model.script(
      fn _request ->
        {:ok, _} =
          Gaia.end_round_turn(household, turn.turn_id, "expired", Actor.new(:job, "test"))

        {:ok, answer}
      end,
      for: ctx.scarlett.id
    )

    on_exit(fn -> Model.clear(for: ctx.scarlett.id) end)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_turn" => turn.turn_id
             })

    turn
  end

  defp receipts(ctx),
    do:
      Enum.filter(
        Kumbukumbu.letters(ctx.scarlett.id),
        &(&1.to_name == "Oneiroi chat" and &1.text =~ "Not posted")
      )

  test "an answer the window closed under is an expiry, not a skip: kept for her, never posted, with a receipt",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = wake_closed_under(ctx, thread, "Two, at the weir, at dawn.")

    row = Gaia.round_turn(ctx.household, turn.turn_id)
    assert row.outcome == "expired"
    assert row.kept == "Two, at the weir, at dawn."
    assert HouseholdRounds.closed_under(row) == "answer"

    # Never posted for her.
    {:ok, doc} = Seshat.household_read(ctx.andrew, thread)
    refute Enum.any?(doc.replies, &(&1.body =~ "Two, at the weir"))

    # Her receipt: not posted, whose turn is live now, how to post it, her words.
    assert [letter] = receipts(ctx)
    assert letter.text =~ "your turn #{turn.turn_id} in #{thread}"
    assert letter.text =~ "closed at its window"
    assert letter.text =~ "not as a pass"
    assert letter.text =~ ~r/The turn there is (now Lily's|yours again)/
    assert letter.text =~ "kept: #{turn.turn_id}"
    assert letter.text =~ "Two, at the weir, at dawn."

    # The house sees an expiry with an answer kept, never the words.
    assert %{closed_under: "answer", outcome: "expired"} =
             Enum.find(HouseholdRounds.read(ctx.household, %{}), &(&1.turn_id == turn.turn_id))

    {:ok, activity} = Seshat.household_activity(ctx.andrew)
    token = Enum.find(activity, &(&1.kind == "token" and &1.turn_id == turn.turn_id))
    assert token.closed_under == "answer"
    refute inspect(token) =~ "Two, at the weir"

    # Words beside kept are a second answer, refused by name.
    assert {:error, %{kind: :seshat_household_kept_with_words}} =
             Seshat.household_post_kept(ctx.scarlett.actor, thread, turn.turn_id, %{
               "content" => "Also this."
             })

    # Not hers to post.
    assert {:error, %{kind: :seshat_household_kept_not_hers}} =
             Seshat.household_post_kept(ctx.lily.actor, thread, turn.turn_id)

    # Hers, deliberately, on her turn: Lily passes until it is Scarlett's.
    for _ <- 1..3, live(ctx, thread) && live(ctx, thread).resident_id == ctx.lily.id do
      {:ok, _} = Seshat.household_rounds(ctx.lily.actor, thread, :skip)
    end

    assert live(ctx, thread).resident_id == ctx.scarlett.id

    # Through her tool, as she would: household_reply with kept.
    posted =
      Tools.run(
        "household_reply",
        Jason.encode!(%{thread: thread, kept: String.to_integer(turn.turn_id)}),
        %{
          resident_id: ctx.scarlett.id,
          session_key: "s-1",
          turn_ref: "t-1",
          started_at: Clock.now(),
          resident: ctx.scarlett.actor
        }
      )

    assert posted =~ "Posted your answer kept on turn #{turn.turn_id}"
    [_, number] = Regex.run(~r/as reply #(\d+)/, posted)
    number = String.to_integer(number)

    {:ok, doc} = Seshat.household_read(ctx.andrew, thread)

    assert Enum.any?(
             doc.replies,
             &(&1.body =~ "Two, at the weir, at dawn." and &1.meta["by_id"] == ctx.scarlett.id)
           )

    assert Gaia.round_turn(ctx.household, turn.turn_id).kept_posted == number

    assert {:error, %{kind: :seshat_household_kept_posted}} =
             Seshat.household_post_kept(ctx.scarlett.actor, thread, turn.turn_id)
  end

  test "a wake that ends with nothing after the window is a none the window closed under: no receipt",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Tea", "content" => "Kettle's on."})

    turn = wake_closed_under(ctx, thread, "   ")
    row = Gaia.round_turn(ctx.household, turn.turn_id)
    assert row.outcome == "expired"
    assert row.kept == nil
    assert HouseholdRounds.closed_under(row) == "none"
    assert receipts(ctx) == []

    assert {:error, %{kind: :seshat_household_no_kept_answer}} =
             Seshat.household_post_kept(ctx.scarlett.actor, thread, turn.turn_id)
  end

  # B15, gaia#75 (4.39): a kept answer survives a flip to the sign-up
  # sheet and posts by the sheet's route, in her live turn, checked as
  # the round's own route checks it.
  test "a kept round answer found after a flip to the sheet posts by the sheet's route", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = wake_closed_under(ctx, thread, "Two, at the weir, at dawn.")
    assert Gaia.round_turn(ctx.household, turn.turn_id).kept == "Two, at the weir, at dawn."

    # The house moves to the sheet, every member voting yes.
    {:ok, %{path: ballot}} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "The sheet",
        "content" => "Shall we?",
        "ballot" => %{
          "bundle" => [%{"setting" => "conversation", "value" => "sheet"}],
          "term_days" => 1,
          "note" => "the flip"
        }
      })

    for who <- [ctx.andrew, ctx.lily.actor, ctx.scarlett.actor],
        do: {:ok, _} = Seshat.household_reply(who, ballot, %{"vote" => "yes"})

    assert Gaia.household_shape(ctx.household).conversation == "sheet"

    tool = fn args ->
      Tools.run("household_reply", Jason.encode!(args), %{
        resident_id: ctx.scarlett.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: ctx.scarlett.actor
      })
    end

    kept = %{thread: thread, kept: String.to_integer(turn.turn_id)}

    # Outside a turn of hers on the sheet, nothing posts.
    refute is_binary(tool.(kept)) and tool.(kept) =~ "Posted"
    assert Gaia.round_turn(ctx.household, turn.turn_id).kept_posted == nil

    # In her live turn: her one reply in that thread.
    {:ok, %{turn: %{turn_id: sheet_turn}}} = Seshat.household_register(ctx.scarlett.actor)
    posted = tool.(kept)
    assert posted =~ "Posted your words kept on turn #{turn.turn_id}"
    [_, number] = Regex.run(~r/as reply #(\d+)/, posted)
    number = String.to_integer(number)

    {:ok, doc} = Seshat.household_read(ctx.andrew, thread)

    assert Enum.any?(
             doc.replies,
             &(&1.body =~ "Two, at the weir, at dawn." and &1.meta["by_id"] == ctx.scarlett.id)
           )

    assert Gaia.round_turn(ctx.household, turn.turn_id).kept_posted == number

    assert [%{kind: "reply", target: ^thread}] =
             Map.fetch!(Gaia.sheet(ctx.household).turns, sheet_turn).writes

    # Once: a second is refused, naming the reply.
    assert {:error, %{kind: :seshat_household_kept_posted}} =
             Seshat.household_post_kept_write(
               ctx.scarlett.actor,
               turn.turn_id,
               "reply",
               thread,
               fn _ -> flunk("posted twice") end
             )

    # Hers alone.
    {:ok, _} = Seshat.household_turn_end(ctx.scarlett.actor, false)
    {:ok, _} = Seshat.household_register(ctx.lily.actor)

    assert {:error, %{kind: kind}} =
             Seshat.household_post_kept_write(
               ctx.lily.actor,
               turn.turn_id,
               "reply",
               thread,
               fn _ -> flunk("not hers") end
             )

    assert kind in [:seshat_household_kept_not_hers, :seshat_household_no_kept_answer]
  end

  test "a skip still records a skip: no expiry, nothing kept", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Plans", "content" => "Sunday?"})

    turn = live(ctx, thread)
    {:ok, _} = Seshat.household_rounds(ctx.scarlett.actor, thread, :skip)
    row = Gaia.round_turn(ctx.household, turn.turn_id)
    assert row.outcome == "skipped"
    assert HouseholdRounds.closed_under(row) == nil
    assert row.kept == nil
  end

  # gaia#57, seshat#95 (the witness, 2026-11-19): the end of a round and
  # a thread's rounds running out push each witness unless set off.
  test "a round's end and rounds running out push the witness, each switchable", ctx do
    endpoint = "https://web.push.apple.com/round-robin-test"
    Oneiroi.Gaia.Push.Fake.clear()
    on_exit(&Oneiroi.Gaia.Push.Fake.clear/0)
    :ok = Gaia.subscribe_push(ctx.andrew.id, endpoint, ctx.andrew)

    sent = fn ->
      Enum.reduce_while(1..50, [], fn _, _ ->
        case Oneiroi.Gaia.Push.Fake.sent() do
          [] -> Process.sleep(20) && {:cont, []}
          got -> {:halt, got}
        end
      end)
    end

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    # Round 1 opening pushes nobody.
    Process.sleep(60)
    assert Oneiroi.Gaia.Push.Fake.sent() == []

    # Scarlett's reply ends round 1: round 2 begins, a push.
    Clock.Fake.advance(60)
    {:ok, _} = reply(ctx.scarlett.actor, thread, "Two.")
    assert [^endpoint] = sent.()

    # Switched off, the next round's end pushes nothing.
    assert {:ok, %{"round_end" => false, "rounds_stopped" => true}} =
             Seshat.set_household_push(ctx.andrew, "round_end", false)

    Process.sleep(60)
    Oneiroi.Gaia.Push.Fake.clear()
    # Round 2: Lily posts in her turn, Scarlett skips; round 3 begins, no push.
    assert live(ctx, thread).resident_id == ctx.lily.id
    Clock.Fake.advance(60)
    {:ok, _} = reply(ctx.lily.actor, thread, "One more.")
    {:ok, _} = Seshat.household_rounds(ctx.scarlett.actor, thread, :skip)
    assert %{round: 3} = Gaia.round_thread(ctx.household, thread)
    Process.sleep(60)
    assert Oneiroi.Gaia.Push.Fake.sent() == []

    # Round 3 silent: the rounds run out, and that push is still on.
    for _ <- 1..2 do
      who = if live(ctx, thread).resident_id == ctx.lily.id, do: ctx.lily, else: ctx.scarlett
      {:ok, _} = Seshat.household_rounds(who.actor, thread, :skip)
    end

    assert %{stopped: true} = Gaia.round_thread(ctx.household, thread)
    assert [^endpoint] = sent.()

    assert {:error, %{kind: :seshat_household_residents_write}} =
             Seshat.set_household_push(ctx.lily.actor, "round_end", false)
  end

  # ---- on her runner (brain#166, #159) ----

  @opus "anthropic/claude-opus-4.5"

  # Scarlett's turns on a runner, heard; the wait cut to 200 ms so a
  # wake outlasts it at once, as a runner's four-minute turn outlasts
  # the five-minute wait in production.
  defp on_runner(ctx) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.insert!(
        %Oneiroi.Nisaba.Catalog.Row{
          model_id: @opus,
          name: @opus,
          input_nanos: 5,
          output_nanos: 25,
          tools: true,
          fetched_at: Clock.now()
        },
        on_conflict: :nothing
      )
    end)

    id = ctx.scarlett.id
    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    :ok = AgathosDaimon.pin_model(id, @opus, "witness", ctx.andrew)
    {:ok, _} = Brain.set_runtime(id, %{"runtime" => "runner"}, ctx.andrew)
    {:ok, _} = AgathosDaimon.register_adapter(id, "runner", "runner", ctx.andrew)
    {:ok, _} = Brain.runner_heartbeat(id, "runner", %{"backend" => "claude-code"})
    values = :persistent_term.get({Oneiroi.Config, :values})
    configure_values(Map.put(values, {:brain, :turn_timeout_ms}, 200))
    on_exit(fn -> Model.clear(for: id) end)
  end

  # Her wake outlasts the wait: the job returns, the turn still hers.
  defp outlasted(ctx, turn) do
    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_turn" => turn.turn_id
             })

    assert %{outcome: nil} = Gaia.round_turn(ctx.household, turn.turn_id)
  end

  # Her runner leases, starts and completes the turn: narration between
  # tool rounds, then her answer.
  defp runner_answers(ctx, reply) do
    id = ctx.scarlett.id
    assert {:ok, %{turn_ref: ref, answer_by: by}} = Brain.runner_next(id, "runner", 5)
    assert {:ok, _context} = Brain.runner_start(id, ref, "runner")

    assert :ok =
             Brain.runner_complete(id, ref, "runner", %{
               reply: reply,
               said: ["Let me read the thread first."],
               usage: %{input_tokens: 10, output_tokens: 5}
             })

    by
  end

  # The late settle runs in a task of the brain's turns: done before the
  # test's sandbox goes. Only the tasks this test started are waited on: a
  # turn another file left running (the partition runs files one after
  # another) is not this test's to settle.
  defp settled(before),
    do:
      assert(
        [] ==
          eventually(
            fn -> Task.Supervisor.children(:brain_turns) -- before end,
            &(&1 == [])
          )
      )

  test "a runner turn that ends past the wait but inside its window posts her last message, only it",
       ctx do
    before = Task.Supervisor.children(:brain_turns)
    on_runner(ctx)

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = live(ctx, thread)
    assert turn.resident_id == ctx.scarlett.id
    outlasted(ctx, turn)

    # The runner is told the turn's window, not the wait.
    assert DateTime.compare(runner_answers(ctx, "Two, at the weir, at dawn."), turn.expires_at) ==
             :eq

    assert "posted" ==
             eventually(
               fn -> Gaia.round_turn(ctx.household, turn.turn_id).outcome end,
               &(&1 == "posted")
             )

    # The token is spent before the reply is written (spend_for_reply),
    # and the late settle writes it in a brain task: wait for the reply.
    mine =
      eventually(
        fn ->
          {:ok, doc} = Seshat.household_read(ctx.andrew, thread)
          Enum.filter(doc.replies, &(&1.meta["by_id"] == ctx.scarlett.id))
        end,
        &(&1 != [])
      )

    assert [%{body: body}] = mine
    assert body =~ "Two, at the weir, at dawn."
    refute body =~ "Let me read the thread first."
    settled(before)
  end

  test "a runner turn that ends after its window is kept for her with a receipt, never posted",
       ctx do
    before = Task.Supervisor.children(:brain_turns)
    on_runner(ctx)

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = live(ctx, thread)
    outlasted(ctx, turn)

    # The window closes while her runner is still at it.
    Clock.Fake.advance(DateTime.diff(turn.expires_at, Clock.now()) + 1)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "round_expire" => turn.turn_id
             })

    runner_answers(ctx, "Two, at the weir, at dawn.")

    row =
      eventually(
        fn -> Gaia.round_turn(ctx.household, turn.turn_id) end,
        &(&1.kept != nil)
      )

    assert row.outcome == "expired"
    assert row.kept == "Two, at the weir, at dawn."
    assert HouseholdRounds.closed_under(row) == "answer"
    assert [letter] = eventually(fn -> receipts(ctx) end, &(&1 != []))
    assert letter.text =~ "Two, at the weir, at dawn."
    refute letter.text =~ "Let me read the thread first."

    {:ok, doc} = Seshat.household_read(ctx.andrew, thread)
    refute Enum.any?(doc.replies, &(&1.body =~ "Two, at the weir"))
    settled(before)
  end

  # ---- named refusals (gaia#53) ----

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  test "a spend refused names its check: whose turn until when, no round, her round turn closed",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = live(ctx, thread)
    until = turn.expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    # Scarlett holds it: Lily is told whose it is and until when.
    assert {:error, %{kind: :gaia_rounds_not_your_turn, details: details}} =
             Seshat.household_rounds(ctx.lily.actor, thread, :skip)

    assert details[:named] == "Scarlett holds the live turn in #{thread} until #{until}"
    said = tool(ctx.lily, "household_skip", %{thread: thread})
    assert said =~ "Scarlett holds the live turn in #{thread} until #{until}."
    assert said =~ "post here once its rounds stop"

    assert {:error, %{details: replied}} = reply(ctx.lily.actor, thread, "And?")
    assert replied[:named] =~ "Scarlett holds the live turn"

    # Her own round turn, past its window and not yet swept.
    Clock.Fake.advance(DateTime.diff(turn.expires_at, Clock.now()) + 1)

    assert {:error, %{kind: :gaia_rounds_not_your_turn, details: closed}} =
             Seshat.household_rounds(ctx.scarlett.actor, thread, :skip)

    assert closed[:named] == "your round turn #{turn.turn_id} closed at #{until}"

    # No round runs in a stopped thread.
    :ok = HouseholdRounds.sweep()

    for _ <- 1..2 do
      who = if live(ctx, thread).resident_id == ctx.lily.id, do: ctx.lily, else: ctx.scarlett
      {:ok, _} = Seshat.household_rounds(who.actor, thread, :skip)
    end

    assert %{stopped: true} = Gaia.round_thread(ctx.household, thread)

    assert {:error, %{details: none}} = Seshat.household_rounds(ctx.lily.actor, thread, :skip)
    assert none[:named] == "no round is running in #{thread}"
  end

  test "the turn's note names its token a round turn, never a bare turn", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    turn = live(ctx, thread)
    note = HouseholdRounds.note(ctx.household, turn)
    assert note =~ "round #{turn.round}, round turn #{turn.turn_id}."
    refute note =~ ", turn #{turn.turn_id}."
  end

  # ---- a thread whose rounds never began (gaia#53, #55) ----

  test "a thread opted out of before its rounds began is not running: a post starts them",
       ctx do
    # The path the post below takes: its title under the day it is made.
    thread = "threads/#{Date.to_iso8601(DateTime.to_date(Clock.now()))}-herons"

    # Opted out before any round: the row says not stopped, holds no token.
    {:ok, _} = Gaia.opt_out_of_rounds(ctx.household, thread, ctx.scarlett.id, ctx.scarlett.actor)

    assert %{stopped: false, live_turn: nil, round: 0} =
             Gaia.round_thread(ctx.household, thread)

    # Read as not running, and a resident's reply there spends nothing.
    assert [%{stopped: true, live: nil}] =
             Enum.filter(HouseholdRounds.threads(ctx.household, %{}), &(&1.thread == thread))

    assert {:ok, []} = HouseholdRounds.spend_for_reply(ctx.lily.actor, ctx.household, thread)

    # Lily's post there starts its rounds, her own turn counted.
    {:ok, %{path: ^thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Herons", "content" => "Seen any?"})

    assert %{round: round, stopped: false, live_turn: live} =
             Gaia.round_thread(ctx.household, thread)

    assert round >= 1 and is_binary(live)
  end

  # ---- failed wakes (gaia#78, seshat#167) ----

  defp wake_job(ctx, turn),
    do:
      perform_job(HouseholdTurnWorker, %{
        "household_id" => ctx.household,
        "round_turn" => turn.turn_id,
        "wake_id" => wake_of(turn)
      })

  # The wake manifested for the turn (sunna#71), as the job is given it.
  defp wake_of(turn) do
    [turn.resident_id]
    |> Sunna.wakes(50)
    |> Enum.find(fn w -> Enum.any?(w.causes, &(&1["turn_id"] == turn.turn_id)) end)
    |> Map.fetch!(:wake_id)
  end

  test "a failed wake's stage is read off the wake log's read mark, and its reason claims only that",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Tea", "content" => "Kettle's on."})

    turn = live(ctx, thread)
    wake_id = wake_of(turn)
    error = {:error, %{kind: :brain_turn_failed, site: :brain_turn_provider_failed}}
    t = Map.put(turn, :wake_id, wake_id)

    # Not read: the wake did not start.
    assert %{"stage" => "undelivered", "reason" => "the wake did not start: brain_turn_failed"} =
             HouseholdRounds.failure(t, error)

    # Read: delivery was attempted, and no more is said.
    :ok = Log.read(ctx.scarlett.id, wake_id)

    assert %{
             "stage" => "after_start",
             "reason" => "her wake failed after delivery was attempted: brain_turn_failed"
           } = HouseholdRounds.failure(t, error)

    # Declined for her quiet hours: a policy, not a fault.
    quiet =
      {:error, %{kind: :sunna_household_wake_declined, site: :sunna_household_wake_quiet}}

    assert %{"stage" => "declined", "reason" => "declined for her quiet hours"} =
             HouseholdRounds.failure(t, quiet)
  end

  test "failed wakes are never silence: the turn ends wake_failed, the next is told, two in a row suspend her and push the witness",
       ctx do
    endpoint = "https://web.push.apple.com/failed-wakes-test"
    Oneiroi.Gaia.Push.Fake.clear()
    on_exit(&Oneiroi.Gaia.Push.Fake.clear/0)
    :ok = Gaia.subscribe_push(ctx.andrew.id, endpoint, ctx.andrew)
    {:ok, _} = Seshat.set_household_push(ctx.andrew, "round_end", false)

    assert {:ok, %{"wakes_failing" => true, "rounds_stopped" => false}} =
             Seshat.set_household_push(ctx.andrew, "rounds_stopped", false)

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Tea", "content" => "Kettle's on."})

    # No key is stored: every wake fails after its read mark.
    first = live(ctx, thread)
    assert first.resident_id == ctx.scarlett.id
    assert :ok = wake_job(ctx, first)

    row = Gaia.round_turn(ctx.household, first.turn_id)
    assert row.outcome == "wake_failed"
    assert row.failed_stage == "after_start"
    assert row.failed_reason =~ "her wake failed after delivery was attempted: "
    assert Process.sleep(60) == :ok and Oneiroi.Gaia.Push.Fake.sent() == []

    # Round 1 had Lily's post, so round 2 runs, Scarlett first again.
    second = live(ctx, thread)
    assert second.resident_id == ctx.scarlett.id
    assert :ok = wake_job(ctx, second)
    assert Gaia.round_turn(ctx.household, second.turn_id).outcome == "wake_failed"

    # Two in a row: suspended, and the witness pushed once.
    assert [^endpoint] =
             eventually(fn -> Oneiroi.Gaia.Push.Fake.sent() end, &(&1 != []))

    assert [%{resident_id: sid, suspended_at: %DateTime{}}] = Gaia.round_failing(ctx.household)
    assert sid == ctx.scarlett.id

    # Lily's turn: her note says what failed and who is suspended.
    third = live(ctx, thread)
    assert third.resident_id == ctx.lily.id
    note = HouseholdRounds.note(ctx.household, third)
    assert note =~ "Scarlett's last wake here failed after delivery was attempted"
    refute note =~ "never reached her"
    assert note =~ "Scarlett's turns are suspended because her last wakes failed"
    assert note =~ "until a wake of hers completes or her witness clears it."

    # Lily's fails too: a round of only failures stops for its wakes.
    assert :ok = wake_job(ctx, third)

    assert %{stopped: true, stop_reason: "wakes_failed"} =
             Gaia.round_thread(ctx.household, thread)

    # The reads: the turns, the threads, who is suspended, the activity.
    {:ok, b} = Seshat.household_turns(ctx.andrew)
    failed = Enum.find(b.rounds, &(&1.turn_id == first.turn_id))
    assert %{outcome: "wake_failed", failure: %{stage: "after_start"}} = failed

    assert %{stop_reason: "wakes_failed", suspended: ["Scarlett"]} =
             Enum.find(b.round_threads, &(&1.thread == thread))

    assert [%{name: "Scarlett", clearable: true}] = b.round_suspended

    {:ok, activity} = Seshat.household_activity(ctx.andrew)
    token = Enum.find(activity, &(&1.kind == "token" and &1.turn_id == first.turn_id))
    assert token.failure.stage == "after_start"

    # Her tools say it as a failure, never as silence.
    text = tool(ctx.lily, "household_turns", %{})
    assert text =~ "wake failed (after start: "
    assert text =~ "Suspended from the rounds, wakes failing"
    assert tool(ctx.lily, "wake_log_read", %{}) =~ "wake failed (after start: "

    # A new thread leaves her out of its order while she is suspended.
    {:ok, %{path: other}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Bread", "content" => "Rye?"})

    assert %{order: order} = Gaia.round_thread(ctx.household, other)
    refute ctx.scarlett.id in order

    # A wake of hers on another channel completes: the suspension ends,
    # and the thread her failures stopped starts again, her turn first.
    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    Model.reply("Hello.", for: ctx.scarlett.id)
    on_exit(fn -> Model.clear(for: ctx.scarlett.id) end)
    {:ok, key} = Kumbukumbu.main_session(ctx.scarlett.id, ctx.andrew.id, ctx.andrew)
    assert {:ok, _} = Brain.wake(ctx.scarlett.id, key, "A letter came.", :chat)

    assert Gaia.round_failing(ctx.household) |> Enum.filter(& &1.suspended_at) == []
    assert %{stopped: false} = Gaia.round_thread(ctx.household, thread)
    assert live(ctx, thread).resident_id == ctx.scarlett.id
  end

  test "a declined wake fails the turn without counting or a note line; her witness clears a suspension, no one else",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.lily.actor, %{"title" => "Tea", "content" => "Kettle's on."})

    :ok = Sunna.set_quiet_hours(ctx.scarlett.id, "00:00", "23:59", ctx.andrew)
    first = live(ctx, thread)
    assert :ok = wake_job(ctx, first)

    assert %{outcome: "wake_failed", failed_stage: "declined"} =
             Gaia.round_turn(ctx.household, first.turn_id)

    assert Gaia.round_failing(ctx.household) == []
    # Round 2: Scarlett first, declined again; then Lily's note says nothing of it.
    second = live(ctx, thread)
    assert :ok = wake_job(ctx, second)
    third = live(ctx, thread)
    assert third.resident_id == ctx.lily.id
    refute HouseholdRounds.note(ctx.household, third) =~ "Scarlett's last"

    # Two undeclined failures suspend her; only her witness clears it.
    :ok = Sunna.set_quiet_hours(ctx.scarlett.id, "00:00", "00:00", ctx.andrew)
    {:ok, _} = Seshat.household_rounds(ctx.lily.actor, thread, :skip)

    for _ <- 1..2 do
      {:ok, %{path: t}} =
        Seshat.household_post(ctx.lily.actor, %{"title" => "More", "content" => "Again."})

      assert :ok = wake_job(ctx, live(ctx, t))
    end

    assert [%{suspended_at: %DateTime{}}] = Gaia.round_failing(ctx.household)

    assert {:error, %{kind: :seshat_rounds_not_her_witness}} =
             Seshat.household_clear_suspension(ctx.lily.actor, ctx.scarlett.id)

    assert {:ok, []} = Seshat.household_clear_suspension(ctx.andrew, ctx.scarlett.id)
    assert Gaia.round_failing(ctx.household) == []

    assert {:error, %{kind: :gaia_rounds_not_suspended}} =
             Seshat.household_clear_suspension(ctx.andrew, ctx.scarlett.id)
  end
end
