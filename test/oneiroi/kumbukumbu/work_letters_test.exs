defmodule Oneiroi.Kumbukumbu.WorkLettersTest do
  @moduledoc """
  A work run's conversation and its letters (kumbukumbu#136–#138): titled
  for its task and never addressed by the title, its letters by its key,
  the house's read under `Work`, and a letter to a run that has ended
  delivered to her chat, citing what it was meant for.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.WorkLetters
  alias Oneiroi.Sunna.WorkRouter
  alias Oneiroi.Sunna.WorkTitle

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
  # started on her work stream.
  defp run!(ctx, task, act, space \\ nil) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], Actor.platform(),
        label: "##{task} a task · #{act}",
        work: WorkTitle.session_work(%{task: task, act: act, household: space || ctx.h})
      )

    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        household: ctx.h,
        task: task,
        act: act,
        session_key: key,
        day: "2026-10-26"
      })

    key
  end

  defp end!(ctx, act) do
    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        act: act
      })
  end

  defp letter(ctx, n), do: Enum.find(Kumbukumbu.letters(ctx.id), &(&1.number == n))
  defp numbers(letters), do: Enum.map(letters, & &1.number)

  defp send(ctx, from, to, text, actor \\ nil) do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.id, from, %{to: to, text: text}, actor || ctx.her)

    n
  end

  test "a house task, a succession workspace's and another workspace's of one number: three titles",
       ctx do
    workspace = fn episode ->
      {:ok, id} =
        Gaia.open_workspace(
          %{kind: "succession", household_id: ctx.h, resident_id: ctx.id, episode: episode},
          "a succession's workspace",
          Actor.platform()
        )

      id
    end

    house = run!(ctx, 12, "12.1")
    end!(ctx, "12.1")
    one = run!(ctx, 12, "12.1", workspace.(1))
    end!(ctx, "12.1")
    two = run!(ctx, 12, "12.1", workspace.(2))

    titles = Enum.map([house, one, two], &Kumbukumbu.conversation_name(ctx.id, &1))
    assert length(Enum.uniq(titles)) == 3
    assert "Work · #12" = Kumbukumbu.conversation_name(ctx.id, house)

    # A run's letter is signed with its title and carries its key, task,
    # activity and run id.
    n = send(ctx, two, "Oneiroi chat", "a question")
    title = Kumbukumbu.conversation_name(ctx.id, two)

    assert %{from_name: ^title, from_session: ^two, run: run} = letter(ctx, n)
    assert %{"key" => ^two, "run_id" => ^two, "task" => 12, "act" => "12.1"} = run
  end

  # Her chat's letter wakes, as the minute tick makes them: the notes.
  defp chat_wakes(ctx) do
    :ok = Oneiroi.Sunna.tick(ctx.id)
    {:ok, _session, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.chat)
    Enum.filter(messages, &(&1.role == "system" and &1.content =~ "letters came for you here"))
  end

  test "after a run ends its platform answer stays its own, and a new letter to it goes to her chat",
       ctx do
    :ok = Gaia.store_key(ctx.witness.id, "sk-or-test", ctx.actor)
    Oneiroi.Nisaba.Provider.Fake.reply("Noted.", for: ctx.id)
    on_exit(fn -> Oneiroi.Nisaba.Provider.Fake.clear(for: ctx.id) end)
    a = run!(ctx, 27, "27.1")
    assert Kumbukumbu.conversation_name(ctx.id, a) == "Work · #27"

    # Her chat writes to the run by its title: the live run's key.
    to_a = send(ctx, ctx.chat, "Work · #27", "how is it going?")
    assert %{to_name: "Work · #27", to_session: ^a} = letter(ctx, to_a)
    assert to_a in numbers(Kumbukumbu.inbox(ctx.id, a))

    # A writes to a housemate, and then finishes.
    {:ok, %{number: theirs}} =
      Kumbukumbu.send_sibling_letter(ctx.lily, a, ctx.iris, %{text: "Can you check?"}, ctx.her)

    end!(ctx, "27.1")

    # The research A commissioned answers afterwards: A's, by its key.
    {:ok, %{number: answer}} =
      Kumbukumbu.letter_to_session(ctx.id, a, "The reader, on research #4.", Actor.platform())

    assert %{to_session: ^a, to_name: "Work · #27", meant_for: nil} = letter(ctx, answer)
    assert answer in numbers(Kumbukumbu.inbox(ctx.id, a))
    refute answer in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
    refute WorkLetters.held?(letter(ctx, answer))
    # It wakes no chat.
    assert chat_wakes(ctx) == []

    # Her housemate's answer to A's letter reaches her chat as the
    # housemate's, citing the task and activity it was meant for.
    {:ok, %{number: arrived}} =
      Kumbukumbu.send_sibling_letter(
        ctx.iris,
        ctx.iris_chat,
        ctx.lily,
        # Open, so the witness reads the wake's note.
        %{text: "Checked.", in_reply_to: theirs, open: true},
        Actor.new(:resident, ctx.iris.id)
      )

    assert %{to_name: "Oneiroi chat", to_session: nil, from_name: iris} =
             mine = letter(ctx, arrived)

    assert iris == ctx.iris.name
    assert mine.meant_for["key"] == a
    assert Kumbukumbu.letter_meant_for(mine) =~ "task #27, activity 27.1"
    assert arrived in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
    refute WorkLetters.held?(mine)

    # It wakes her chat as a housemate's letter does (no letter wake in
    # the last minute, so spacing lets it go), and the wake's note cites
    # what it was meant for.
    Clock.Fake.advance(60)
    assert [note] = chat_wakes(ctx)
    assert note.content =~ "##{arrived} from your housemate"
    assert note.content =~ "task #27, activity 27.1"

    # A letter from her chat to the title while no run of it is live would
    # come back to the chat itself: refused at send (kumbukumbu#145).
    before = length(Kumbukumbu.letters(ctx.id))

    assert {:error, %{kind: :kumbukumbu_letter_run_ended}} =
             Kumbukumbu.send_letter(
               ctx.id,
               ctx.chat,
               %{to: "Work · #27", text: "one more thing"},
               ctx.her
             )

    assert length(Kumbukumbu.letters(ctx.id)) == before

    # 27.1 reopened: a new run of it, titled the same, is a new key.
    again = run!(ctx, 27, "27.1")
    assert Kumbukumbu.conversation_name(ctx.id, again) == "Work · #27"
    inbox = numbers(Kumbukumbu.inbox(ctx.id, again))
    refute answer in inbox
    refute arrived in inbox
    refute to_a in inbox

    # Read from the new run by number, the answer is not read for A's key.
    :ok = Kumbukumbu.read_letters(ctx.id, again, [answer], ctx.her)
    assert answer in numbers(Kumbukumbu.inbox(ctx.id, a))

    # Read in A's own conversation, it is.
    :ok = Kumbukumbu.read_letters(ctx.id, a, [answer], ctx.her)
    refute answer in numbers(Kumbukumbu.inbox(ctx.id, a))

    # The new run is the title's live run now.
    now = send(ctx, ctx.chat, "Work · #27", "for the new run")
    assert %{to_session: ^again} = letter(ctx, now)

    # A work title no run ever had is no address.
    assert {:error, %{kind: :kumbukumbu_letter_unaddressed}} =
             Kumbukumbu.send_letter(ctx.id, ctx.chat, %{to: "Work · #99", text: "x"}, ctx.her)
  end

  test "a house letter is read once under Work by two runs, and neither run is handed one a run sent",
       ctx do
    one = run!(ctx, 23, "23.1")
    end!(ctx, "23.1")
    two = run!(ctx, 27, "27.1")

    house = send(ctx, ctx.chat, "house", "to every conversation")
    assert house in numbers(Kumbukumbu.inbox(ctx.id, one))
    assert house in numbers(Kumbukumbu.inbox(ctx.id, two))

    :ok = Kumbukumbu.read_letters(ctx.id, one, [house], ctx.her)
    refute house in numbers(Kumbukumbu.inbox(ctx.id, one))
    refute house in numbers(Kumbukumbu.inbox(ctx.id, two))
    assert "Work" in letter(ctx, house).read_by

    # Read again by the other run, it records nothing more.
    :ok = Kumbukumbu.read_letters(ctx.id, two, [house], ctx.her)
    assert Enum.count(letter(ctx, house).read_by, &(&1 == "Work")) == 1

    # A run's own letter to the house waits for no run, as a work
    # conversation's never did.
    from_two = send(ctx, two, "house", "a note for the house")
    refute from_two in numbers(Kumbukumbu.inbox(ctx.id, one))
    refute from_two in numbers(Kumbukumbu.inbox(ctx.id, two))
    assert from_two in numbers(Kumbukumbu.inbox(ctx.id, ctx.chat))
  end
end
