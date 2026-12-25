defmodule Oneiroi.Kumbukumbu.WaitingAnswersTest do
  @moduledoc """
  The answers waiting at a live work run's key (kumbukumbu#143): the four
  kinds as recorded at write, to exactly that key, from no conversation,
  unread for it; read by the key alone, and a read that writes nothing.
  The paragraph that names them is `Oneiroi.Sunna.WaitingAnswersTest`'s.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Work.Title
  alias Oneiroi.Sunna.Commands.WorkRouter

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, actor)
    {:ok, theirs} = Kumbukumbu.main_session(scarlett.id, witness.id, actor)

    {:ok,
     id: lily.id,
     h: witness.id,
     witness: witness,
     her: Actor.new(:resident, lily.id),
     chat: chat,
     lily: %{id: lily.id, name: "Lily"},
     scarlett: %{id: scarlett.id, name: "Scarlett"},
     scarlett_chat: theirs}
  end

  # A run's conversation, opened for it alone, and its run claimed on her
  # work stream with that conversation's key as its run id. This is the
  # per-run-key world: since sunna#188 a house task's runs share her one
  # task session's key, and only a succession workspace's queue keeps one
  # conversation a run, its key its run id. The "later run" cases below
  # (a second run of the same task, one title, at a second key) test that
  # world; the read itself is by key alone either way. A later run in a
  # house task session, at the same key, is
  # `Oneiroi.Sunna.WaitingAnswersTest`'s.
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

  # The run's end, by its run id: a task has one live run at a time
  # (sunna#163), so a second run of it, one title, follows an end.
  defp end!(ctx, key) do
    {:ok, _} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key
      })

    :ok
  end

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

  defp waiting(ctx, key), do: Enum.map(Kumbukumbu.waiting_answers(ctx.id, key), & &1.number)

  defp tool(ctx, key, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: "t-#{System.unique_integer([:positive])}",
        resident: ctx.her
      })

  # Every event on her own streams, counted.
  defp events(ctx) do
    for stream <- ["memory-", "work-", "resident-"], into: %{} do
      count =
        case Oneiroi.EventStore.read_stream_forward(stream <> ctx.id, 0, 10_000) do
          {:ok, events} -> length(events)
          {:error, :stream_not_found} -> 0
        end

      {stream, count}
    end
  end

  test "each of the four kinds at a live run's key, unread there, is waiting, with what the run is told",
       ctx do
    a = run!(ctx, 38, "38.1")

    numbers =
      for kind <- ~w(research oracle external digest) do
        answer!(ctx, a, kind, 7, if(kind == "research", do: "research/7-a.md"))
      end

    letters = Kumbukumbu.waiting_answers(ctx.id, a)
    assert Enum.map(letters, & &1.number) == numbers

    assert [
             %{answer: %{"kind" => "research", "number" => 7, "path" => "research/7-a.md"}},
             %{answer: %{"kind" => "oracle", "number" => 7, "path" => nil}},
             %{answer: %{"kind" => "external"}},
             %{answer: %{"kind" => "digest"}}
           ] = letters

    for letter <- letters, do: assert(%DateTime{} = letter.sent_at)
  end

  test "example 2's reads: letter_inbox, or letter_list by number, in the run's conversation end the waiting",
       ctx do
    a = run!(ctx, 38, "38.1")
    one = answer!(ctx, a, "oracle", 40)
    _ = tool(ctx, a, "letter_inbox", %{})
    assert waiting(ctx, a) == []

    two = answer!(ctx, a, "research", 41)
    three = answer!(ctx, a, "digest", 42)
    _ = tool(ctx, a, "letter_list", %{number: two})
    assert waiting(ctx, a) == [three]
    assert a in Kumbukumbu.letter(ctx.id, one).read_sessions
  end

  test "a read by number from another conversation leaves the answer waiting at the run's key",
       ctx do
    a = run!(ctx, 38, "38.1")
    n = answer!(ctx, a, "oracle", 40)
    assert tool(ctx, ctx.chat, "letter_list", %{number: n}) =~ "secret words"
    assert waiting(ctx, a) == [n]

    # A later run of the same task, one title, reads it by number: no
    # mark for the first key, and never waiting at the second.
    end!(ctx, a)
    b = run!(ctx, 38, "38.1")
    _ = tool(ctx, b, "letter_list", %{number: n})
    assert waiting(ctx, a) == [n]
    assert waiting(ctx, b) == []
  end

  test "an answer to another run's key with the same title is never waiting at this one", ctx do
    a = run!(ctx, 38, "38.1")
    n = answer!(ctx, a, "research", 60)
    end!(ctx, a)
    b = run!(ctx, 38, "38.1")
    assert Kumbukumbu.conversation_name(ctx.id, a) == Kumbukumbu.conversation_name(ctx.id, b)
    m = answer!(ctx, b, "research", 61)

    assert waiting(ctx, b) == [m]
    assert waiting(ctx, a) == [n]
  end

  test "a housemate's, another conversation's, the house queue's and an unrecorded kind's letters are never waiting",
       ctx do
    a = run!(ctx, 38, "38.1")
    title = Kumbukumbu.conversation_name(ctx.id, a)

    # A housemate's reply, which comes to the run's key.
    {:ok, %{number: asked}} =
      Kumbukumbu.send_sibling_letter(
        ctx.lily,
        a,
        ctx.scarlett,
        %{text: "Can you check?"},
        ctx.her
      )

    {:ok, %{number: hers}} =
      Kumbukumbu.send_sibling_letter(
        ctx.scarlett,
        ctx.scarlett_chat,
        ctx.lily,
        %{text: "Checked.", in_reply_to: asked, open: true},
        Actor.new(:resident, ctx.scarlett.id)
      )

    # Her chat writing to the run.
    {:ok, %{number: chat}} =
      Kumbukumbu.send_letter(
        ctx.id,
        ctx.chat,
        %{to: title, to_session: a, text: "From chat."},
        ctx.her
      )

    # The house queue's answer to a question (sunna#157).
    {:ok, %{number: queue}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: title, to_session: a, text: "The answer to your question."},
        Actor.new(:job, "house_queue")
      )

    # A platform letter with no kind recorded, as every letter before
    # kumbukumbu#140, and a kind not of the four.
    {:ok, %{number: plain}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        a,
        "Your witness proposed version 2.",
        Actor.platform()
      )

    custody = answer!(ctx, a, "custody", 1)

    all = [hers, chat, queue, plain, custody]
    inbox = Enum.map(Kumbukumbu.inbox(ctx.id, a), & &1.number)
    for n <- [hers, chat, queue, plain, custody], do: assert(n in inbox, "#{n} at the key")
    assert waiting(ctx, a) == []

    # One of the four beside them is the only one waiting.
    n = answer!(ctx, a, "oracle", 2)
    assert waiting(ctx, a) == [n]
    refute Enum.any?(all, &(&1 in waiting(ctx, a)))
  end

  test "the read writes nothing: no event, no read mark, the answer as it was", ctx do
    a = run!(ctx, 38, "38.1")
    n = answer!(ctx, a, "external", 4)
    before = events(ctx)
    letter = Kumbukumbu.letter(ctx.id, n)

    assert [_] = Kumbukumbu.waiting_answers(ctx.id, a)
    assert [_] = Kumbukumbu.waiting_answers(ctx.id, a)

    assert events(ctx) == before
    assert Kumbukumbu.letter(ctx.id, n) == letter
    assert %{read_by: [], read_sessions: [], read_at: nil} = letter
  end
end
