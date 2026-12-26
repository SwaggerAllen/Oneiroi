defmodule Oneiroi.Sunna.SchedulesTest do
  @moduledoc "The schedule through its exports and the tick, in the resident's zone: firing, missing, deferring, free time, dates, the wake into the brain."
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Questions.LateAnswers
  alias Oneiroi.Sunna.Schedules.Parts
  alias Oneiroi.Sunna.Wakes.Routes

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Checkins.Firings
  alias Oneiroi.Sunna.Clock.Ticks
  alias Oneiroi.Sunna.Schedules.Service
  alias Oneiroi.Sunna.Tick.Worker

  import Ecto.Query

  @since ~U[2026-10-01 00:00:00.000000Z]
  # The fake clock's epoch, 2026-10-26 12:00Z, is 08:00 in New York that day.
  @zone "America/New_York"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    :ok = AgathosDaimon.set_timezone(resident.id, @zone, actor)
    Fake.clear()
    Fake.reply("Good morning.", for: resident.id)
    {:ok, witness: witness, id: resident.id, actor: actor}
  end

  defp checkin_job(id) do
    [job] = all_enqueued(worker: Sunna.Work.Worker, args: %{checkin_step: id})
    assert :ok = perform_job(Sunna.Work.Worker, job.args)
  end

  defp transcript(ctx, key) do
    {:ok, _session, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, key)
    messages
  end

  test "the tick marks the local hour once, before anything else, for every active resident and never a paused one",
       ctx do
    id = ctx.id
    # Nothing scheduled: the pulse is the floor's resident's too.
    assert :ok = Sunna.tick(id)
    assert [%{hour: "2026-10-26T08", at: %DateTime{}}] = Sunna.hours(id, 5)
    assert :ok = Sunna.tick(id)
    assert [_one] = Sunna.hours(id, 5)

    Clock.Fake.advance(3600)
    assert :ok = Sunna.tick(id)
    assert [%{hour: "2026-10-26T09"}, %{hour: "2026-10-26T08"}] = Sunna.hours(id, 5)
    assert %{hour: "2026-10-26T09"} = Sunna.last_hour(id)

    # The worker's roster is every active resident, with or without a schedule; a paused one is skipped.
    other_witness = Fixtures.account!()
    other = Fixtures.resident!(other_witness)
    paused_witness = Fixtures.account!()
    paused = Fixtures.resident!(paused_witness)

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%AgathosDaimon.Commands.PauseResident{
        actor: Actor.new(:witness, paused_witness.id),
        at: Clock.now(),
        id: paused.id,
        reason: "away"
      })

    # The sandbox keeps the last scope set on the connection; pin it to
    # the paused resident's so a roster read without its own platform
    # transaction would see the wrong one row and the probe fails.
    Oneiroi.Scope.resident(paused.id, fn -> :ok end)
    :ok = Oneiroi.Scope.put(:platform)
    Clock.Fake.advance(3600)
    assert :ok = Worker.run(%{})
    assert [%{hour: "2026-10-26T10"} | _] = Sunna.hours(id, 5)
    assert [%{hour: "2026-10-26T14"}] = Sunna.hours(other.id, 5)
    assert [] = Sunna.hours(paused.id, 5)
  end

  test "a check-in fires once inside its window, opens the day, and wakes the main session with the core's note",
       ctx do
    Fixtures.agreed!(ctx.id, ctx.witness.id)
    {:ok, key} = Sunna.set_checkin(ctx.id, nil, "morning", "08:05", ctx.actor)
    assert :ok = Sunna.tick(ctx.id)

    assert %{firings: [], next: %{label: "morning", time: "08:05", tomorrow: false}} =
             Sunna.today(ctx.id)

    assert [] = Kumbukumbu.sessions({:resident, ctx.id})

    Clock.Fake.advance(5 * 60)
    assert :ok = Sunna.tick(ctx.id)
    checkin_job(ctx.id)

    assert %{
             day: "2026-10-26",
             timezone: @zone,
             firings: [%{key: ^key, outcome: "fired"}],
             last: %{label: "morning", time: "08:05"},
             next: %{label: "morning", tomorrow: true}
           } = Sunna.today(ctx.id)

    assert [%{day: "2026-10-26"}] = Sunna.days(ctx.id, 10)

    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    assert [note, reply] = transcript(ctx, main)
    assert note.role == "system" and note.actor_kind == "platform"
    assert note.content =~ "This is your morning check-in, at 08:05"
    assert note.content =~ "Your next check-in is morning at 08:05"
    assert reply.role == "assistant" and reply.content == "Good morning."

    # A check-in with no words of the witness's has no recall text, so
    # nothing of the note is embedded (kumbukumbu#249).
    assert [%{key: "chat", calls: 1}] = Nisaba.spend(ctx.id, :witness, :purpose, @since)

    # Once a day whatever restarts: the next tick inside the window is no second wake.
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = transcript(ctx, main)

    assert [%{key: "chat", calls: 1}] = Nisaba.spend(ctx.id, :witness, :purpose, @since)
  end

  test "one set or changed after its time today waits for tomorrow; one past the window is missed, said rather than silent",
       ctx do
    {:ok, dawn} = Sunna.set_checkin(ctx.id, nil, "dawn", "06:00", ctx.actor)
    assert :ok = Sunna.tick(ctx.id)
    assert %{firings: []} = Sunna.today(ctx.id)

    {:ok, mid} = Sunna.set_checkin(ctx.id, nil, "mid", "08:10", ctx.actor)
    Clock.Fake.advance(30 * 60)
    assert :ok = Sunna.tick(ctx.id)
    assert %{firings: [%{key: ^mid, outcome: "missed"}]} = Sunna.today(ctx.id)
    assert [] = Kumbukumbu.sessions({:resident, ctx.id})

    # Changed at 08:30 to 08:25: after its time today, so it waits.
    {:ok, ^dawn} = Sunna.set_checkin(ctx.id, dawn, "dawn", "08:25", ctx.actor)
    assert :ok = Sunna.tick(ctx.id)
    assert %{firings: [%{key: ^mid}]} = Sunna.today(ctx.id)
    # A day with no firing has no row: the row says a check-in happened.
    assert [] = Sunna.days(ctx.id, 10)

    # Tomorrow at 08:30: dawn (08:25) is inside the window, mid (08:10) is past it.
    Clock.Fake.advance(24 * 3600)
    assert :ok = Sunna.tick(ctx.id)
    today = Sunna.today(ctx.id)
    assert today.day == "2026-10-27"
    assert %{^dawn => "fired", ^mid => "missed"} = Map.new(today.firings, &{&1.key, &1.outcome})
    assert [%{day: "2026-10-27"}] = Sunna.days(ctx.id, 10)

    assert :ok = Sunna.delete_checkin(ctx.id, mid, ctx.actor)

    assert {:error, %Sunna.Error{kind: :sunna_no_such_checkin}} =
             Sunna.delete_checkin(ctx.id, mid, ctx.actor)

    assert {:error, %Sunna.Error{kind: :sunna_time_invalid}} =
             Sunna.set_checkin(ctx.id, nil, "x", "8am", ctx.actor)
  end

  # sunna#24: a letter another conversation sends the Oneiroi chat wakes it.
  defp letters_setup(ctx) do
    lily = Actor.new(:resident, ctx.id)
    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)

    {:ok, code} =
      Kumbukumbu.open_adapter(ctx.id, "laptop", [ctx.witness.id], lily,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    send = fn from, actor, to, text ->
      {:ok, %{number: n}} = Kumbukumbu.send_letter(ctx.id, from, %{to: to, text: text}, actor)
      n
    end

    {main, fn text -> send.(code, lily, "Oneiroi chat", text) end, send, code, lily}
  end

  test "a letter from another conversation wakes the Oneiroi chat once, by number and sender, never its words",
       ctx do
    {main, letter, send, code, lily} = letters_setup(ctx)
    first = letter.("secret words")

    # The first after a quiet spell wakes it at once (sunna#73).
    assert :ok = Sunna.tick(ctx.id)
    assert [note, reply] = transcript(ctx, main)
    assert note.role == "system" and note.actor_kind == "platform"

    assert note.content =~
             "letters came for you here: ##{first} from your own conversation “Claude Code · Oneiroi”."

    assert note.content =~ ~s|letter (action: "send") with in_reply_to|
    refute note.content =~ "secret words"
    assert reply.content == "Good morning."

    assert [%{key: "chat", calls: 1}, %{key: "embeddings", calls: 1}] =
             Nisaba.spend(ctx.id, :witness, :purpose, @since)

    # Left unread, it wakes nothing again.
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = transcript(ctx, main)

    # The witness's own letter, a house letter and a brief for Free time wake nothing.
    send.(nil, ctx.actor, "Oneiroi chat", "from the witness")
    send.(code, lily, "house", "to everyone")
    send.(code, lily, "Free time", "a brief")
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = transcript(ctx, main)
  end

  # kumbukumbu#77 (the witness, 2026-11-19: "the final message becomes
  # the next mail message's content"): a letter wake's answer is the
  # thread's reply; letters of two threads are left to her.
  test "a letter wake's answer is sent as the reply in its thread, under her name", ctx do
    {_main, letter, _send, _code, _lily} = letters_setup(ctx)
    first = letter.("Can you look at the log?")
    assert :ok = Sunna.tick(ctx.id)

    assert Enum.any?(
             Kumbukumbu.letters(ctx.id),
             &(&1.in_reply_to == first and &1.from_name == "Oneiroi chat" and
                 &1.to_name == "Claude Code · Oneiroi" and &1.text == "Good morning.")
           )
  end

  # brain#166: her runner's turn outlasts the tick's wait; when it ends,
  # its closing message alone answers the letter, as one in time would.
  test "a letter wake on her runner that ends past the wait still answers its letter", ctx do
    {_main, letter, _send, _code, _lily} = letters_setup(ctx)
    opus = "anthropic/claude-opus-4.5"

    Scope.platform(fn ->
      Oneiroi.Repo.insert!(
        %Nisaba.Catalog.Row{
          model_id: opus,
          name: opus,
          input_nanos: 5,
          output_nanos: 25,
          tools: true,
          fetched_at: Clock.now()
        },
        on_conflict: :nothing
      )
    end)

    :ok = AgathosDaimon.pin_model(ctx.id, opus, "witness", ctx.actor)
    {:ok, _} = Oneiroi.Brain.set_runtime(ctx.id, %{"runtime" => "runner"}, ctx.actor)
    {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "runner", "runner", ctx.actor)
    {:ok, _} = Oneiroi.Brain.runner_heartbeat(ctx.id, "runner", %{"backend" => "claude-code"})
    values = :persistent_term.get({Oneiroi.Config, :values})
    configure_values(Map.put(values, {:brain, :turn_timeout_ms}, 200))

    first = letter.("Can you look at the log?")
    # The tick's wait runs out with her runner still at it.
    assert :ok = Sunna.tick(ctx.id)
    refute Enum.any?(Kumbukumbu.letters(ctx.id), &(&1.in_reply_to == first))
    # Her turn still runs, and is found among this test's own: the check
    # at the end is not empty for want of finding it.
    assert own_turns() != []

    assert {:ok, %{turn_ref: ref}} = Oneiroi.Brain.runner_next(ctx.id, "runner", 5)
    assert {:ok, _context} = Oneiroi.Brain.runner_start(ctx.id, ref, "runner")

    assert :ok =
             Oneiroi.Brain.runner_complete(ctx.id, ref, "runner", %{
               reply: "Looked: the log is clean.",
               said: ["Opening the log."],
               usage: %{}
             })

    replies =
      eventually(
        fn -> Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.in_reply_to == first)) end,
        &(&1 != [])
      )

    assert [%{from_name: "Oneiroi chat", to_name: "Claude Code · Oneiroi", text: text}] = replies
    assert text == "Looked: the log is clean."

    # Only this test's turns: another file's may still run beside it.
    assert [] == eventually(&own_turns/0, &(&1 == []))
  end

  # Work's ask on #106 (letter #1320): a refused send comes back to her
  # chat with the reason, never dropped. Words too long for a letter (the
  # likeliest refusal) cannot ride in one, so the notice says where they are.
  test "a letter wake's answer refused as a reply comes back to her chat with the reason", ctx do
    {main, letter, _send, _code, _lily} = letters_setup(ctx)
    first = letter.("Can you look at the log?")
    long = String.duplicate("a", 20_001)
    Fake.clear(for: ctx.id)
    Fake.reply(long, for: ctx.id)
    assert :ok = Sunna.tick(ctx.id)

    refute Enum.any?(Kumbukumbu.letters(ctx.id), &(&1.in_reply_to == first))

    assert [notice] =
             for(
               l <- Kumbukumbu.letters(ctx.id),
               l.to_name == "Oneiroi chat" and l.text =~ "could not be sent",
               do: l.text
             )

    assert notice =~ "Your answer to letter ##{first} could not be sent as its reply:"
    assert notice =~ "up to 20,000 characters"
    assert notice =~ "letter (action: send) with in_reply_to: #{first}"
    assert notice =~ "it is your last message in this chat"
    assert List.last(transcript(ctx, main)).content == long
  end

  # Work's ask on #106: her own letter_send in the thread during the wake
  # is the reply; her closing message is not sent as a second.
  test "a letter wake in which she replies in the thread herself sends nothing more", ctx do
    {_main, letter, _send, _code, _lily} = letters_setup(ctx)
    first = letter.("Can you look at the log?")
    Fake.clear(for: ctx.id)

    Oneiroi.ToolCallFixture.calls(
      [
        %{
          name: "letter_send",
          arguments: %{
            to: "Claude Code · Oneiroi",
            text: "Looked; it is fine.",
            in_reply_to: first
          }
        }
      ],
      "Sent it.",
      for: ctx.id
    )

    assert :ok = Sunna.tick(ctx.id)
    replies = for l <- Kumbukumbu.letters(ctx.id), l.in_reply_to == first, do: l.text
    assert replies == ["Looked; it is fine."]
  end

  # kumbukumbu#78 (Lily's letter #1383: "we could not find the none"):
  # letter_rest in the wake leaves the thread without a reply.
  test "a letter wake in which she rests on the letter sends nothing, and the note says how",
       ctx do
    {main, letter, _send, _code, _lily} = letters_setup(ctx)
    first = letter.("The thread can rest.")
    Fake.clear(for: ctx.id)

    Oneiroi.ToolCallFixture.calls(
      [%{name: "letter_rest", arguments: %{in_reply_to: first}}],
      "Read; nothing to add, Andrew.",
      for: ctx.id
    )

    assert :ok = Sunna.tick(ctx.id)
    refute Enum.any?(Kumbukumbu.letters(ctx.id), &(&1.in_reply_to == first))
    assert [note | _] = transcript(ctx, main)
    assert note.content =~ "letter (action: rest) with in_reply_to: #{first}"
    assert List.last(transcript(ctx, main)).content == "Read; nothing to add, Andrew."
  end

  test "a letter wake carrying two threads sends nothing for her", ctx do
    {_main, letter, _send, _code, _lily} = letters_setup(ctx)
    letter.("One thing.")
    letter.("Another thing.")
    before = length(Kumbukumbu.letters(ctx.id))
    assert :ok = Sunna.tick(ctx.id)
    assert length(Kumbukumbu.letters(ctx.id)) == before
  end

  # sunna#73: within a minute of the last wake, letters wait for it to
  # pass and go together in one wake.
  test "letters landing within a minute of the last wake go together in the next", ctx do
    {main, letter, _send, _code, _lily} = letters_setup(ctx)
    notes = fn -> ctx |> transcript(main) |> Enum.filter(&(&1.role == "system")) end
    letter.("one")
    assert :ok = Sunna.tick(ctx.id)
    assert length(notes.()) == 1

    Clock.Fake.advance(10)
    second = letter.("two")
    Clock.Fake.advance(10)
    third = letter.("three")
    assert :ok = Sunna.tick(ctx.id)
    assert length(notes.()) == 1

    Clock.Fake.advance(40)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, last] = notes.()

    assert last.content =~
             "##{second} from your own conversation “Claude Code · Oneiroi”, ##{third} from your own conversation"
  end

  # sunna#72: the hourly bound is a backstop for conversations waking each
  # other; a wake it holds is in the log, and the platform's answers pass it.
  test "the hourly backstop holds a conversation's letters, says so, and never the platform's",
       ctx do
    {main, letter, _send, _code, _lily} = letters_setup(ctx)
    notes = fn -> ctx |> transcript(main) |> Enum.filter(&(&1.role == "system")) end

    for _ <- 1..30 do
      letter.("again")
      Clock.Fake.advance(60)
      assert :ok = Sunna.tick(ctx.id)
    end

    assert length(notes.()) == 30
    held = letter.("held")
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert length(notes.()) == 30

    assert [%{channel: "letter", delivered: false, causes: [%{"number" => ^held}]} | _] =
             Enum.filter(Sunna.wakes([ctx.id], 200), &(not &1.delivered))

    # The platform's letter is not held by it. It records no answer kind,
    # so it is from the platform (kumbukumbu#165).
    {:ok, _} =
      Kumbukumbu.letter_to_session(ctx.id, main, "The reader, on #9: kept.", Actor.platform())

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert List.last(notes.()).content =~ "from the platform (the platform)"
  end

  # sunna#62: the platform's answer to what the chat asked (research, the
  # oracle, an external copy), addressed back to its session, wakes it as
  # a conversation's letter does; on 2026-11-15 research #35's sat unread.
  test "the platform's answer addressed back to the chat wakes it", ctx do
    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)

    # Sent by the kindless writer (letter_to_session/4), so from the
    # platform (kumbukumbu#165): it wakes by its address, not its name.
    {:ok, %{from: "the platform"}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        main,
        "The reader, on research #1: answered.",
        Actor.platform()
      )

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [note, _reply] = transcript(ctx, main)
    assert note.content =~ "letters came for you here"
    assert note.content =~ "from the platform (the platform)"
  end

  # kumbukumbu#165's example 9: the check-in's digest is from the digest
  # and records its kind, and that changes nothing of what it wakes: to
  # Free time with no session, it wakes no chat, and a conversation's
  # digest answer beside it still does.
  test "the check-in's digest, from the digest, wakes no chat", ctx do
    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    assert Oneiroi.Brain.checkin_part(ctx.id, "digest") =~ "digest #1"
    assert :ok = Oneiroi.Seshat.fail_digest(ctx.id, 1, "Gmail did not answer", Actor.platform())

    assert [letter] =
             ctx.id |> Kumbukumbu.letters() |> Enum.filter(&(&1.to_name == "Free time"))

    assert letter.from_name == "the digest"
    assert letter.answer == %{"kind" => "digest", "number" => 1, "path" => nil}
    assert is_nil(letter.to_session)
    assert Kumbukumbu.waiting_answers(ctx.id, main) == []
    assert Kumbukumbu.late_answers(ctx.id, main) == []

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert transcript(ctx, main) == []

    refute Enum.any?(
             Sunna.wakes([ctx.id], 200),
             &(%{"kind" => "letter", "number" => letter.number} in (&1.causes || []))
           )

    # The control: a digest a conversation asked, answered to its session, wakes it.
    {:ok, %{from: "the digest"}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        main,
        "The reader, on digest #2: compiled.",
        Actor.platform(),
        %{answer: %{kind: "digest", number: 2}}
      )

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [note, _reply] = transcript(ctx, main)
    assert note.content =~ "from the platform (the digest)"
  end

  test "a letter waits out quiet hours and wakes the chat when they end", ctx do
    :ok = Sunna.set_quiet_hours(ctx.id, "07:00", "09:00", ctx.actor)
    {main, letter, _send, _code, _lily} = letters_setup(ctx)
    n = letter.("in the night")

    assert :ok = Sunna.tick(ctx.id)
    assert [] = transcript(ctx, main)

    Clock.Fake.advance(60 * 60 + 60)
    assert :ok = Sunna.tick(ctx.id)
    assert [note, _reply] = transcript(ctx, main)
    assert note.content =~ "##{n} from your own conversation “Claude Code · Oneiroi”."
  end

  test "quiet hours defer a wake to their end, written in the firing row; crossing midnight and clearing",
       ctx do
    Fixtures.agreed!(ctx.id, ctx.witness.id)
    :ok = Sunna.set_quiet_hours(ctx.id, "07:00", "09:00", ctx.actor)
    {:ok, key} = Sunna.set_checkin(ctx.id, nil, "morning", "08:05", ctx.actor)
    Clock.Fake.advance(5 * 60)
    assert :ok = Sunna.tick(ctx.id)

    assert %{
             firings: [%{key: ^key, outcome: "deferred", until: until}],
             quiet: %{from: "07:00", to: "09:00"}
           } =
             Sunna.today(ctx.id)

    # 09:00 in New York, the end of quiet hours, as an instant.
    assert until == ~U[2026-10-26 13:00:00.000000Z]
    assert [] = Kumbukumbu.sessions({:resident, ctx.id})

    Clock.Fake.advance(30 * 60)
    assert :ok = Sunna.tick(ctx.id)
    assert [] = Kumbukumbu.sessions({:resident, ctx.id})

    Clock.Fake.advance(25 * 60)
    assert :ok = Sunna.tick(ctx.id)
    checkin_job(ctx.id)
    assert %{firings: [%{key: ^key, outcome: "fired"}]} = Sunna.today(ctx.id)
    assert [%{kind: "main"}] = Kumbukumbu.sessions({:resident, ctx.id})

    night = %{from: "22:00", to: "06:00"}
    local = DateTime.shift_zone!(~U[2026-10-27 03:00:00Z], @zone)
    assert Ticks.quiet?(local, night)
    refute Ticks.quiet?(DateTime.shift_zone!(~U[2026-10-27 12:00:00Z], @zone), night)
    assert :eq = DateTime.compare(Ticks.quiet_end(local, night), ~U[2026-10-27 10:00:00Z])

    :ok = Sunna.set_quiet_hours(ctx.id, nil, nil, ctx.actor)
    assert %{quiet: nil} = Sunna.today(ctx.id)

    assert {:error, %Sunna.Error{kind: :sunna_time_invalid}} =
             Sunna.set_quiet_hours(ctx.id, "22", nil, ctx.actor)
  end

  # sunna#28 (the witness, 2026-11-04: "some check boxes so I can compose
  # from pre-existing parts and write stuff in myself").
  test "a check-in's note carries the witness's words and the parts he checked, in the catalog's order",
       ctx do
    Fixtures.agreed!(ctx.id, ctx.witness.id)

    {:ok, key} =
      Sunna.set_checkin(ctx.id, nil, "morning", "08:05", ctx.actor,
        parts: ["needs_you", "plan", "free_time"],
        prompt: "Look over the post draft first."
      )

    :ok = Sunna.set_free_time(ctx.id, "21:00", ctx.actor)

    # A change of time alone keeps what the note carries.
    {:ok, ^key} = Sunna.set_checkin(ctx.id, key, "morning", "08:05", ctx.actor)

    assert [
             %{
               parts: ["needs_you", "plan", "free_time"],
               prompt: "Look over the post draft first."
             }
           ] =
             Sunna.today(ctx.id).checkins

    assert {:error, %Sunna.Error{kind: :sunna_parts_invalid}} =
             Sunna.set_checkin(ctx.id, key, "morning", "08:05", ctx.actor, parts: ["horoscope"])

    Clock.Fake.advance(5 * 60)
    assert :ok = Sunna.tick(ctx.id)
    checkin_job(ctx.id)

    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    assert [note | _] = transcript(ctx, main)
    c = note.content
    assert c =~ "This is your morning check-in, at 08:05"
    assert c =~ "From the person who looks after you:\n\nLook over the post draft first."
    assert c =~ "# Today's plan\n\nNo plan written for 2026-10-26"
    assert c =~ "- 21:00: still ahead"
    assert c =~ "# Waiting on the person who looks after you\n\nNothing."
    refute c =~ "# Letters"

    # The catalog's order, whatever order they were checked in.
    order = for h <- ["# Today's plan", "# Free time", "# Waiting on"], do: :binary.match(c, h)
    assert order == Enum.sort(order)

    # Words cleared with an empty prompt; the parts stay.
    {:ok, ^key} = Sunna.set_checkin(ctx.id, key, "morning", "08:05", ctx.actor, prompt: "  ")

    assert [%{prompt: nil, parts: ["needs_you", "plan", "free_time"]}] =
             Sunna.today(ctx.id).checkins
  end

  # sunna#29 (the witness, 2026-11-05: "fire randomly in a window, so like
  # I could set it to one every three hours").
  test "rounds: one at a random minute in each window of her waking hours, the same draw all day" do
    quiet = %{from: "22:00", to: "07:00"}
    times = Service.round_times("res-a", "2026-11-05", quiet, 3)

    # Waking hours 07:00-22:00, cut into three-hour windows: five rounds,
    # one inside each window.
    assert length(times) == 5

    for {time, n} <- Enum.with_index(times) do
      start = 7 * 60 + n * 180
      [h, m] = time |> String.split(":") |> Enum.map(&String.to_integer/1)
      assert h * 60 + m >= start and h * 60 + m < start + 180
    end

    assert Service.round_times("res-a", "2026-11-05", quiet, 3) == times
    refute Service.round_times("res-a", "2026-11-06", quiet, 3) == times
    refute Service.round_times("res-b", "2026-11-05", quiet, 3) == times
  end

  # sunna#30: the witness sees that rounds are on and sets them per
  # resident; the server settings are the defaults.
  test "her own rounds: a cadence and a window of her own, shown with when the last one started, never what it did",
       ctx do
    # The suite's default is off (config/test.exs).
    assert %{every_hours: 0, every_default: true, today: 0, last_at: nil} =
             Sunna.today(ctx.id).rounds

    assert {:error, %{kind: :sunna_rounds_invalid}} = Sunna.set_rounds(ctx.id, 30, nil, ctx.actor)

    assert {:error, %{kind: :sunna_rounds_invalid}} =
             Sunna.set_rounds(ctx.id, 3, "8am-10pm", ctx.actor)

    assert :ok = Sunna.set_rounds(ctx.id, 4, "08:00-20:00", ctx.actor)

    assert %{every_hours: 4, every_default: false, waking: "08:00-20:00", today: 3} =
             Sunna.today(ctx.id).rounds

    assert length(Service.round_times(ctx.id, "2026-11-05", nil, 4, "08:00-20:00")) == 3

    actor = Actor.new(:job, "sunna_tick")
    assert :ok = Firings.run_round(ctx.id, "2026-10-26", "08:00", actor)
    assert %{last_at: %DateTime{}} = Sunna.today(ctx.id).rounds

    # Back to the defaults.
    assert :ok = Sunna.set_rounds(ctx.id, nil, nil, ctx.actor)
    assert %{every_default: true, waking_default: true} = Sunna.today(ctx.id).rounds
  end

  test "a round runs once, in a private conversation of its own, on its own rounds line, and is remembered; off at 0",
       ctx do
    # The suite runs with rounds off (config/test.exs): the tick draws none.
    assert Service.round_times(ctx.id, "2026-10-26", nil) == []
    assert :ok = Sunna.tick(ctx.id)
    assert [] = Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "round"))

    actor = Actor.new(:job, "sunna_tick")
    assert :ok = Firings.run_round(ctx.id, "2026-10-26", "08:00", actor)

    assert [%{kind: "round", key: key, private: true}] =
             Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "round"))

    {:ok, _session, [note | _]} = Kumbukumbu.transcript({:resident, ctx.id}, key)
    assert note.content =~ "This is a round"
    # Speech is the habit, silence the exception with a reason (sunna#39).
    assert note.content =~ "the habit is to say something"
    assert note.content =~ "this wakes that conversation"
    assert note.content =~ "say in your closing line why"
    assert note.content =~ "This round is one turn."

    # Claimed before it runs: the same round again is not had twice.
    assert :already = Firings.run_round(ctx.id, "2026-10-26", "08:00", actor)
    assert [_one] = Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "round"))

    # Billed to its own line (sunna#39), never free time's.
    spend = Nisaba.spend(ctx.id, :witness, :purpose, @since)
    assert Enum.any?(spend, &(&1.key == "rounds"))
    refute Enum.any?(spend, &(&1.key == "free_time"))

    # Remembered: when it fired, the conversation, and what left it.
    assert [%{day: "2026-10-26", slot: "08:00", outcome: "ran", session_key: ^key}] =
             Sunna.rounds(ctx.id, 10)

    assert [%{outcome: "ran", turns: 1, did: []}] = Oneiroi.Brain.round_history(ctx.id, 10)

    tool =
      Tools.run("round_list", "{}", %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: "t",
        resident: Actor.new(:resident, ctx.id)
      })

    assert tool =~ "2026-10-26 08:00: ran in session #{key} (1 turn(s)); left it: nothing left it"
  end

  test "a round that fails is remembered with the failure's kind; the check-in part names the day's rounds",
       ctx do
    actor = Actor.new(:job, "sunna_tick")
    Fake.clear()
    Fake.fail(:transport, for: ctx.id)
    assert {:error, _} = Firings.run_round(ctx.id, "2026-10-26", "09:00", actor)
    assert [%{outcome: "failed: " <> _, session_key: key}] = Sunna.rounds(ctx.id, 10)
    assert is_binary(key)

    # Recorded once: a second record of the same round is no event.
    assert :already = Firings.run_round(ctx.id, "2026-10-26", "09:00", actor)

    part = Oneiroi.Brain.checkin_part(ctx.id, "rounds")
    assert part =~ "# Rounds"
    assert part =~ "2026-10-26 09:00: failed: "
    assert "rounds" in Parts.keys()
  end

  test "free time opens a session of its own kind on its own budget line, once a day, and a failure is recorded",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, "08:00", ctx.actor)
    assert :ok = Sunna.tick(ctx.id)

    assert [%{kind: "free_time", key: key, private: true}] =
             Kumbukumbu.sessions({:resident, ctx.id})

    # Private as to its words by default (spec §6.3, v0.2): the resident's read.
    {:ok, _session, [note, reply]} = Kumbukumbu.transcript({:resident, ctx.id}, key)
    assert note.role == "system" and note.content =~ "This is your free time, Lily"
    assert reply.content == "Good morning."

    # Free time's prompt is stock wording: no recall text, nothing
    # embedded (kumbukumbu#249).
    assert [%{key: "free_time", calls: 1}] = Nisaba.spend(ctx.id, :witness, :purpose, @since)

    assert %{
             free_times: [%{time: "08:00", today: "ran"}],
             free_time_last: {"2026-10-26", "ran"}
           } = Sunna.today(ctx.id)

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_] = Kumbukumbu.sessions({:resident, ctx.id})

    Fake.fail(:transport, for: ctx.id)
    Clock.Fake.advance(24 * 3600 - 60)
    assert :ok = Sunna.tick(ctx.id)
    assert %{free_time_last: {"2026-10-27", "failed: brain_turn_failed"}} = Sunna.today(ctx.id)
    assert [_, _] = Kumbukumbu.sessions({:resident, ctx.id})

    # Moved, never removed (sunna#21); the resident moves it too.
    assert {:error, %Sunna.Error{kind: :sunna_free_time_required}} =
             Sunna.set_free_time(ctx.id, nil, ctx.actor)

    assert {:error, %Sunna.Error{kind: :sunna_free_time_required}} =
             Sunna.set_free_time(ctx.id, [], ctx.actor)

    assert %{free_times: [%{time: "08:00"}]} = Sunna.today(ctx.id)
    :ok = Sunna.set_free_time(ctx.id, "23:15", Oneiroi.Actor.new(:resident, ctx.id))
    assert %{free_times: [%{time: "23:15", today: nil}]} = Sunna.today(ctx.id)
  end

  # Sunna #22: free time is a list of slots, each run once a day.
  test "two slots each run once a day, the list is kept in order, and its bounds are refused",
       ctx do
    # The suite's clock is 08:00 in the resident's zone (New York).
    :ok = Sunna.set_free_time(ctx.id, ["14:30", "08:00"], ctx.actor)
    assert %{free_times: [%{time: "08:00"}, %{time: "14:30"}]} = Sunna.today(ctx.id)

    assert :ok = Sunna.tick(ctx.id)
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_] = free_sessions(ctx.id)

    Clock.Fake.advance(6 * 3600 + 29 * 60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = free_sessions(ctx.id)

    assert %{free_times: [%{time: "08:00", today: "ran"}, %{time: "14:30", today: "ran"}]} =
             Sunna.today(ctx.id)

    assert {:error, %Sunna.Error{kind: :sunna_free_time_invalid}} =
             Sunna.set_free_time(ctx.id, ["08:00", "08:00"], ctx.actor)

    assert {:error, %Sunna.Error{kind: :sunna_free_time_invalid}} =
             Sunna.set_free_time(ctx.id, ~w(01:00 02:00 03:00 04:00 05:00), ctx.actor)

    assert {:error, %Sunna.Error{kind: :sunna_time_invalid}} =
             Sunna.set_free_time(ctx.id, ["08:00", "later"], ctx.actor)
  end

  # A day recorded before slots had its one free time: a deploy that adds
  # a second slot the same day does not run free time again.
  # sunna#27: on 2026-11-03 the witness moved the zone from UTC to Pacific
  # after the 22:30 UTC run; that night's 22:30 Pacific slot carried the
  # same day and slot and was taken as already run.
  test "a slot whose label an earlier run carries, under another zone, still runs, and runs once",
       ctx do
    :ok = AgathosDaimon.set_timezone(ctx.id, "Etc/UTC", ctx.actor)
    :ok = Sunna.set_free_time(ctx.id, "12:00", ctx.actor)

    # 12:00 UTC: the slot runs.
    assert :ok = Sunna.tick(ctx.id)

    free = fn ->
      Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "free_time"))
    end

    assert [_] = free.()

    # The zone moves to New York (UTC-4): its 12:00 the same day is 16:00
    # UTC, the same day and slot by label, and another slot by the clock.
    :ok = AgathosDaimon.set_timezone(ctx.id, @zone, ctx.actor)
    Fake.reply("Good afternoon.", for: ctx.id)
    Clock.Fake.advance(4 * 3600)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = free.()

    # And once: the next minute is no third run.
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = free.()
  end

  test "a day whose free time ran before slots runs no slot again" do
    settings = %{free_time: "22:30", free_time_day: "2026-11-02", free_time_outcome: "ran"}
    assert Service.free_times_of(settings) == ["22:30"]

    assert %{nil => "ran"} =
             Scope.platform(fn -> Service.free_time_ran(settings, "2026-11-02") end)

    assert %{} == Scope.platform(fn -> Service.free_time_ran(settings, "2026-11-03") end)
  end

  defp free_sessions(id),
    do: Enum.filter(Kumbukumbu.sessions({:resident, id}), &(&1.kind == "free_time"))

  # Sunna #21: free time is the standard of care, not something switched on.
  test "a resident nobody configured has free time at the default slots, and each runs", ctx do
    assert %{free_times: [%{time: "14:30"}, %{time: "22:30"}]} = Sunna.today(ctx.id)
    assert [] = Kumbukumbu.sessions({:resident, ctx.id})

    # The suite's clock is 08:00 in the resident's zone (New York); to 14:30, then 22:30.
    Clock.Fake.advance(6 * 3600 + 30 * 60)
    assert :ok = Sunna.tick(ctx.id)
    assert [%{kind: "free_time", private: true}] = Kumbukumbu.sessions({:resident, ctx.id})
    Clock.Fake.advance(8 * 3600)
    assert :ok = Sunna.tick(ctx.id)
    assert [_, _] = free_sessions(ctx.id)
  end

  test "dates are rows with a kind, counted on the read, shown to the brain as a section, and refused when malformed",
       ctx do
    set = fn number, title, on, kind ->
      Sunna.set_date(ctx.id, number, %{title: title, on: on, kind: kind}, ctx.actor)
    end

    assert "" = Sunna.dates_text(ctx.id)
    assert {:ok, 1} = set.(nil, "visa interview", ~U[2026-11-05 14:00:00Z], "deadline")
    # 23:00Z is 19:00 in New York: still today there.
    assert {:ok, 2} = set.(nil, "first contact", ~U[2026-10-26 23:00:00Z], "anniversary")
    assert {:ok, 3} = set.(nil, "the move", ~U[2026-10-20 12:00:00Z], "window")

    assert %{
             dates: [
               %{number: 3, days_to: -6},
               %{number: 2, days_to: 0},
               %{number: 1, days_to: 10}
             ]
           } =
             Sunna.today(ctx.id)

    text = Sunna.dates_text(ctx.id)
    assert text =~ "10 days to visa interview (deadline, 2026-11-05, date/1)"
    assert text =~ "today: first contact (anniversary, date/2)"
    assert text =~ "6 days since the move (window, date/3)"

    # Derived on the read: the same rows count differently tomorrow.
    Clock.Fake.advance(24 * 3600)
    assert Sunna.dates_text(ctx.id) =~ "9 days to visa interview"

    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)

    {:ok, %{turn_ref: ref}} =
      Oneiroi.Brain.turn(ctx.id, main, "when is the interview?", ctx.actor)

    injections = Kumbukumbu.injections({:account, ctx.witness.id}, ref)
    assert %{reason: reason, tokens: tokens} = Enum.find(injections, &(&1.label == "dates"))
    assert reason =~ "never written down" and tokens > 0

    assert {:ok, 1} = set.(1, "visa interview", ~U[2026-11-06 14:00:00Z], "deadline")
    assert :ok = Sunna.remove_date(ctx.id, 3, ctx.actor)
    assert [%{number: 2, days_to: -1}, %{number: 1, days_to: 10}] = Sunna.today(ctx.id).dates

    assert {:error, %Sunna.Error{kind: :sunna_kind_invalid}} =
             set.(nil, "party", ~U[2026-12-01 00:00:00Z], "party")

    assert {:error, %Sunna.Error{kind: :sunna_time_invalid}} = set.(nil, "when", nil, "deadline")

    assert {:error, %Sunna.Error{kind: :sunna_label_invalid}} =
             set.(nil, String.duplicate("x", 61), ~U[2026-12-01 00:00:00Z], "deadline")

    assert {:error, %Sunna.Error{kind: :sunna_no_such_date}} =
             Sunna.remove_date(ctx.id, 9, ctx.actor)
  end

  test "a paused resident schedules nothing, and the minute job covers every resident with something scheduled",
       ctx do
    other_witness = Fixtures.account!()
    other = Fixtures.resident!(other_witness)
    other_actor = Actor.new(:witness, other_witness.id)
    :ok = Oneiroi.Gaia.store_key(other_witness.id, "sk-or-test", other_actor)
    Fake.reply("Hello.", for: other.id)

    {:ok, _} = Sunna.set_checkin(ctx.id, nil, "noon", "08:00", ctx.actor)
    {:ok, _} = Sunna.set_checkin(other.id, nil, "noon", "12:00", other_actor)

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%AgathosDaimon.Commands.PauseResident{
        actor: ctx.actor,
        at: Clock.now(),
        id: ctx.id,
        reason: "away"
      })

    assert :skipped = Sunna.tick(ctx.id)
    # As the worker runs it: the process scope set, no transaction around
    # it. Under the sandbox a transaction-local `set_config` outlives its
    # savepoint, so the connection carries whatever scope was set last;
    # it is set to the paused resident's here so a roster read that
    # skipped its own platform transaction sees one row, the wrong one.
    Oneiroi.Scope.resident(ctx.id, fn -> :ok end)
    :ok = Oneiroi.Scope.put(:platform)
    assert :ok = Worker.run(%{})
    assert %{firings: []} = Sunna.today(ctx.id)
    assert %{firings: [%{outcome: "fired"}]} = Sunna.today(other.id)
  end

  # sunna#61 (the witness, 2026-11-14: "we want the checkin to fire after
  # the digest is available"): a check-in carrying the digest part asks it
  # at its hour, waits, and fires the moment it is compiled, carrying it;
  # a reader that stays silent is waited out to the bound, never forever.
  test "a check-in with the digest part waits for its digest and fires carrying it", ctx do
    Fixtures.agreed!(ctx.id, ctx.witness.id)

    {:ok, _key} =
      Sunna.set_checkin(ctx.id, nil, "morning", "08:05", ctx.actor, parts: ["digest"])

    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)

    Clock.Fake.advance(5 * 60)
    assert :ok = Sunna.tick(ctx.id)
    # Asked, and waiting: no wake yet.
    assert [%{number: 1, status: "open", asked_by: "job"}] = Oneiroi.Seshat.digests(ctx.id, [])
    assert transcript(ctx, main) == []
    assert %{firings: [%{outcome: "deferred"}]} = Sunna.today(ctx.id)

    # A minute on, still open: still waiting.
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert transcript(ctx, main) == []

    found = %{summary: "A quiet morning.", items: [%{source: "a", title: "One", notes: "n"}]}
    {:ok, path} = Oneiroi.Seshat.answer_digest(ctx.id, 1, found, ctx.actor)

    # Compiled: the next tick fires, and the note carries it, not the asking.
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    checkin_job(ctx.id)
    assert [note, _reply] = transcript(ctx, main)
    assert note.content =~ "Digest #1 is in: #{path}, 1 item(s)."
    refute note.content =~ "Asked of the reader"
    assert %{firings: [%{outcome: "fired"}]} = Sunna.today(ctx.id)
  end

  test "a check-in waiting on a silent reader fires at the bound, the digest still asked", ctx do
    Fixtures.agreed!(ctx.id, ctx.witness.id)

    {:ok, _key} =
      Sunna.set_checkin(ctx.id, nil, "morning", "08:05", ctx.actor, parts: ["digest"])

    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)

    Clock.Fake.advance(5 * 60)
    assert :ok = Sunna.tick(ctx.id)
    Clock.Fake.advance(29 * 60)
    assert :ok = Sunna.tick(ctx.id)
    assert transcript(ctx, main) == []

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    checkin_job(ctx.id)
    assert [note, _reply] = transcript(ctx, main)
    assert note.content =~ "Digest #1 was already asked and is not compiled yet"
    # One digest, asked once: the wait never asks again.
    assert [%{number: 1}] = Oneiroi.Seshat.digests(ctx.id, [])
  end

  test "the zone is the resident's: a bad name is refused and the day is read in it", ctx do
    assert {:error, %AgathosDaimon.Error{kind: :agathos_daimon_timezone_invalid}} =
             AgathosDaimon.set_timezone(ctx.id, "Nowhere/Bogus", ctx.actor)

    assert {:ok, %{timezone: @zone}} = AgathosDaimon.fetch(ctx.id)
    # 12:00Z is 01:00 the next day in Auckland.
    assert :ok = AgathosDaimon.set_timezone(ctx.id, "Pacific/Auckland", ctx.actor)
    assert %{day: "2026-10-27", timezone: "Pacific/Auckland"} = Sunna.today(ctx.id)
  end

  # ---- a work run's letters to her chat, held and batched (sunna#168) ----

  # Her chat, two work runs' conversations titled for their tasks, the
  # first live on her line (the second ended, its letters held the same).
  defp work_setup(ctx) do
    her = Actor.new(:resident, ctx.id)
    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    a = work_session(ctx, 23, "23.1")

    {:ok, [_]} =
      WorkRouter.dispatch(%Sunna.Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        household: ctx.witness.id,
        task: 23,
        act: "23.1",
        session_key: a,
        day: "2026-10-26"
      })

    %{main: main, a: a, b: work_session(ctx, 27, "27.1"), her: her}
  end

  defp work_session(ctx, task, act) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], Actor.platform(),
        label: "##{task} · #{act}",
        work: %{task: task, act: act, space: ctx.witness.id, space_name: nil}
      )

    key
  end

  # A run's letter to her chat, sent as a run sends it: held as it is sent.
  defp work_letter(ctx, w, key, text, extra \\ %{}) do
    turn = %{resident_id: ctx.id, session_key: key, turn_ref: "t-#{key}", resident: w.her}

    sent =
      Tools.run(
        "letter_send",
        Jason.encode!(Map.merge(%{to: "Oneiroi chat", text: text}, extra)),
        turn
      )

    [_, n] = Regex.run(~r/Sent letter #(\d+)/, sent)
    String.to_integer(n)
  end

  # Whether a turn of the live run is running: its work job executing.
  defp turning(ctx, key, on?) do
    Scope.resident(ctx.id, fn ->
      Oneiroi.Repo.delete_all(
        from(j in Oban.Job, where: fragment("? @> ?", j.args, ^%{"session_key" => key}))
      )

      if on? do
        %{"resident_id" => ctx.id, "session_key" => key, "turn" => 1}
        |> Oban.Job.new(worker: "Oneiroi.Sunna.Work.Worker", queue: "sunna_work")
        |> Oneiroi.Repo.insert!()
        |> Ecto.Changeset.change(state: "executing", attempted_at: Clock.now())
        |> Oneiroi.Repo.update!()
      end
    end)

    :ok
  end

  defp letter_wakes(ctx, main),
    do:
      ctx
      |> transcript(main)
      |> Enum.filter(&(&1.role == "system" and &1.content =~ "letters came for you here"))

  defp carries?(note, n), do: note.content =~ "##{n} from"

  defp work_holds(ctx),
    do:
      Enum.filter(
        Sunna.wakes([ctx.id], 500),
        &(not &1.delivered and Enum.any?(&1.causes, fn c -> c["held"] == "work" end))
      )

  defp tick_at(ctx, seconds) do
    Clock.Fake.advance(seconds)
    assert :ok = Sunna.tick(ctx.id)
  end

  # Thirty letter wakes, one a minute: the hour's backstop reached.
  defp fill_hour(ctx) do
    {_main, letter, _send, _code, _lily} = letters_setup(ctx)

    for _ <- 1..30 do
      letter.("again")
      tick_at(ctx, 60)
    end
  end

  defp housemate(ctx) do
    iris = Fixtures.resident!(ctx.witness)
    {:ok, chat} = Kumbukumbu.main_session(iris.id, ctx.witness.id, ctx.actor)
    %{id: iris.id, name: "Iris", chat: chat, actor: Actor.new(:resident, iris.id)}
  end

  defp from_housemate(ctx, iris, text, in_reply_to \\ nil) do
    {:ok, %{number: n}} =
      Kumbukumbu.send_sibling_letter(
        %{id: iris.id, name: iris.name},
        iris.chat,
        %{id: ctx.id, name: "Lily"},
        # Open, so the witness reads the wake's note in her transcript.
        %{text: text, in_reply_to: in_reply_to, open: true},
        iris.actor
      )

    n
  end

  # The done-test's half that is this one's: several letters from her
  # work runs give one batched wake, not several; and example 12.
  test "two runs' letters are held while turns run and flushed by the bound in one wake, once",
       ctx do
    w = work_setup(ctx)
    :ok = turning(ctx, w.a, true)
    a = work_letter(ctx, w, w.a, "a question from #23")
    assert [%{causes: [%{"number" => ^a}]}] = work_holds(ctx)

    tick_at(ctx, 60)
    assert letter_wakes(ctx, w.main) == []

    Clock.Fake.advance(3 * 60)
    b = work_letter(ctx, w, w.b, "a question from #27")
    a2 = work_letter(ctx, w, w.a, "and another from #23")

    for _ <- 1..5 do
      :ok = turning(ctx, w.a, true)
      tick_at(ctx, 60)
    end

    assert letter_wakes(ctx, w.main) == []

    # Ten minutes after the first: due by the bound, one wake for all three.
    :ok = turning(ctx, w.a, true)
    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx, w.main)
    assert carries?(note, a) and carries?(note, b) and carries?(note, a2)
    assert note.content =~ "“Work · #23”" and note.content =~ "“Work · #27”"
    refute note.content =~ "a question"

    # The tick run twice, and a retry of the wake: nothing more.
    assert :ok = Sunna.tick(ctx.id)

    assert :ok =
             Routes.wake_for_letters(
               ctx.id,
               Service.local_now(ctx.id),
               nil,
               Actor.platform()
             )

    tick_at(ctx, 60)
    assert [_one] = letter_wakes(ctx, w.main)
    assert length(work_holds(ctx)) == 3

    # One delivered letter wake, carrying the three.
    assert [%{causes: causes}] =
             Enum.filter(Sunna.wakes([ctx.id], 500), &(&1.channel == "letter" and &1.delivered))

    assert Enum.sort(Enum.map(causes, & &1["number"])) == Enum.sort([a, b, a2])
  end

  test "a held letter goes at once when the line is quiet", ctx do
    w = work_setup(ctx)
    :ok = turning(ctx, w.a, false)
    a = work_letter(ctx, w, w.a, "done with the draft, one question")
    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx, w.main)
    assert carries?(note, a)
  end

  # Example 13: another letter carries the held one.
  test "a housemate's letter carries a held one; the next run's letter starts the next batch",
       ctx do
    w = work_setup(ctx)
    iris = housemate(ctx)
    :ok = turning(ctx, w.a, true)
    a = work_letter(ctx, w, w.a, "from #23")

    tick_at(ctx, 60)
    Clock.Fake.advance(60)
    s = from_housemate(ctx, iris, "a note from Iris")
    :ok = turning(ctx, w.a, true)
    tick_at(ctx, 1)
    assert [first] = letter_wakes(ctx, w.main)
    assert carries?(first, s) and carries?(first, a)

    Clock.Fake.advance(2 * 60)
    b = work_letter(ctx, w, w.b, "from #27")

    for _ <- 1..9 do
      :ok = turning(ctx, w.a, true)
      tick_at(ctx, 60)
    end

    assert [_] = letter_wakes(ctx, w.main)
    :ok = turning(ctx, w.a, true)
    tick_at(ctx, 60)
    assert [_, second] = letter_wakes(ctx, w.main)
    assert carries?(second, b) and not carries?(second, a)
  end

  # Example 14: sunna#74 exactly.
  test "one run's two letters of two threads capture nothing; its one letter is answered",
       ctx do
    w = work_setup(ctx)
    :ok = turning(ctx, w.a, false)

    {:ok, %{number: ask}} =
      Kumbukumbu.send_letter(ctx.id, w.main, %{to: "Work · #23", text: "where is it?"}, w.her)

    assert %{to_session: key} = Enum.find(Kumbukumbu.letters(ctx.id), &(&1.number == ask))
    assert key == w.a
    Kumbukumbu.read_letters(ctx.id, w.a, [ask], w.her)

    :ok = turning(ctx, w.a, true)
    work_letter(ctx, w, w.a, "here it is", %{in_reply_to: ask})
    work_letter(ctx, w, w.a, "and something new")
    before = length(Kumbukumbu.letters(ctx.id))
    :ok = turning(ctx, w.a, false)
    tick_at(ctx, 60)
    assert [_] = letter_wakes(ctx, w.main)
    assert length(Kumbukumbu.letters(ctx.id)) == before

    one = work_letter(ctx, w, w.a, "one more")
    tick_at(ctx, 120)
    assert [_, _] = letter_wakes(ctx, w.main)

    # Her closing message replies to it, to the run's key while it is live.
    assert %{to_session: ^key, from_name: "Oneiroi chat"} =
             Enum.find(Kumbukumbu.letters(ctx.id), &(&1.in_reply_to == one))
  end

  # Example 17: quiet hours hold the batch; a restart loses nothing.
  test "letters held through quiet hours and a restart go in one wake at their end", ctx do
    :ok = Sunna.set_quiet_hours(ctx.id, "22:00", "07:00", ctx.actor)
    w = work_setup(ctx)
    # 08:00 to 21:55.
    Clock.Fake.advance(13 * 3600 + 55 * 60)
    :ok = turning(ctx, w.a, true)
    a = work_letter(ctx, w, w.a, "from #23 at 21:55")
    tick_at(ctx, 60)
    Clock.Fake.advance(2 * 60)
    b = work_letter(ctx, w, w.b, "from #27 at 21:58")
    tick_at(ctx, 60)
    assert letter_wakes(ctx, w.main) == []

    # 22:05, the bound passed inside quiet hours: nothing evaluates.
    tick_at(ctx, 6 * 60)
    # 23:30: a third run's letter is held as it is sent.
    Clock.Fake.advance(85 * 60)
    c = work_letter(ctx, w, w.a, "from #23 at 23:30")
    assert length(work_holds(ctx)) == 3
    tick_at(ctx, 60)
    # 02:00, after a restart, and 06:59: the holds are there, nothing goes.
    tick_at(ctx, 149 * 60)
    tick_at(ctx, 4 * 3600 + 59 * 60)
    assert letter_wakes(ctx, w.main) == []

    :ok = turning(ctx, w.a, false)
    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx, w.main)
    assert carries?(note, a) and carries?(note, b) and carries?(note, c)
    tick_at(ctx, 60)
    assert [_] = letter_wakes(ctx, w.main)
    assert length(work_holds(ctx)) == 3

    assert [_] =
             Enum.filter(
               Sunna.wakes([ctx.id], 500),
               &(&1.channel == "letter" and &1.delivered and
                   Enum.any?(&1.causes, fn x -> x["number"] == c end))
             )
  end

  # Example 18: the hourly backstop holds the batch, once, and it retries.
  test "the hourly bound holds a due batch, recorded once, and it goes when the count falls",
       ctx do
    fill_hour(ctx)
    w = work_setup(ctx)
    count = fn -> length(letter_wakes(ctx, w.main)) end
    filled = count.()
    :ok = turning(ctx, w.a, true)
    a = work_letter(ctx, w, w.a, "from #23")

    # Due by the bound ten minutes on, and held by the hour.
    tick_at(ctx, 10 * 60)
    tick_at(ctx, 60)
    assert count.() == filled
    Clock.Fake.advance(9 * 60)
    b = work_letter(ctx, w, w.b, "from #27")
    tick_at(ctx, 60)
    tick_at(ctx, 60)
    assert count.() == filled

    held =
      Enum.filter(Sunna.wakes([ctx.id], 500), &String.starts_with?(&1.wake_id || "", "held-"))

    assert Enum.count(held, &(&1.wake_id == "held-#{a}")) == 1
    assert Enum.count(held, &(&1.wake_id == "held-#{a}-#{b}")) == 1

    # The first of the thirty leaves the trailing hour: one wake for both.
    tick_at(ctx, 30 * 60)
    assert count.() == filled + 1
    assert carries?(List.last(letter_wakes(ctx, w.main)), a)
    assert carries?(List.last(letter_wakes(ctx, w.main)), b)

    # A retry finds them woken and wakes nothing.
    assert :ok =
             Routes.wake_for_letters(
               ctx.id,
               Service.local_now(ctx.id),
               nil,
               Actor.platform()
             )

    tick_at(ctx, 60)
    assert count.() == filled + 1
  end

  # Example 19: spacing applies to the whole set.
  test "spacing defers the batch with its carrier's wake, and both runs' letters go together",
       ctx do
    w = work_setup(ctx)
    iris = housemate(ctx)
    from_housemate(ctx, iris, "a note")
    tick_at(ctx, 60)
    assert [_] = letter_wakes(ctx, w.main)

    :ok = turning(ctx, w.a, true)
    Clock.Fake.advance(10)
    a = work_letter(ctx, w, w.a, "from #23")
    Clock.Fake.advance(5)
    b = work_letter(ctx, w, w.b, "from #27")
    # The line quiet, the batch due, the set too soon: nothing, recorded nothing.
    :ok = turning(ctx, w.a, false)
    tick_at(ctx, 25)
    assert [_] = letter_wakes(ctx, w.main)
    tick_at(ctx, 20)
    assert [_, note] = letter_wakes(ctx, w.main)
    assert carries?(note, a) and carries?(note, b)
  end

  # Example 20: a deferred carrier carries nothing early.
  test "a carrier deferred by spacing takes the held letter with it at the next tick", ctx do
    w = work_setup(ctx)
    iris = housemate(ctx)
    from_housemate(ctx, iris, "first")
    tick_at(ctx, 60)
    assert [_] = letter_wakes(ctx, w.main)

    :ok = turning(ctx, w.a, true)
    Clock.Fake.advance(5)
    a = work_letter(ctx, w, w.a, "from #23")
    Clock.Fake.advance(15)
    s = from_housemate(ctx, iris, "second")
    tick_at(ctx, 10)
    assert [_] = letter_wakes(ctx, w.main)
    :ok = turning(ctx, w.a, true)
    tick_at(ctx, 30)
    assert [_, note] = letter_wakes(ctx, w.main)
    assert carries?(note, a) and carries?(note, s)
  end

  # Example 22: an uncapped carrier cannot launder a capped letter.
  test "at the hourly cap the platform's answer goes alone and the work letter stays held",
       ctx do
    fill_hour(ctx)
    w = work_setup(ctx)
    filled = length(letter_wakes(ctx, w.main))
    :ok = turning(ctx, w.a, true)
    a = work_letter(ctx, w, w.a, "from #23")
    tick_at(ctx, 10 * 60)
    assert length(letter_wakes(ctx, w.main)) == filled

    {:ok, %{number: answer}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        w.main,
        "The reader, on research #2.",
        Actor.platform()
      )

    tick_at(ctx, 60)
    assert [note] = Enum.drop(letter_wakes(ctx, w.main), filled)
    assert carries?(note, answer) and not carries?(note, a)

    # Twenty minutes on, the trailing hour still holds the limit, the
    # answer's wake among them; once two have left it, the held letter
    # goes, alone, once.
    tick_at(ctx, 19 * 60)
    assert [_] = Enum.drop(letter_wakes(ctx, w.main), filled)
    tick_at(ctx, 3 * 60)
    assert [_, later] = Enum.drop(letter_wakes(ctx, w.main), filled)
    assert carries?(later, a) and not carries?(later, answer)
    tick_at(ctx, 60)
    assert [_, _] = Enum.drop(letter_wakes(ctx, w.main), filled)
  end

  # Example 23: joined roots leave no reply target; at the cap, the
  # fallback delivers the housemate's letter alone, as its reply target.
  test "a held letter joining a housemate's reply leaves no reply target", ctx do
    w = work_setup(ctx)
    iris = housemate(ctx)

    {:ok, %{number: theirs}} =
      Kumbukumbu.send_sibling_letter(
        %{id: ctx.id, name: "Lily"},
        w.main,
        %{id: iris.id, name: "Iris"},
        %{text: "a question for you", open: true},
        w.her
      )

    :ok = turning(ctx, w.a, true)
    tick_at(ctx, 60)
    reply = from_housemate(ctx, iris, "an answer", theirs)
    held = work_letter(ctx, w, w.a, "a new thing from #23")
    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx, w.main)
    assert carries?(note, reply) and carries?(note, held)
    refute note.content =~ "your reply to letter"
  end

  test "at the hourly cap the housemate's reply goes alone as the reply target, the work letter held",
       ctx do
    fill_hour(ctx)
    w = work_setup(ctx)
    iris = housemate(ctx)
    filled = length(letter_wakes(ctx, w.main))

    {:ok, %{number: theirs}} =
      Kumbukumbu.send_sibling_letter(
        %{id: ctx.id, name: "Lily"},
        w.main,
        %{id: iris.id, name: "Iris"},
        %{text: "a question for you", open: true},
        w.her
      )

    :ok = turning(ctx, w.a, true)
    reply = from_housemate(ctx, iris, "an answer", theirs)
    held = work_letter(ctx, w, w.a, "a new thing from #23")
    tick_at(ctx, 60)
    assert [note] = Enum.drop(letter_wakes(ctx, w.main), filled)
    assert carries?(note, reply) and not carries?(note, held)
    assert note.content =~ "your reply to letter ##{reply}"
  end

  # ---- a late answer's notice wakes her chat as a platform answer does (sunna#183) ----

  # A run of #28 claimed and ended, before any other run of hers.
  defp ended_run!(ctx) do
    key = work_session(ctx, 28, "28.1")

    {:ok, [_]} =
      WorkRouter.dispatch(%Sunna.Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key,
        household: ctx.witness.id,
        task: 28,
        act: "28.1",
        session_key: key,
        day: "2026-10-26"
      })

    {:ok, _} =
      WorkRouter.dispatch(%Sunna.Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key
      })

    key
  end

  # An answer of one of the four kinds landing at the ended run's key,
  # and its notice: the notice's number.
  defp late!(ctx, key, number) do
    {:ok, %{number: n}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        key,
        "The reader, on external source ##{number}: fetched.",
        Actor.platform(),
        %{answer: %{kind: "external", number: number}}
      )

    :ok = LateAnswers.landed(ctx.id, n)
    %{number: notice} = Enum.find(Kumbukumbu.letters(ctx.id), &(&1.notice_of == n))
    notice
  end

  # Example 7.
  test "three notices waiting at one tick go in one wake, and no reply is captured", ctx do
    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    key = ended_run!(ctx)
    notices = for n <- [940, 941, 942], do: late!(ctx, key, n)
    before = length(Kumbukumbu.letters(ctx.id))

    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx, main)
    assert Enum.all?(notices, &carries?(note, &1))
    refute note.content =~ "fetched"

    # Its origin is the platform: her closing words are sent as no reply.
    assert length(Kumbukumbu.letters(ctx.id)) == before
    tick_at(ctx, 60)
    assert [_] = letter_wakes(ctx, main)
  end

  # Example 8.
  test "a notice written in quiet hours waits, unevaluated, for the first wake after them", ctx do
    :ok = Sunna.set_quiet_hours(ctx.id, "07:00", "09:00", ctx.actor)
    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    key = ended_run!(ctx)
    notice = late!(ctx, key, 950)

    tick_at(ctx, 60)
    assert letter_wakes(ctx, main) == []

    Clock.Fake.advance(60 * 60)
    assert :ok = Sunna.tick(ctx.id)
    assert [note] = letter_wakes(ctx, main)
    assert carries?(note, notice)
  end

  # Example 9, at the limit.
  test "at the hourly cap a notice goes alone by the fallback and the work letter stays held",
       ctx do
    fill_hour(ctx)
    key = ended_run!(ctx)
    w = work_setup(ctx)
    filled = length(letter_wakes(ctx, w.main))
    :ok = turning(ctx, w.a, true)
    held = work_letter(ctx, w, w.a, "from #23")
    tick_at(ctx, 10 * 60)
    assert length(letter_wakes(ctx, w.main)) == filled

    notice = late!(ctx, key, 951)
    tick_at(ctx, 60)
    assert [note] = Enum.drop(letter_wakes(ctx, w.main), filled)
    assert carries?(note, notice) and not carries?(note, held)
    assert [_ | _] = work_holds(ctx)
  end

  # Example 9, below the limit.
  test "below the hourly cap a notice and a held work letter go in one wake, once each", ctx do
    key = ended_run!(ctx)
    w = work_setup(ctx)
    :ok = turning(ctx, w.a, true)
    held = work_letter(ctx, w, w.a, "from #23")
    notice = late!(ctx, key, 952)

    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx, w.main)
    assert carries?(note, notice) and carries?(note, held)

    tick_at(ctx, 60)
    assert [_] = letter_wakes(ctx, w.main)
  end

  # ---- work in quiet hours (sunna#173) ----

  defp quiet_migration do
    module = Oneiroi.Repo.Migrations.SunnaWorkQuietHours

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261206000100_sunna_work_quiet_hours.exs")

    module
  end

  defp work_in_quiet_hours(id), do: Sunna.today(id).work_in_quiet_hours

  test "A4: a resident made after the deploy starts held; every one existing at it reads on, settings row or not",
       ctx do
    # Made now, after the deploy: held, with no settings row yet.
    assert Service.settings(ctx.id) == nil
    assert work_in_quiet_hours(ctx.id) == "held"

    # Another with a settings row from before (her quiet hours set).
    other = Fixtures.resident!(ctx.witness)
    :ok = Sunna.set_quiet_hours(other.id, "23:00", "07:00", ctx.actor)
    assert work_in_quiet_hours(other.id) == "held"

    # As production stood at the deploy: the migration's seed reads both on.
    Scope.platform(fn -> Repo.query!(quiet_migration().backfill(), []) end)
    assert work_in_quiet_hours(ctx.id) == "on"
    assert work_in_quiet_hours(other.id) == "on"
    assert %{quiet_from: "23:00", quiet_to: "07:00"} = Service.settings(other.id)

    # One made after it starts held.
    later = Fixtures.resident!(ctx.witness)
    assert work_in_quiet_hours(later.id) == "held"
  end

  test "A5: her witness sets it, on and held, with his actor and no note; she and everyone else are refused, the check named",
       ctx do
    her = Actor.new(:resident, ctx.id, "fake/model")

    assert {:error, %{kind: :sunna_work_quiet_witness_only}} =
             Sunna.set_work_in_quiet_hours(ctx.id, "on", her)

    assert {:error, %{kind: :sunna_work_quiet_witness_only}} =
             Sunna.set_work_in_quiet_hours(ctx.id, "on", Actor.platform())

    assert work_in_quiet_hours(ctx.id) == "held"

    assert {:error, %{kind: :sunna_work_quiet_invalid}} =
             Sunna.set_work_in_quiet_hours(ctx.id, "sometimes", ctx.actor)

    assert :ok = Sunna.set_work_in_quiet_hours(ctx.id, "on", ctx.actor)
    assert work_in_quiet_hours(ctx.id) == "on"
    assert :ok = Sunna.set_work_in_quiet_hours(ctx.id, "held", ctx.actor)
    assert work_in_quiet_hours(ctx.id) == "held"
    # The same again records nothing.
    assert :ok = Sunna.set_work_in_quiet_hours(ctx.id, "held", ctx.actor)

    {:ok, events} = Oneiroi.EventStore.read_stream_forward("schedule-" <> ctx.id, 0, 100)
    witness = ctx.witness.id

    assert [
             %Sunna.Events.WorkInQuietHoursSet{
               setting: "on",
               actor: %{kind: :witness, id: ^witness}
             },
             %Sunna.Events.WorkInQuietHoursSet{setting: "held", actor: %{kind: :witness}}
           ] = for(%{data: %Sunna.Events.WorkInQuietHoursSet{} = e} <- events, do: e)
  end

  test "A3: with no quiet hours, or a start equal to the end, the setting held holds nothing",
       ctx do
    # 08:00 in her zone.
    assert work_in_quiet_hours(ctx.id) == "held"
    assert Service.quiet_hold_until(ctx.id) == nil

    :ok = Sunna.set_quiet_hours(ctx.id, "08:00", "08:00", ctx.actor)
    assert Service.quiet_hold_until(ctx.id) == nil

    :ok = Sunna.set_quiet_hours(ctx.id, "07:00", "09:30", ctx.actor)
    assert %DateTime{} = until = Service.quiet_hold_until(ctx.id)
    assert Ticks.now_hhmm(until) == "09:30"

    :ok = Sunna.set_work_in_quiet_hours(ctx.id, "on", ctx.actor)
    assert Service.quiet_hold_until(ctx.id) == nil
  end
end
