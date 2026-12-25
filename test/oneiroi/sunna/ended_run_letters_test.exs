defmodule Oneiroi.Sunna.EndedRunLettersTest do
  @moduledoc """
  Her own letter to an ended work run (kumbukumbu#145, sunna#185): her
  Oneiroi chat's letter to a run that has ended is refused at send, every
  other sender's goes on to her chat as kumbukumbu#138 says, a letter
  wake never offers an ended run's letter as its reply target, and a
  reply refused because its run ended mid-wake comes back quiet. Run A is
  27.1's, titled `Work · #27`, key kA, throughout; "ended" is its end
  recorded (sunna#163).
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.WorkLetters
  alias Oneiroi.Sunna.WorkRouter
  alias Oneiroi.Sunna.WorkTitle

  @answer "Thanks, that settles it."

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    iris = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, actor)
    {:ok, iris_chat} = Kumbukumbu.main_session(iris.id, witness.id, actor)
    Fake.reply(@answer, for: lily.id)
    on_exit(fn -> Fake.clear(for: lily.id) end)

    {:ok,
     id: lily.id,
     h: witness.id,
     witness: witness,
     actor: actor,
     her: Actor.new(:resident, lily.id),
     chat: chat,
     lily: %{id: lily.id, name: "Lily"},
     iris: %{id: iris.id, name: "Iris"},
     iris_chat: iris_chat}
  end

  # A run's conversation, opened as the work loop opens it, and its run
  # claimed on her work stream.
  defp run!(ctx, task, act) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], Actor.platform(),
        label: "##{task} a task · #{act}",
        work: WorkTitle.session_work(%{task: task, act: act, household: ctx.h})
      )

    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key,
        household: ctx.h,
        task: task,
        act: act,
        session_key: key,
        day: "2026-10-26"
      })

    key
  end

  defp end!(ctx, key, how \\ []) do
    {:ok, _} =
      WorkRouter.dispatch(
        struct!(
          Commands.EndActivityRun,
          [actor: Actor.platform(), at: Clock.now(), id: ctx.id, run_id: key] ++ how
        )
      )

    :ok
  end

  # Whether a turn of the run is running: its work job executing.
  defp turning(ctx, key, on?) do
    Scope.resident(ctx.id, fn ->
      Oneiroi.Repo.delete_all(
        from(j in Oban.Job, where: fragment("? @> ?", j.args, ^%{"session_key" => key}))
      )

      if on? do
        %{"resident_id" => ctx.id, "session_key" => key, "turn" => 1}
        |> Oban.Job.new(worker: "Oneiroi.Sunna.WorkWorker", queue: "sunna_work")
        |> Oneiroi.Repo.insert!()
        |> Ecto.Changeset.change(state: "executing", attempted_at: Clock.now())
        |> Oneiroi.Repo.update!()
      end
    end)

    :ok
  end

  defp turn(ctx, key),
    do: %{resident_id: ctx.id, session_key: key, turn_ref: "t-#{key}", resident: ctx.her}

  # A letter sent as a conversation sends it, through letter_send.
  defp letter_send(ctx, key, args),
    do: Tools.run("letter_send", Jason.encode!(args), turn(ctx, key))

  # A run's letter to her chat, sent as a run sends it: held as it is sent.
  defp work_letter(ctx, key, text) do
    sent = letter_send(ctx, key, %{to: "Oneiroi chat", text: text})
    [_, n] = Regex.run(~r/Sent letter #(\d+)/, sent)
    String.to_integer(n)
  end

  defp letters(ctx), do: Kumbukumbu.letters(ctx.id)
  defp letter(ctx, n), do: Enum.find(letters(ctx), &(&1.number == n))
  defp numbers(letters), do: Enum.map(letters, & &1.number)

  defp transcript(ctx) do
    {:ok, _session, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.chat)
    messages
  end

  defp chat_wakes(ctx),
    do:
      Enum.filter(
        transcript(ctx),
        &(&1.role == "system" and &1.content =~ "letters came for you here")
      )

  defp tick_at(ctx, seconds) do
    Clock.Fake.advance(seconds)
    assert :ok = Sunna.tick(ctx.id)
  end

  defp returned(ctx),
    do: Enum.filter(letters(ctx), &(&1.text =~ "could not be sent as its reply"))

  # A returned letter's head: what comes before her words, or before the
  # line saying where they are kept.
  defp head(text), do: text |> String.split(" What you said", parts: 2) |> hd()

  # The ended-run kind's remedy, from its one registry entry (sunna#185).
  defp remedy do
    {_kind, _meaning, opts} = List.keyfind(Kumbukumbu.errors(), :kumbukumbu_letter_run_ended, 0)
    opts[:remedy]
  end

  # That remedy as the returned head gives it: a sentence of its own.
  defp remedy_sentence do
    {first, rest} = String.split_at(remedy(), 1)
    String.upcase(first) <> rest <> "."
  end

  # The run ends while her wake's turn runs, after the evaluation named
  # its letter as the reply target; her turn answers `answer`.
  defp race!(ctx, answer) do
    a = run!(ctx, 27, "27.1")
    n = work_letter(ctx, a, "a question from #27")

    Fake.script(
      fn _request ->
        # Once: a second call finds it ended already.
        _ =
          WorkRouter.dispatch(%Commands.EndActivityRun{
            actor: Actor.platform(),
            at: Clock.now(),
            id: ctx.id,
            run_id: a
          })

        {:ok, answer}
      end,
      for: ctx.id
    )

    tick_at(ctx, 60)
    n
  end

  defp parallel!(ctx, runs) do
    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.SetWorkParallel{
        actor: ctx.actor,
        at: Clock.now(),
        id: ctx.id,
        runs: runs,
        ceiling: 4,
        ceiling_of: :platform,
        note: "two at once"
      })
  end

  # ---- kumbukumbu#145: refused at send, her chat alone ----

  test "example 1: her chat's letter to an ended run by title is refused, naming it, and nothing is written or woken",
       ctx do
    a = run!(ctx, 27, "27.1")
    :ok = end!(ctx, a)
    before = length(letters(ctx))

    said = letter_send(ctx, ctx.chat, %{to: "Work · #27", text: "one more thing"})

    assert said =~ "Not done"
    assert said =~ "“Work · #27” (task #27, activity 27.1) has ended"
    assert said =~ "no letter was sent"
    assert said =~ ~s|queue (action: "task_note")| and said =~ ~s|queue (action: "question")|
    assert said =~ "once a run of the task is live"
    refute said =~ "Sent letter"

    assert length(letters(ctx)) == before
    tick_at(ctx, 60)
    tick_at(ctx, 60)
    assert chat_wakes(ctx) == []
    assert length(letters(ctx)) == before
  end

  test "example 2: her chat's letter to an ended run by key is the same refusal", ctx do
    a = run!(ctx, 27, "27.1")
    :ok = end!(ctx, a)
    before = length(letters(ctx))

    assert {:error, %{kind: :kumbukumbu_letter_run_ended, details: details}} =
             Kumbukumbu.send_letter(
               ctx.id,
               ctx.chat,
               %{to: "Work · #27", to_session: a, text: "one more thing"},
               ctx.her
             )

    assert details[:title] == "Work · #27"
    assert details[:task] == 27 and details[:act] == "27.1"

    assert length(letters(ctx)) == before
    tick_at(ctx, 60)
    assert chat_wakes(ctx) == []
  end

  test "example 3: her chat's letter to a live run goes to its key, unchanged", ctx do
    a = run!(ctx, 27, "27.1")
    said = letter_send(ctx, ctx.chat, %{to: "Work · #27", text: "how is it going?"})
    assert [_, n] = Regex.run(~r/Sent letter #(\d+)/, said)
    n = String.to_integer(n)

    assert %{to_name: "Work · #27", to_session: ^a, meant_for: nil} = letter(ctx, n)
    assert n in numbers(Kumbukumbu.inbox(ctx.id, a))
  end

  test "example 7: the witness's letter to an ended run reaches her chat's inbox, citing it, and wakes nothing",
       ctx do
    a = run!(ctx, 27, "27.1")
    :ok = end!(ctx, a)

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.id, nil, %{to: "Work · #27", text: "a note"}, ctx.actor)

    assert %{from_name: "witness", to_name: "Oneiroi chat", to_session: nil} = l = letter(ctx, n)
    assert Kumbukumbu.letter_meant_for(l) =~ "“Work · #27” (task #27, activity 27.1)"

    tick_at(ctx, 60)
    assert chat_wakes(ctx) == []
    assert n in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
    assert Tools.run("letter_inbox", "{}", turn(ctx, ctx.chat)) =~ "##{n} from"
  end

  test "example 8: free time's letter to an ended run reaches her chat, citing it, and wakes it",
       ctx do
    a = run!(ctx, 27, "27.1")
    :ok = end!(ctx, a)

    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], Actor.platform())

    said = letter_send(ctx, free, %{to: "Work · #27", text: "an idea for the task"})
    assert [_, n] = Regex.run(~r/Sent letter #(\d+)/, said)
    n = String.to_integer(n)

    assert %{from_name: "Free time", from_session: ^free, to_name: "Oneiroi chat"} =
             l = letter(ctx, n)

    assert Kumbukumbu.letter_meant_for(l) =~ "task #27, activity 27.1"
    refute WorkLetters.held?(l)

    tick_at(ctx, 60)
    assert [note] = chat_wakes(ctx)
    assert note.content =~ "##{n} from"
    assert note.content =~ "task #27, activity 27.1"
  end

  test "example 9: a housemate's answer in an ended run's thread reaches her chat, citing it, and wakes it",
       ctx do
    a = run!(ctx, 27, "27.1")

    {:ok, %{number: theirs}} =
      Kumbukumbu.send_sibling_letter(ctx.lily, a, ctx.iris, %{text: "Can you check?"}, ctx.her)

    :ok = end!(ctx, a)

    {:ok, %{number: arrived}} =
      Kumbukumbu.send_sibling_letter(
        ctx.iris,
        ctx.iris_chat,
        ctx.lily,
        # Open, so the witness reads the wake's note.
        %{text: "Checked.", in_reply_to: theirs, open: true},
        Actor.new(:resident, ctx.iris.id)
      )

    assert %{to_name: "Oneiroi chat", meant_for: %{"key" => ^a}} = letter(ctx, arrived)
    assert arrived in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))

    tick_at(ctx, 60)
    assert [note] = chat_wakes(ctx)
    assert note.content =~ "##{arrived} from your housemate"
    assert note.content =~ "task #27, activity 27.1"
  end

  # ---- sunna#185: no reply target for an ended run's letter ----

  test "example 4: a run's letter flushed after the run ended is no reply target; her answer stays in the chat",
       ctx do
    a = run!(ctx, 27, "27.1")
    # 10:00: A writes while its turn runs, so the letter is held.
    :ok = turning(ctx, a, true)
    n = work_letter(ctx, a, "a question from #27")
    assert WorkLetters.held?(letter(ctx, n))

    # 10:03: A finishes.
    Clock.Fake.advance(3 * 60)
    :ok = end!(ctx, a)
    :ok = turning(ctx, a, false)
    before = length(letters(ctx))

    # The flush: #n alone.
    tick_at(ctx, 60)
    assert [note] = chat_wakes(ctx)
    assert note.content =~ "##{n} from your own conversation “Work · #27”"

    assert note.content =~
             "Letter ##{n} (from your own conversation “Work · #27”) came from a work run that has ended"

    assert note.content =~ "your answer stays in this chat"
    refute note.content =~ "Your answer here is your reply"
    refute note.content =~ "letter_rest with in_reply_to"

    # Her closing message is kept in the chat; no letter is written and
    # nothing is refused.
    assert List.last(transcript(ctx)).content == @answer
    assert length(letters(ctx)) == before
    assert returned(ctx) == []

    tick_at(ctx, 60)
    assert [_] = chat_wakes(ctx)
  end

  test "example 5: a run still live mid-turn at the evaluation keeps its letter the reply target",
       ctx do
    a = run!(ctx, 27, "27.1")
    :ok = turning(ctx, a, true)
    n = work_letter(ctx, a, "a question from #27")

    # Held while its turns run, until the batch's bound.
    for _ <- 1..10 do
      :ok = turning(ctx, a, true)
      tick_at(ctx, 60)
    end

    assert [note] = chat_wakes(ctx)
    assert note.content =~ "Your answer here is your reply to letter ##{n}"
    refute note.content =~ "has ended"

    assert %{to_session: ^a, from_name: "Oneiroi chat", text: @answer} =
             Enum.find(letters(ctx), &(&1.in_reply_to == n))

    assert returned(ctx) == []
  end

  test "example 5: a paused run is live, and its letter is the reply target", ctx do
    parallel!(ctx, 2)
    a = run!(ctx, 27, "27.1")
    c = run!(ctx, 24, "24.1")
    # A stop on c pauses A (sunna#165).
    :ok = end!(ctx, c, stopped: true, stopped_by: :witness)
    assert [%{key: ^a, state: :paused}] = Sunna.work_runs(ctx.id)

    n = work_letter(ctx, a, "a question from #27")
    tick_at(ctx, 60)

    assert [note] = chat_wakes(ctx)
    assert note.content =~ "Your answer here is your reply to letter ##{n}"
    refute note.content =~ "has ended"

    assert %{to_session: ^a, from_name: "Oneiroi chat", text: @answer} =
             Enum.find(letters(ctx), &(&1.in_reply_to == n))
  end

  test "example 6: a run that ends while her wake runs refuses the reply, and her words come back quiet",
       ctx do
    # The run is live at the evaluation and ends while her turn runs.
    n = race!(ctx, @answer)
    assert [note] = chat_wakes(ctx)
    assert note.content =~ "Your answer here is your reply to letter ##{n}"
    assert Sunna.work_runs(ctx.id) == []

    # No reply was written; her words came back to her chat, quiet.
    refute Enum.any?(letters(ctx), &(&1.in_reply_to == n))
    assert [back] = returned(ctx)
    assert back.quiet == true
    assert back.to_session == ctx.chat

    # The head names the refusal, then gives the kind's remedy in place of
    # advice to make the send just refused (sunna#185); her words follow.
    assert back.text =~
             "Your answer to letter ##{n} could not be sent as its reply: the work run it is addressed to has ended"

    assert head(back.text) =~ "no letter was sent (kumbukumbu#145). " <> remedy_sentence()

    assert head(back.text) =~ ~s|queue (action: "task_note")| and
             head(back.text) =~ ~s|queue (action: "question")|

    assert head(back.text) =~ "once a run of the task is live"
    refute head(back.text) =~ "in_reply_to"
    assert back.text =~ "What you said, kept here so it is not lost:\n\n" <> @answer

    # No wake follows it, and her chat's inbox returns it.
    tick_at(ctx, 60)
    tick_at(ctx, 60)
    assert [_] = chat_wakes(ctx)
    assert back.number in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
  end

  test "example 6, too long: the run ends mid-wake and her words are too long to copy; the same reworded head, quiet",
       ctx do
    # The ended-run check runs before the letter's length is checked, so
    # the reply is refused as ended; her words then sink the copy too.
    n = race!(ctx, String.duplicate("a", 20_001))
    assert [_note] = chat_wakes(ctx)
    refute Enum.any?(letters(ctx), &(&1.in_reply_to == n))

    assert [back] = returned(ctx)
    assert back.quiet == true
    assert back.to_session == ctx.chat
    assert back.text =~ "it is your last message in this chat"
    assert head(back.text) =~ "the work run it is addressed to has ended"
    assert head(back.text) =~ remedy_sentence()
    refute back.text =~ "in_reply_to"

    tick_at(ctx, 60)
    assert [_] = chat_wakes(ctx)
    assert back.number in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
  end

  test "the refusal at send and the returned letter give the same advice, from the one registry entry",
       ctx do
    n = race!(ctx, @answer)
    assert [back] = returned(ctx)
    assert back.text =~ "letter ##{n}"

    # Her chat's own letter to the run, now ended, is refused at send.
    said = letter_send(ctx, ctx.chat, %{to: "Work · #27", text: "one more thing"})
    assert said =~ "Not done"

    # Both carry the registered remedy, and so name the same tools.
    {_first, rest} = String.split_at(remedy(), 1)
    assert said =~ rest
    assert head(back.text) =~ rest

    for tool <- [~s|queue (action: "task_note")|, ~s|queue (action: "question")|] do
      assert remedy() =~ tool
      assert said =~ tool and head(back.text) =~ tool
    end
  end

  # Scarlett's bound: only the ended-run refusal comes back quiet.
  test "control: a reply refused for another reason comes back not quiet, and wakes her chat as before",
       ctx do
    a = run!(ctx, 27, "27.1")
    n = work_letter(ctx, a, "a question from #27")
    long = String.duplicate("a", 20_001)
    Fake.clear(for: ctx.id)
    Fake.reply(long, for: ctx.id)

    tick_at(ctx, 60)
    assert [_note] = chat_wakes(ctx)
    refute Enum.any?(letters(ctx), &(&1.in_reply_to == n))

    assert [back] = returned(ctx)
    assert back.quiet == false
    assert back.text =~ "it is your last message in this chat"

    # Its head is the one every other kind keeps, word for word (sunna#185).
    assert head(back.text) =~ "letter (action: send) with in_reply_to: #{n} sends it yourself."
    refute back.text =~ ~s|queue (action: "task_note")|

    # It wakes her chat, as a refused reply always has.
    Fake.clear(for: ctx.id)
    Fake.reply(@answer, for: ctx.id)
    tick_at(ctx, 60)
    assert [_, again] = chat_wakes(ctx)
    assert again.content =~ "##{back.number} from"
  end

  # ---- kumbukumbu#164: the receipt names where the letter went ----

  defp free!(ctx) do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], Actor.platform())

    free
  end

  defp code!(ctx) do
    {:ok, code} =
      Kumbukumbu.open_adapter(ctx.id, "laptop", [ctx.witness.id], ctx.her,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    code
  end

  defp sent_number(said) do
    assert [_, n] = Regex.run(~r/Sent letter #(\d+)/, said)
    String.to_integer(n)
  end

  # The receipt's words for a letter #138 redirected, run A's.
  defp assert_redirect_receipt(said, from, n) do
    assert said =~ ~r/^Sent letter ##{n} from #{Regex.escape(from)} to Oneiroi chat/

    assert said ==
             "Sent letter ##{n} from #{from} to Oneiroi chat, not to Work · #27: " <>
               "“Work · #27” (task #27, activity 27.1) had ended, so the letter went to your Oneiroi chat instead."

    assert said =~ "“Work · #27” (task #27, activity 27.1) had ended"
    assert said =~ "went to your Oneiroi chat"
    refute said =~ "to Work · #27."
  end

  test "receipt 1: free time's letter to an ended run says it went to her chat, and why", ctx do
    a = run!(ctx, 27, "27.1")
    :ok = end!(ctx, a)
    free = free!(ctx)

    said = letter_send(ctx, free, %{to: "Work · #27", text: "an idea for the task"})
    n = sent_number(said)
    assert_redirect_receipt(said, "Free time", n)

    # The record, the wake and the hold are as they were.
    assert %{to_name: "Oneiroi chat", to_session: nil, meant_for: %{"title" => "Work · #27"}} =
             l = letter(ctx, n)

    refute WorkLetters.held?(l)
    tick_at(ctx, 60)
    assert [note] = chat_wakes(ctx)
    assert note.content =~ "##{n} from"
  end

  for sender <- [:code, :run] do
    test "receipt 2/3: #{sender}'s letter to an ended run gets the same receipt", ctx do
      parallel!(ctx, 2)
      a = run!(ctx, 27, "27.1")

      {key, from} =
        case unquote(sender) do
          :code -> {code!(ctx), "Claude Code · Oneiroi"}
          :run -> {run!(ctx, 24, "24.1"), "Work · #24"}
        end

      :ok = end!(ctx, a)

      said = letter_send(ctx, key, %{to: "Work · #27", text: "a word for #27"})
      n = sent_number(said)
      assert_redirect_receipt(said, from, n)

      l = letter(ctx, n)
      assert %{from_name: ^from, to_name: "Oneiroi chat"} = l
      # A work run's letter to her chat is held as sunna#168 says, unchanged.
      assert WorkLetters.held?(l) == (unquote(sender) == :run)
    end
  end

  test "receipt 4: free time's letter to a live run is today's receipt, by title, spaces and all",
       ctx do
    a = run!(ctx, 27, "27.1")
    free = free!(ctx)

    said = letter_send(ctx, free, %{to: "Work · #27", text: "how is it going?"})
    n = sent_number(said)
    assert said == "Sent letter ##{n} from Free time to Work · #27."
    assert %{to_name: "Work · #27", to_session: ^a, meant_for: nil} = letter(ctx, n)

    spaced = letter_send(ctx, free, %{to: " Work · #27 ", text: "and another"})
    m = sent_number(spaced)
    assert spaced == "Sent letter ##{m} from Free time to  Work · #27 ."
    assert %{to_name: "Work · #27", to_session: ^a} = letter(ctx, m)
  end

  test "receipt 5: letters to her chat, the house and Free time get today's receipts", ctx do
    free = free!(ctx)

    to_chat = letter_send(ctx, free, %{to: "Oneiroi chat", text: "one"})
    assert to_chat == "Sent letter ##{sent_number(to_chat)} from Free time to Oneiroi chat."

    to_house = letter_send(ctx, free, %{to: "house", text: "two"})
    assert to_house == "Sent letter ##{sent_number(to_house)} from Free time to house."

    to_free = letter_send(ctx, ctx.chat, %{to: "Free time", text: "three"})
    assert to_free == "Sent letter ##{sent_number(to_free)} from Oneiroi chat to Free time."
  end

  test "receipt 6: her chat's letter to an ended run is still #145's refusal", ctx do
    a = run!(ctx, 27, "27.1")
    :ok = end!(ctx, a)
    before = length(letters(ctx))

    said = letter_send(ctx, ctx.chat, %{to: "Work · #27", text: "one more thing"})
    assert said =~ "Not done"
    assert said =~ "“Work · #27” (task #27, activity 27.1) has ended"
    refute said =~ "Sent letter"
    assert length(letters(ctx)) == before
  end

  test "the send's success carries what was recorded: the address and the run it was meant for",
       ctx do
    a = run!(ctx, 27, "27.1")
    free = free!(ctx)

    assert {:ok, %{to: "Work · #27", meant_for: nil}} =
             Kumbukumbu.send_letter(ctx.id, free, %{to: "Work · #27", text: "live"}, ctx.her)

    :ok = end!(ctx, a)

    assert {:ok, %{number: n, to: "Oneiroi chat", meant_for: meant_for}} =
             Kumbukumbu.send_letter(ctx.id, free, %{to: "Work · #27", text: "ended"}, ctx.her)

    assert meant_for == %{"title" => "Work · #27", "key" => a, "task" => 27, "act" => "27.1"}
    assert letter(ctx, n).meant_for == meant_for
  end

  test "U4: a run the record names without its task or activity keeps its title and leaves the rest out" do
    assert Kumbukumbu.letter_run_named(%{"title" => "Work · #27", "task" => 27, "act" => "27.1"}) ==
             "“Work · #27” (task #27, activity 27.1)"

    assert Kumbukumbu.letter_run_named(%{"title" => "Work · #27", "task" => 27, "act" => nil}) ==
             "“Work · #27” (task #27)"

    assert Kumbukumbu.letter_run_named(%{"title" => "Work", "task" => nil, "act" => nil}) ==
             "“Work”"

    assert Kumbukumbu.letter_meant_for(%{meant_for: %{"title" => "Work", "task" => nil}}) ==
             "meant for “Work”, which had ended"
  end
end
