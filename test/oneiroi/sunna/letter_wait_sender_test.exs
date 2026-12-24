defmodule Oneiroi.Sunna.LetterWaitSenderTest do
  @moduledoc """
  The letter wake's pre-check agrees with the inbox about a
  conversation's letter to its own name (sunna#211): it counts a letter
  only if the inbox of the conversation the letter names would return
  it, by kumbukumbu#44's sender test, so a self-addressed letter never
  keeps the tick reading. The seven examples of sunna#211, in order.
  """
  # The fake clock and the fake provider's replies are global.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.StatementBudget
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.WakeRoutes

  @zone "America/New_York"
  @code_name "Claude Code · Oneiroi"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    lily = Actor.new(:resident, resident.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    :ok = AgathosDaimon.set_timezone(resident.id, @zone, actor)
    Fake.clear()
    Fake.reply("Good morning.", for: resident.id)
    {:ok, main} = Kumbukumbu.main_session(resident.id, witness.id, actor)

    {:ok, code} =
      Kumbukumbu.open_adapter(resident.id, "laptop", [witness.id], lily,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    {:ok, witness: witness, id: resident.id, actor: actor, lily: lily, main: main, code: code}
  end

  defp send(ctx, from, actor, to, text) do
    {:ok, %{number: n}} = Kumbukumbu.send_letter(ctx.id, from, %{to: to, text: text}, actor)
    n
  end

  # Her chat's letter to its own name.
  defp chat_to_itself(ctx, text \\ "a note to myself"),
    do: send(ctx, ctx.main, ctx.lily, "Oneiroi chat", text)

  defp free_time_to_chat(ctx, text) do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], Actor.platform())

    send(ctx, free, Actor.platform(), "Oneiroi chat", text)
  end

  defp from_housemate(ctx, text) do
    iris = Fixtures.resident!(ctx.witness)
    {:ok, chat} = Kumbukumbu.main_session(iris.id, ctx.witness.id, ctx.actor)

    {:ok, %{number: n}} =
      Kumbukumbu.send_sibling_letter(
        %{id: iris.id, name: "Iris"},
        chat,
        %{id: ctx.id, name: "Lily"},
        %{text: text, open: true},
        Actor.new(:resident, iris.id)
      )

    n
  end

  defp watch_poke(ctx),
    do: send(ctx, nil, Actor.new(:job, "household_watch"), "Oneiroi chat", "a reply in a thread")

  defp platform_answer(ctx) do
    {:ok, %{number: n}} =
      Kumbukumbu.letter_to_session(ctx.id, ctx.main, "research #1: answered.", Actor.platform())

    n
  end

  defp witness_letter(ctx), do: send(ctx, nil, ctx.actor, "Oneiroi chat", "from the witness")

  defp transcript(ctx) do
    {:ok, _session, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.main)
    messages
  end

  defp letter_wakes(ctx),
    do: Enum.filter(transcript(ctx), &(&1.role == "system" and &1.content =~ "letters came"))

  defp tick_at(ctx, seconds) do
    Clock.Fake.advance(seconds)
    assert :ok = Sunna.tick(ctx.id)
  end

  # The wake through its own entry, the statements it ran counted: the
  # pre-check is one read of her letters, so a wake that stops there ran
  # that one statement and nothing that opens or reads her chat.
  defp wake_statements(ctx) do
    local = Schedules.local_now(ctx.id)

    {result, statements} =
      StatementBudget.statements(fn ->
        WakeRoutes.wake_for_letters(ctx.id, local, nil, Actor.platform())
      end)

    assert result == :ok
    statements
  end

  defp stopped_at_pre_check(ctx) do
    assert [only] = wake_statements(ctx)
    assert only =~ "kumbukumbu_house_letter"
  end

  test "example 1: her chat's letter to its own name, alone and unread, opens nothing on this tick or the next two",
       ctx do
    n = chat_to_itself(ctx)

    for _ <- 1..3, do: tick_at(ctx, 60)

    assert transcript(ctx) == []
    assert Kumbukumbu.letter(ctx.id, n).read_by == []
    refute Enum.any?(Sunna.wakes([ctx.id], 50), &(&1.channel == "letter"))

    # Through the wake itself: one read of her letters, and the chat is
    # neither opened nor its inbox read.
    stopped_at_pre_check(ctx)
  end

  test "example 2: beside free time's unread letter, a tick wakes the chat for free time's alone",
       ctx do
    own = chat_to_itself(ctx)
    free = free_time_to_chat(ctx, "an idea")

    tick_at(ctx, 60)
    assert [note] = letter_wakes(ctx)
    assert note.content =~ "##{free} from"
    refute note.content =~ "##{own} from"
  end

  test "example 3: once free time's letter is read, the next tick opens nothing", ctx do
    _own = chat_to_itself(ctx)
    free = free_time_to_chat(ctx, "an idea")
    tick_at(ctx, 60)
    assert [_note] = letter_wakes(ctx)

    :ok = Kumbukumbu.read_letters(ctx.id, ctx.main, [free], ctx.lily)
    before = transcript(ctx)

    tick_at(ctx, 60 * 60)
    assert transcript(ctx) == before
    stopped_at_pre_check(ctx)
  end

  test "example 4: a self-addressed letter written before the build is unchanged after the first tick, unread in letter_list",
       ctx do
    n = chat_to_itself(ctx, "kept for later")
    before = Kumbukumbu.letter(ctx.id, n)

    tick_at(ctx, 60)

    after_tick = Kumbukumbu.letter(ctx.id, n)
    assert after_tick == before
    refute WakeRoutes.letter_waiting?(after_tick)
    stopped_at_pre_check(ctx)

    listed =
      Tools.run("letter_list", "{}", %{
        resident_id: ctx.id,
        session_key: ctx.code,
        turn_ref: "t-list",
        resident: ctx.lily
      })

    assert [line] =
             listed |> String.split("\n") |> Enum.filter(&String.starts_with?(&1, "##{n} "))

    assert line =~ "to Oneiroi chat"
    assert line =~ "; unread: kept for later"
  end

  test "example 5: a Claude Code conversation's letter to its own title opens nothing", ctx do
    n = send(ctx, ctx.code, ctx.lily, @code_name, "a note to this folder")

    for _ <- 1..3, do: tick_at(ctx, 60)

    assert transcript(ctx) == []
    refute WakeRoutes.letter_waiting?(Kumbukumbu.letter(ctx.id, n))
    stopped_at_pre_check(ctx)
  end

  # A letter to coder is held at its step's key and woken by the coder's
  # own watch or the daemon (kumbukumbu#169); by name it never reads as
  # read, so the chat's pre-check leaves it out.
  test "a letter to her coder never keeps the chat's pre-check alive", ctx do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{
          to: "coder",
          to_session: ctx.code,
          step: %{"household" => ctx.witness.id, "task" => 123, "act" => "123.8"},
          text: "pick up 123.8"
        },
        Actor.platform()
      )

    refute WakeRoutes.letter_waiting?(Kumbukumbu.letter(ctx.id, n))
    tick_at(ctx, 60)
    assert transcript(ctx) == []
    stopped_at_pre_check(ctx)
  end

  test "example 6: free time's, a housemate's, a watch's poke and a platform answer each wake the chat as before; the witness's wakes nothing",
       ctx do
    senders = [
      &free_time_to_chat(&1, "an idea"),
      &from_housemate(&1, "hello from next door"),
      &watch_poke/1,
      &platform_answer/1
    ]

    for {sender, i} <- Enum.with_index(senders, 1) do
      n = sender.(ctx)
      assert WakeRoutes.letter_waiting?(Kumbukumbu.letter(ctx.id, n))
      # An hour apart, past the spacing and the hourly bound alike.
      tick_at(ctx, 60 * 60)
      wakes = letter_wakes(ctx)
      assert length(wakes) == i
      assert List.last(wakes).content =~ "##{n} from"
    end

    n = witness_letter(ctx)
    refute WakeRoutes.letter_waiting?(Kumbukumbu.letter(ctx.id, n))
    tick_at(ctx, 60 * 60)
    assert length(letter_wakes(ctx)) == length(senders)
  end

  test "example 7: over every letter of the six, the pre-check counts a letter iff the inbox its `to` names returns it and it wakes",
       ctx do
    own = chat_to_itself(ctx)
    read = free_time_to_chat(ctx, "read already")
    :ok = Kumbukumbu.read_letters(ctx.id, ctx.main, [read], ctx.lily)
    code_own = send(ctx, ctx.code, ctx.lily, @code_name, "a note to this folder")
    free = free_time_to_chat(ctx, "an idea")
    housemate = from_housemate(ctx, "hello from next door")
    poke = watch_poke(ctx)
    answer = platform_answer(ctx)
    witness = witness_letter(ctx)

    # Whether a letter wakes, from the examples rather than the code: the
    # witness's alone does not (sunna#24).
    wakes? = fn l -> l.number != witness end
    reader = %{"Oneiroi chat" => ctx.main, @code_name => ctx.code}

    letters = Kumbukumbu.letters(ctx.id)

    assert Enum.sort(Enum.map(letters, & &1.number)) ==
             Enum.sort([own, read, code_own, free, housemate, poke, answer, witness])

    counted =
      for l <- letters do
        key = Map.fetch!(reader, l.to_name)
        returned? = l.number in Enum.map(Kumbukumbu.inbox(ctx.id, key), & &1.number)

        assert WakeRoutes.letter_waiting?(l) == (returned? and wakes?.(l)),
               "letter ##{l.number} from #{l.from_name} to #{l.to_name}: the pre-check " <>
                 "and the inbox disagree"

        {l.number, WakeRoutes.letter_waiting?(l)}
      end

    # The set holds both answers, the two self-addressed letters among the
    # ones not counted.
    assert Enum.sort(for {n, true} <- counted, do: n) ==
             Enum.sort([free, housemate, poke, answer])

    assert Enum.sort(for {n, false} <- counted, do: n) ==
             Enum.sort([own, read, code_own, witness])
  end

  # kumbukumbu#249: a letter wake's recall reads the letter's own words,
  # never the wake's note.
  test "a letter wake's recall queries the letter's words alone", ctx do
    free_time_to_chat(ctx, "the orchard in winter\n\nplums under snow")

    assert :ok =
             WakeRoutes.wake_for_letters(
               ctx.id,
               Schedules.local_now(ctx.id),
               nil,
               Actor.platform()
             )

    assert [%{turn_ref: ref}] = letter_wakes(ctx)

    assert {:ok, %{retrieval_run: run}} =
             Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, ref)

    assert Enum.map(run["paragraphs"], & &1["text"]) ==
             ["the orchard in winter", "plums under snow"]
  end
end
