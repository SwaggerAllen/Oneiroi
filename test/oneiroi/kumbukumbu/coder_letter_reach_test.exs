defmodule Oneiroi.Kumbukumbu.CoderLetterReachTest do
  @moduledoc """
  Letters to her coder reach the conversation doing the work (T186,
  kumbukumbu/coders#2, sunna/coder#14): one conversation, two in one
  folder, and a live conversation displaced by one that never works,
  which takes the slot back at its next turn once the holder has gone
  silent; two working conversations never trade it; an unread hand-off
  to a silent conversation says so where the step is read.
  """
  use Oneiroi.DataCase, async: true
  use ExUnitProperties

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Clock.Fake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Coders

  @runtime "claude-code"

  setup do
    world()
  end

  defp world do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id)
    h = witness.id

    {:ok, _} = AgathosDaimon.register_adapter(resident.id, "coder-claude-code", "brain", andrew)

    :ok =
      AgathosDaimon.set_coders(
        resident.id,
        %{primary: @runtime, secondaries: [], fallback: true, cap: 4},
        andrew
      )

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    _ = Fixtures.agreed!(resident.id, witness.id)
    Fake.put(~U[2026-12-18 09:00:00.000000Z])

    %{id: resident.id, h: h, me: me, witness_id: witness.id, coder: "coder:#{resident.id}"}
  end

  defp open(ctx, folder \\ "lily-code") do
    {:ok, key} =
      Kumbukumbu.open_adapter(ctx.id, "coder-claude-code", [ctx.witness_id], ctx.me,
        label: folder,
        runtime: @runtime
      )

    key
  end

  defp turn(ctx, key), do: Kumbukumbu.start_turn(ctx.id, key, Kumbukumbu.turn_ref(), ctx.me, %{})

  # A turn started and captured, as the Stop hook captures it.
  defp worked(ctx, key) do
    ref = Kumbukumbu.turn_ref()
    {:ok, _} = Kumbukumbu.start_turn(ctx.id, key, ref, ctx.me, %{})
    at = Clock.now()
    Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [%{role: :assistant, content: "worked #{ref}", sent_at: at, actor: ctx.me}],
        ctx.me
      )
  end

  defp step(ctx) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: ctx.coder}]]
        },
        ctx.me
      )

    {n, "#{n}.1"}
  end

  defp hand_off(ctx) do
    {n, act} = step(ctx)

    {:ok, %{number: letter}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{
          to: "coder",
          text: "Build #{act}",
          step: %{"household" => ctx.h, "task" => n, "act" => act}
        },
        Actor.platform()
      )

    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
    {n, act, letter}
  end

  defp numbers(ctx, key), do: Enum.map(Kumbukumbu.inbox(ctx.id, key), & &1.number)

  defp holder(ctx), do: Kumbukumbu.coder_slot_key(ctx.id, @runtime)

  test "one conversation: the hand-off is in its inbox once and read there", ctx do
    a = open(ctx)
    {n, act, letter} = hand_off(ctx)
    assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, act)
    assert [^letter] = numbers(ctx, a)
    assert :ok = Kumbukumbu.read_letters(ctx.id, a, [letter], ctx.me)
    assert [] = numbers(ctx, a)
  end

  test "two in one folder: the newer opening holds the slot, and the letter is its alone", ctx do
    a = open(ctx)
    Fake.advance(60)
    b = open(ctx)
    assert holder(ctx) == b
    {n, act, letter} = hand_off(ctx)
    assert %{state: :live, session_key: ^b} = Sunna.binding(ctx.h, n, act)
    assert [^letter] = numbers(ctx, b)
    assert [] = numbers(ctx, a)

    # Both work: neither is silent, so a turn in the displaced one takes nothing.
    for _ <- 1..3 do
      Fake.advance(20 * 60)
      worked(ctx, b)
      worked(ctx, a)
    end

    assert holder(ctx) == b
    assert [^letter] = numbers(ctx, b)
  end

  test "a live conversation displaced by one that never works takes the slot back at its next turn once the holder is silent",
       ctx do
    live = open(ctx)
    worked(ctx, live)
    {early, early_act, early_letter} = hand_off(ctx)
    assert %{session_key: ^live} = Sunna.binding(ctx.h, early, early_act)

    # A conversation opened elsewhere, which then never speaks again.
    Fake.advance(60)
    dead = open(ctx, "...")
    assert holder(ctx) == dead
    assert %{ended: true} = Kumbukumbu.conversation(ctx.id, live)
    {n, act, letter} = hand_off(ctx)
    assert %{session_key: ^dead} = Sunna.binding(ctx.h, n, act)

    # Before the bound, the live one's turns leave the slot where it is,
    # and its inbox stays empty: the 12-24 sighting.
    Fake.advance(30 * 60)
    worked(ctx, live)
    assert holder(ctx) == dead
    assert [] = numbers(ctx, live)

    # Past it, the live one's next turn takes it back: its letters and
    # bindings come with it, and the silent one is the displaced one.
    Fake.advance(31 * 60)
    assert {:ok, %{lease: lease}} = turn(ctx, live)
    assert is_binary(lease)
    assert holder(ctx) == live
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, live)
    assert %{ended: true} = Kumbukumbu.conversation(ctx.id, dead)
    assert Enum.sort([letter, early_letter]) == Enum.sort(numbers(ctx, live))
    assert [] = numbers(ctx, dead)
    assert %{state: :live, session_key: ^live} = Sunna.binding(ctx.h, n, act)
    assert %{state: :live, session_key: ^live} = Sunna.binding(ctx.h, early, early_act)
    assert [%{session_key: ^live}] = Kumbukumbu.open_coder_conversations(ctx.id, @runtime)

    # A hand-off now binds to the conversation doing the work, and is read there.
    {next, next_act, next_letter} = hand_off(ctx)
    assert %{state: :live, session_key: ^live} = Sunna.binding(ctx.h, next, next_act)
    assert :ok = Kumbukumbu.read_letters(ctx.id, live, [letter, next_letter], ctx.me)
    assert [^early_letter] = numbers(ctx, live)
  end

  test "a holder killed mid-turn stays heard while its turn is in flight", ctx do
    live = open(ctx)
    Fake.advance(60)
    dead = open(ctx)
    assert {:ok, _} = turn(ctx, dead)

    Fake.advance(2 * 3600)
    worked(ctx, live)
    assert holder(ctx) == dead

    Fake.advance(5 * 3600)
    assert {:ok, %{lease: lease}} = turn(ctx, live)
    assert is_binary(lease)
    assert holder(ctx) == live
  end

  test "a superseded conversation's inbox is empty and its read records nothing (the reader's nil)",
       ctx do
    old = open(ctx)
    Fake.advance(60)
    new = open(ctx)
    {_n, _act, letter} = hand_off(ctx)

    assert [] = Kumbukumbu.inbox(ctx.id, old)
    assert :ok = Kumbukumbu.read_letters(ctx.id, old, [letter], ctx.me)
    assert [^letter] = numbers(ctx, new)
    assert %{to_session: ^new} = Kumbukumbu.letter_status(ctx.id, letter)
  end

  test "an unread hand-off to a silent conversation says so on the step and on her read of the task",
       ctx do
    a = open(ctx)
    worked(ctx, a)
    {n, act, _letter} = hand_off(ctx)

    view = fn -> Sunna.queue_binding_view(row(ctx, n, act)).words end
    assert view.() =~ "not yet read"
    refute view.() =~ "has not spoken"

    Fake.advance(61 * 60)
    words = view.()
    assert words =~ "handed off; addressed to Claude Code · lily-code, not yet read; unread since"
    assert words =~ "has not spoken since 2026-12-18 09:00 UTC"

    text = task_text(ctx, n)
    assert text =~ "#{act} Build (implement)"
    assert text =~ "has not spoken since 2026-12-18 09:00 UTC"

    # Heard from again, it is not silent.
    worked(ctx, a)
    refute view.() =~ "has not spoken"
  end

  # Change 1 of 186.2's review: the holder that took the slot has ended
  # (a one-off run's SessionEnd hook) before the displaced conversation's
  # next turn. With its bindings already ended by the session-end job
  # (`job_first`), or before that job runs, which then runs late.
  defp ended_holder_take_back(ctx, job_first) do
    a = open(ctx)
    worked(ctx, a)
    {n, act, letter} = hand_off(ctx)
    assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, act)

    Fake.advance(60)
    b = open(ctx, "...")
    assert holder(ctx) == b
    assert %{state: :live, session_key: ^b} = Sunna.binding(ctx.h, n, act)
    assert [^letter] = numbers(ctx, b)

    :ok = Kumbukumbu.end_session(ctx.id, b, "exit", ctx.me)

    if job_first do
      :ok = Coders.session_ended(ctx.id, b, "exit", Clock.now())
      assert %{state: :ended, session_key: ^b} = Sunna.binding(ctx.h, n, act)
    end

    Fake.advance(60)
    assert {:ok, %{lease: lease}} = turn(ctx, a)
    assert is_binary(lease)
    assert holder(ctx) == a
    assert [^letter] = numbers(ctx, a)
    assert [] = numbers(ctx, b)
    assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, act)

    unless job_first do
      # The late session-end job leaves the binding now at A alone.
      :ok = Coders.session_ended(ctx.id, b, "exit", Clock.now())
      assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, act)
    end

    # A later letter for the step, routed as her letter_send routes it, reaches A, once.
    assert {:ok, %{to_session: ^a} = route} = Sunna.coder_letter_route(ctx.id, act)

    {:ok, %{number: later}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        Map.merge(%{to: "coder", text: "More on #{act}"}, route),
        Actor.platform()
      )

    assert Enum.sort([letter, later]) == Enum.sort(numbers(ctx, a))
    assert [] = numbers(ctx, b)
    assert %{to_session: ^a} = Kumbukumbu.letter_status(ctx.id, later)

    # The binding is A's now: A's own end ends it.
    :ok = Kumbukumbu.end_session(ctx.id, a, "exit", ctx.me)
    :ok = Coders.session_ended(ctx.id, a, "exit", Clock.now())
    assert %{state: :ended, session_key: ^a} = Sunna.binding(ctx.h, n, act)
  end

  test "taking the slot back from a holder that has ended, its bindings already ended, brings its letter and binding",
       ctx do
    ended_holder_take_back(ctx, true)
  end

  test "taking the slot back from a holder that has ended, before the job ending its bindings runs, brings them; the late job ends nothing",
       ctx do
    ended_holder_take_back(ctx, false)
  end

  test "a new conversation opening after the holder ended takes nothing from the ended holder (sunna#219, #221)",
       ctx do
    a = open(ctx)
    {n, act, letter} = hand_off(ctx)
    :ok = Kumbukumbu.end_session(ctx.id, a, "exit", ctx.me)
    :ok = Coders.session_ended(ctx.id, a, "exit", Clock.now())
    Fake.advance(60)
    c = open(ctx, "elsewhere")
    assert holder(ctx) == c
    assert %{state: :ended, session_key: ^a} = Sunna.binding(ctx.h, n, act)
    assert [] = numbers(ctx, c)
    assert %{to_session: ^a} = Kumbukumbu.letter_status(ctx.id, letter)
  end

  test "an unread hand-off that landed mid-turn, in a conversation that then fell silent, says so",
       ctx do
    a = open(ctx)
    ref = Kumbukumbu.turn_ref()
    {:ok, _} = Kumbukumbu.start_turn(ctx.id, a, ref, ctx.me, %{})
    at = Clock.now()
    Fake.advance(30)
    {n, act, _letter} = hand_off(ctx)
    Fake.advance(30)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        a,
        ref,
        at,
        [%{role: :assistant, content: "done", sent_at: at, actor: ctx.me}],
        ctx.me
      )

    view = fn -> Sunna.queue_binding_view(row(ctx, n, act)).words end
    assert view.() =~ "not yet read"
    refute view.() =~ "has not spoken"

    Fake.advance(61 * 60)
    words = view.()
    assert words =~ "not yet read; unread since 2026-12-18 09:00 UTC"
    assert words =~ "has not spoken since 2026-12-18 09:01 UTC"
  end

  defp row(ctx, n, act),
    do:
      ctx.h
      |> Sunna.queue_task(n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.act_id == act))

  defp task_text(ctx, n) do
    {:ok, key} =
      Kumbukumbu.main_session(ctx.id, ctx.witness_id, Actor.new(:witness, ctx.witness_id))

    turn = %{
      resident_id: ctx.id,
      session_key: key,
      turn_ref: "t-read",
      started_at: Clock.now(),
      resident: ctx.me
    }

    {text, _turn} = Tools.execute("queue", Jason.encode!(%{action: "task", task: n}), turn)
    text
  end

  describe "the slot over many turns (kumbukumbu/coders#2)" do
    property "the slot changes hands at a turn only from a silent or ended holder, and only the holder's inbox has the letter",
             _ctx do
      check all(
              steps <-
                list_of(
                  tuple({member_of([:a, :b]), integer(0..90), member_of([:work, :work, :end])}),
                  min_length: 1,
                  max_length: 12
                ),
              job_runs <- list_of(boolean(), length: 12),
              max_runs: 20
            ) do
        ctx = world()
        a = open(ctx)
        Fake.advance(60)
        b = open(ctx)
        keys = %{a: a, b: b}
        {n, act, letter} = hand_off(ctx)

        steps
        |> Enum.zip(job_runs)
        |> Enum.each(fn {{who, minutes, what}, job} ->
          Fake.advance(minutes * 60)
          before = holder(ctx)
          key = keys[who]

          case what do
            # The holder's runtime exits (its SessionEnd hook); the job that
            # ends its bindings runs now or is left to run late.
            :end ->
              :ok = Kumbukumbu.end_session(ctx.id, before, "exit", ctx.me)
              if job, do: :ok = Coders.session_ended(ctx.id, before, "exit", Clock.now())
              assert holder(ctx) == before

            # An ended holder speaks again only through a resume, not here.
            :work when key == before ->
              unless ended?(ctx, key), do: worked(ctx, key)
              assert holder(ctx) == before

            :work ->
              silent = Kumbukumbu.coder_silence(ctx.id, before) != nil
              worked(ctx, key)

              # Exactly: it moves to the conversation that worked when, and
              # only when, the holder had gone silent or ended.
              assert holder(ctx) == if(silent, do: key, else: before)
          end

          now = holder(ctx)
          other = if now == a, do: b, else: a
          assert %{to_session: ^now} = Kumbukumbu.letter_status(ctx.id, letter)
          assert [] = numbers(ctx, other)
          assert %{session_key: ^now} = Sunna.binding(ctx.h, n, act)

          unless ended?(ctx, now) do
            assert [^letter] = numbers(ctx, now)
            assert %{state: :live} = Sunna.binding(ctx.h, n, act)
          end
        end)

        # Whatever ran late, a late session-end job never ends the binding at
        # an open holder.
        for k <- [a, b], ended?(ctx, k), do: Coders.session_ended(ctx.id, k, "exit", Clock.now())
        now = holder(ctx)
        unless ended?(ctx, now), do: assert(%{state: :live} = Sunna.binding(ctx.h, n, act))
      end
    end
  end

  defp ended?(ctx, key), do: match?(%{ended: true}, Kumbukumbu.conversation(ctx.id, key))
end
