defmodule Oneiroi.Sunna.LetterWakeRetryTest do
  @moduledoc """
  A letter wake whose turn crashed or never ran wakes her again for its
  letters (sunna/wakes#4, sunna/wake#3): its letters stop counting woken
  and wait a minute, two and four after each failure; a retry that runs
  reads them as any wake does; after the last retry fails too they stay
  woken and the conversation that sent them is told, naming the letter
  and the failure. A wake that ran, a decline and a wait outlasted
  leave each letter woken once. The gap PR #477 left: its letter wakes
  recorded the failure, but their letters were already counted woken
  (sunna#24), so nothing ever woke her for them again.
  """
  # The fake clock and the fake provider's replies are global.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error, as: BrainError
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna

  @zone "America/New_York"

  # The wake port, scripted: each wake answers the next outcome given,
  # then the brain's own wake; each tells the test it was called.
  defmodule Port do
    @moduledoc false
    def wake(resident_id, key, note, purpose),
      do: wake_for(resident_id, key, note, purpose, [])

    def wake_for(resident_id, key, note, purpose, opts) do
      {test, brain} = :persistent_term.get({__MODULE__, :test})
      send(test, {:woken, resident_id, note})

      case :persistent_term.get({__MODULE__, resident_id}, []) do
        [next | rest] ->
          :persistent_term.put({__MODULE__, resident_id}, rest)
          next

        [] ->
          brain.wake_for(resident_id, key, note, purpose, opts)
      end
    end
  end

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

    :persistent_term.put({Port, :test}, {self(), Oneiroi.Config.fetch!(:sunna, :wake)})

    on_exit(fn ->
      :persistent_term.erase({Port, :test})
      :persistent_term.erase({Port, resident.id})
    end)

    configure(%{{:sunna, :wake} => Port})

    {:ok, witness: witness, id: resident.id, actor: actor, lily: lily, main: main, code: code}
  end

  defp outcomes(ctx, list), do: :persistent_term.put({Port, ctx.id}, list)

  defp crashed,
    do: {:error, BrainError.new(:brain_turn_crashed, :brain_session_turn_crashed)}

  defp from_code(ctx, text) do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.id, ctx.code, %{to: "Oneiroi chat", text: text}, ctx.lily)

    n
  end

  defp tick(ctx, seconds) do
    Clock.Fake.advance(seconds)
    assert :ok = Sunna.tick(ctx.id) |> settled()
  end

  # A tick answers the wake's failure as it did before (sunna/wake#3).
  defp settled({:error, %{kind: :brain_turn_crashed}}), do: :ok
  defp settled(other), do: other

  defp woken(ctx, n) do
    id = ctx.id
    assert_received {:woken, ^id, note}
    assert note =~ "##{n} from"
    note
  end

  defp not_woken(ctx) do
    id = ctx.id
    refute_received {:woken, ^id, _note}
  end

  defp letter_wakes(ctx) do
    for(w <- Sunna.wakes([ctx.id], 500), w.channel == "letter", do: w)
    |> Enum.sort_by(& &1.at, DateTime)
  end

  # The platform's letters to a conversation, newest last.
  defp told(resident_id, key) do
    resident_id
    |> Kumbukumbu.envelopes()
    |> Enum.filter(&(&1.to_session == key and &1.from_name == "the platform"))
    |> Enum.map(&Kumbukumbu.letter(resident_id, &1.number))
  end

  test "a crashed wake is recorded failed and wakes her again once its wait is out; the retry reads the letter",
       ctx do
    n = from_code(ctx, "secret words")
    outcomes(ctx, [crashed(), crashed()])

    # The first wake: her turn crashes, recorded failed.
    tick(ctx, 0)
    woken(ctx, n)
    assert [first] = eventually(fn -> Enum.filter(letter_wakes(ctx), & &1.failed_at) end)
    assert first.failure["kind"] == "brain_turn_crashed"

    # A minute on, due again: the second wake crashes too.
    tick(ctx, 60)
    woken(ctx, n)

    # Two minutes after the second failure, not one: spacing has passed,
    # the wait has not.
    tick(ctx, 60)
    not_woken(ctx)

    # Its wait out, the retry runs, and she reads it in her chat.
    tick(ctx, 60)
    note = woken(ctx, n)
    refute note =~ "secret words"

    {:ok, _session, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.main)
    assert Enum.any?(messages, &(&1.role == "system" and &1.content =~ "##{n} from"))
    assert Enum.any?(messages, &(&1.role == "assistant" and &1.content == "Good morning."))

    wakes = eventually(fn -> letter_wakes(ctx) end, &(length(&1) == 3))
    assert [f1, f2, ran] = wakes
    assert f1.failed_at && f2.failed_at
    refute ran.failed_at

    # Woken once it ran: nothing wakes her for it again.
    tick(ctx, 300)
    not_woken(ctx)
  end

  test "a wake that keeps crashing ends after the last retry, and the conversation that sent it is told",
       ctx do
    retries = Oneiroi.Config.fetch!(:sunna, :letter_wake_retries)
    assert retries == 3
    n = from_code(ctx, "secret words")
    outcomes(ctx, List.duplicate(crashed(), retries + 1))

    tick(ctx, 0)
    woken(ctx, n)

    for wait <- [60, 120, 240] do
      tick(ctx, wait - 1)
      not_woken(ctx)
      tick(ctx, 1)
      woken(ctx, n)
    end

    # Its last try failed: Claude Code, which sent it, is told.
    assert [letter] = told(ctx.id, ctx.code)
    assert letter.text =~ "##{n}"
    assert letter.text =~ "your Oneiroi chat"
    assert letter.text =~ "tried #{retries + 1} times"
    assert letter.text =~ "brain_turn_crashed"
    refute letter.text =~ "secret words"

    # Every try is on the log, each failed; nothing more wakes her.
    wakes = eventually(fn -> letter_wakes(ctx) end, &(length(&1) == retries + 1))
    assert Enum.all?(wakes, &(&1.failed_at && &1.failure["kind"] == "brain_turn_crashed"))

    tick(ctx, 3600)
    not_woken(ctx)
    assert [_once] = told(ctx.id, ctx.code)
  end

  test "a housemate's letter whose last try fails tells her conversation, by her own number",
       ctx do
    outcomes(ctx, List.duplicate(crashed(), 4))
    iris = Fixtures.resident!(ctx.witness)
    {:ok, chat} = Kumbukumbu.main_session(iris.id, ctx.witness.id, ctx.actor)

    {:ok, %{number: n, copy: mine}} =
      Kumbukumbu.send_sibling_letter(
        %{id: iris.id, name: "Iris"},
        chat,
        %{id: ctx.id, name: "Lily"},
        %{text: "from Iris", open: true},
        Actor.new(:resident, iris.id)
      )

    tick(ctx, 0)
    woken(ctx, n)

    for wait <- [60, 120, 240] do
      tick(ctx, wait)
      woken(ctx, n)
    end

    {:ok, %{name: name}} = AgathosDaimon.fetch(ctx.id)
    assert [letter] = told(iris.id, chat)
    assert letter.text =~ "##{mine} to #{name}'s Oneiroi chat"
  end

  test "a wake that ran, a decline and a wait outlasted leave each letter woken once", ctx do
    outlasted = {:error, BrainError.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
    outcomes(ctx, [outlasted])
    a = from_code(ctx, "first")

    # Outlasted: still her turn running, no failure, never woken again.
    tick(ctx, 0)
    woken(ctx, a)
    tick(ctx, 600)
    not_woken(ctx)

    # A wake that runs: once.
    b = from_code(ctx, "second")
    tick(ctx, 60)
    woken(ctx, b)
    tick(ctx, 600)
    not_woken(ctx)

    assert Enum.all?(eventually(fn -> letter_wakes(ctx) end), &is_nil(&1.failed_at))
    assert told(ctx.id, ctx.code) == []
  end
end
