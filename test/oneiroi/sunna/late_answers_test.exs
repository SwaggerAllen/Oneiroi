defmodule Oneiroi.Sunna.LateAnswersTest do
  @moduledoc """
  Platform answers that land after their work run has ended (sunna#183,
  kumbukumbu#140 to #142): the kind recorded at write, the two triggers
  and their one notice to her chat, the answer untouched and unread for
  the ended key, and the letter list's "noticed as" line. The wake is
  `Oneiroi.Sunna.SchedulesTest`'s.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Questions.LateAnswerWorker
  alias Oneiroi.Sunna.Questions.LateAnswers
  alias Oneiroi.Sunna.Work.Title
  alias Oneiroi.Sunna.Commands.WorkRouter

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    iris = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, actor)
    {:ok, iris_chat} = Kumbukumbu.main_session(iris.id, witness.id, actor)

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
        work: Title.session_work(%{task: task, act: act, household: ctx.h})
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

  # A run's end as the work line records it, by run id or (as a review's
  # decision does, sunna#170) by its activity; its trigger's job run.
  defp end!(ctx, key_or_act, how \\ []) do
    by = if String.contains?(key_or_act, "."), do: [act: key_or_act], else: [run_id: key_or_act]

    command =
      struct!(
        Commands.EndActivityRun,
        [actor: Actor.platform(), at: Clock.now(), id: ctx.id] ++ by ++ how
      )

    {:ok, events} = WorkRouter.dispatch(command)
    ended = Enum.find(events, &match?(%Events.ActivityRunEnded{}, &1))
    ended
  end

  defp ended_job(%Events.ActivityRunEnded{} = e),
    do: :ok = perform_job(LateAnswerWorker, LateAnswerWorker.ended_args(e))

  # An answer of one of the four kinds, written as its sender writes it.
  defp answer!(ctx, key, kind, number, path \\ nil) do
    {:ok, %{number: n}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        key,
        "The reader, on #{kind} ##{number}: the secret words.",
        Actor.platform(),
        %{answer: %{kind: kind, number: number, path: path}}
      )

    n
  end

  defp landed_job(ctx, n),
    do:
      :ok =
        perform_job(LateAnswerWorker, %{
          "trigger" => "landed",
          "resident_id" => ctx.id,
          "number" => n
        })

  defp letter(ctx, n), do: Kumbukumbu.letter(ctx.id, n)
  defp numbers(letters), do: Enum.map(letters, & &1.number)

  defp notices(ctx, n),
    do: Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.notice_of == n))

  defp letter_list(ctx, key, args \\ %{}),
    do:
      Tools.run("letter_list", Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: "t-#{key}",
        resident: ctx.her
      })

  test "the four senders' kind is recorded at write; any other kind, and a letter with none, records nothing",
       ctx do
    a = run!(ctx, 28, "28.1")

    for kind <- ~w(research oracle external digest) do
      n = answer!(ctx, a, kind, 7, "notes/#{kind}.md")
      assert %{"kind" => ^kind, "number" => 7, "path" => "notes/" <> _} = letter(ctx, n).answer
    end

    custody = answer!(ctx, a, "custody", 1)
    assert letter(ctx, custody).answer == nil

    {:ok, %{number: plain}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        a,
        "Your witness proposed version 2.",
        Actor.platform()
      )

    assert letter(ctx, plain).answer == nil

    # A resident's own letter cannot claim to be one.
    {:ok, %{number: hers}} =
      Kumbukumbu.send_letter(
        ctx.id,
        ctx.chat,
        %{to: "house", text: "x", answer: %{"kind" => "research", "number" => 1}, notice_of: 3},
        ctx.her
      )

    assert %{answer: nil, notice_of: nil} = letter(ctx, hers)
  end

  test "example 1: an answer landing after its run ended is noticed once in her chat, the answer untouched",
       ctx do
    a = run!(ctx, 28, "28.1")
    end!(ctx, a)

    n = answer!(ctx, a, "research", 60, "research/60/task.md")
    landed_job(ctx, n)

    assert [notice] = notices(ctx, n)
    assert notice.to_session == ctx.chat
    assert notice.to_name == "Oneiroi chat"
    assert notice.in_reply_to == nil
    assert notice.from_session == nil
    assert notice.answer == nil
    assert notice.text =~ "research ##{60} (letter ##{n})"
    assert notice.text =~ "“Work · #28” (task #28, activity 28.1, run #{a})"
    assert notice.text =~ "which ended"
    assert notice.text =~ "the answer landed"
    assert notice.text =~ ~s|letter (action: "list", number: #{n})|
    assert notice.text =~ "research/60/task.md"
    refute notice.text =~ "secret words"
    assert notice.number in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))

    # The answer as it was written: its address, its name, its words, and
    # unread for the ended key.
    answer = letter(ctx, n)
    assert %{to_session: ^a, to_name: "Work · #28", read_by: [], read_sessions: []} = answer
    assert answer.text =~ "secret words"
    assert answer.noticed_as == notice.number
    assert n in numbers(Kumbukumbu.inbox(ctx.id, a))
  end

  test "example 2: a retry, a replayed trigger and the other trigger write no second notice",
       ctx do
    a = run!(ctx, 28, "28.1")
    ended = end!(ctx, a)
    n = answer!(ctx, a, "external", 4)
    landed_job(ctx, n)
    landed_job(ctx, n)
    ended_job(ended)
    assert [_] = notices(ctx, n)

    # Even past the read side's check, the memory stream writes one.
    {:ok, []} =
      Kumbukumbu.letter_to_session(ctx.id, ctx.chat, "again", Actor.platform(), %{notice_of: n})

    assert [_] = notices(ctx, n)
  end

  test "example 3: an answer to a paused run is in its key's inbox alone, noticed by nobody, read by nothing else",
       ctx do
    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.SetWorkParallel{
        actor: ctx.actor,
        at: Clock.now(),
        id: ctx.id,
        runs: 2,
        ceiling: 4,
        ceiling_of: :platform,
        note: "two at once"
      })

    b = run!(ctx, 23, "23.1")
    c = run!(ctx, 24, "24.1")
    # A stop on c pauses b (sunna#165).
    end!(ctx, c, stopped: true, stopped_by: :witness)
    assert [%{state: "paused", key: ^b}] = Oneiroi.Sunna.work_runs(ctx.id) |> paused()

    n = answer!(ctx, b, "oracle", 910)
    landed_job(ctx, n)
    assert notices(ctx, n) == []
    assert n in numbers(Kumbukumbu.inbox(ctx.id, b))
    refute n in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
    assert letter(ctx, n).read_sessions == []

    # If the run then ends with it still unread, its end is the trigger.
    b
    |> then(&end!(ctx, &1))
    |> ended_job()

    assert [_] = notices(ctx, n)
  end

  defp paused(runs), do: for(%{state: :paused} = r <- runs, do: %{state: "paused", key: r.key})

  test "example 4: an answer the run read before it finished is noticed by nobody", ctx do
    a = run!(ctx, 28, "28.1")
    n = answer!(ctx, a, "oracle", 920)
    :ok = Kumbukumbu.read_letters(ctx.id, a, [n], ctx.her)
    ended = end!(ctx, a)
    ended_job(ended)
    assert notices(ctx, n) == []
  end

  test "example 5: an answer left unread at the run's end is noticed at the end", ctx do
    a = run!(ctx, 28, "28.1")
    n = answer!(ctx, a, "external", 930)
    # Landing while the run is live, it is the run's: nothing yet.
    landed_job(ctx, n)
    assert notices(ctx, n) == []

    ended = end!(ctx, a)
    ended_job(ended)
    assert [notice] = notices(ctx, n)
    assert notice.text =~ "external source #930"
  end

  test "example 6: an end and a landing in the same second write one notice", ctx do
    a = run!(ctx, 28, "28.1")
    n = answer!(ctx, a, "external", 931)
    ended = end!(ctx, a)
    landed_job(ctx, n)
    ended_job(ended)
    landed_job(ctx, n)
    assert [_] = notices(ctx, n)
  end

  test "28.6: a run ended as moved by a review's decision, and one that never reached her, each give one notice",
       ctx do
    a = run!(ctx, 28, "28.2")
    n = answer!(ctx, a, "research", 61)
    # By its activity, as a review's decision ends its run (sunna#170).
    moved = end!(ctx, "28.2", moved: true)
    assert %{moved: true, session_key: ^a} = moved
    ended_job(moved)
    ended_job(moved)
    assert [_] = notices(ctx, n)

    b = run!(ctx, 29, "29.1")
    m = answer!(ctx, b, "digest", 62)
    untouched = end!(ctx, b, touched: false)
    assert %{touched: false} = untouched
    ended_job(untouched)
    assert [_] = notices(ctx, m)
  end

  test "the run's end carries its key, task and queue from its claim, and each trigger is enqueued",
       ctx do
    a = run!(ctx, 28, "28.1")
    ended = end!(ctx, a)
    assert %{session_key: ^a, task: 28, act: "28.1", run_id: ^a} = ended
    assert ended.household == ctx.h
    assert LateAnswers.ended_run(ctx.id, a).ended_at == ended.at
    assert LateAnswers.ended_run(ctx.id, ctx.chat) == nil

    # Each trigger is asked of the worker by the handler, a few seconds on.
    assert_enqueued(
      [worker: LateAnswerWorker, args: %{"trigger" => "ended", "key" => a, "run_id" => a}],
      5_000
    )

    n = answer!(ctx, a, "oracle", 2)

    assert_enqueued(
      [worker: LateAnswerWorker, args: %{"trigger" => "landed", "number" => n}],
      5_000
    )

    # A letter with no kind of the four asks nothing.
    {:ok, %{number: plain}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        a,
        "Your witness proposed version 2.",
        Actor.platform()
      )

    refute_enqueued([worker: LateAnswerWorker, args: %{"number" => plain}], 500)
  end

  test "examples 10 and 11: read from her chat or a later run, the answer stays unread for the ended key, and the list says it was noticed",
       ctx do
    a = run!(ctx, 28, "28.1")
    end!(ctx, a)
    n = answer!(ctx, a, "research", 60)
    landed_job(ctx, n)
    [notice] = notices(ctx, n)

    # Example 10: read from her chat by number. As built, a letter read
    # where it was not addressed records no mark at all (kumbukumbu#44),
    # so nothing marks the ended key either.
    read = letter_list(ctx, ctx.chat, %{number: n})
    assert read =~ "to an ended run, noticed as ##{notice.number}"
    assert %{read_by: [], read_sessions: []} = letter(ctx, n)
    assert n in numbers(Kumbukumbu.inbox(ctx.id, a))

    listed = letter_list(ctx, ctx.chat)

    assert listed =~
             ~r/##{n} from .*to an ended run, noticed as ##{notice.number}.*; unread for its run: /

    # Example 11: 28.1 reopened, a later run of the task.
    again = run!(ctx, 28, "28.1")
    inbox = numbers(Kumbukumbu.inbox(ctx.id, again))
    refute n in inbox
    refute notice.number in inbox

    _ = letter_list(ctx, again, %{number: n})
    refute a in letter(ctx, n).read_sessions
    assert n in numbers(Kumbukumbu.inbox(ctx.id, a))
  end

  test "example 12: a housemate's letter to an ended run, and an answer to free time, are not this rule's",
       ctx do
    a = run!(ctx, 28, "28.1")

    {:ok, %{number: theirs}} =
      Kumbukumbu.send_sibling_letter(ctx.lily, a, ctx.iris, %{text: "Can you check?"}, ctx.her)

    end!(ctx, a)

    {:ok, %{number: arrived}} =
      Kumbukumbu.send_sibling_letter(
        ctx.iris,
        ctx.iris_chat,
        ctx.lily,
        %{text: "Checked.", in_reply_to: theirs, open: true},
        Actor.new(:resident, ctx.iris.id)
      )

    assert %{meant_for: %{"key" => ^a}, answer: nil} = letter(ctx, arrived)
    landed_job(ctx, arrived)
    assert notices(ctx, arrived) == []

    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], Actor.platform())

    n = answer!(ctx, free, "research", 3)
    landed_job(ctx, n)
    assert notices(ctx, n) == []
  end

  test "examples 13 and 14: excluded kinds, a later sender's kind and a notice itself earn no notice",
       ctx do
    a = run!(ctx, 28, "28.1")
    ended = end!(ctx, a)

    excluded =
      for text <- [
            "A custody ask.",
            "Your witness proposed version 3.",
            "Your answer could not be sent."
          ] do
        {:ok, %{number: n}} = Kumbukumbu.letter_to_session(ctx.id, a, text, Actor.platform())
        n
      end

    later = answer!(ctx, a, "transcript", 5)
    research = answer!(ctx, a, "research", 60)

    ended_job(ended)
    for n <- [later | excluded], do: landed_job(ctx, n)

    for n <- [later | excluded], do: assert(notices(ctx, n) == [])
    assert [notice] = notices(ctx, research)

    landed_job(ctx, notice.number)
    assert notices(ctx, notice.number) == []
  end

  test "with a run of the same task live, the notice goes to her chat alone", ctx do
    a = run!(ctx, 28, "28.1")
    end!(ctx, a)
    live = run!(ctx, 28, "28.2")
    n = answer!(ctx, a, "digest", 9)
    landed_job(ctx, n)

    assert [notice] = notices(ctx, n)
    assert notice.to_session == ctx.chat
    refute notice.number in numbers(Kumbukumbu.inbox(ctx.id, live))
  end
end
