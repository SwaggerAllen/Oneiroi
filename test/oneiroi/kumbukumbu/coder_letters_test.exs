defmodule Oneiroi.Kumbukumbu.CoderLettersTest do
  @moduledoc """
  Letters for a step bound to her coder go by key (kumbukumbu#169): to
  `coder`, carrying the step, held at the binding's session key until a
  turn there reads them, never sent by title, so a second conversation of
  the same runtime in the same folder never sees them (example 17). A
  letter written before the hand-off is routed at it. A wake's or a
  continuation's nonce makes the turn the platform's words; a prompt that
  only looks like the line is his (examples 11, 30, 57).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Brain.WaitingOnHer
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    me = Actor.new(:resident, resident.id)

    {:ok, _token} =
      Oneiroi.AgathosDaimon.register_adapter(
        resident.id,
        "coder-codex",
        "brain",
        Actor.new(:witness, witness.id)
      )

    open = fn ->
      {:ok, key} =
        Kumbukumbu.open_adapter(resident.id, "coder-codex", [witness.id], me,
          label: "lily-code",
          runtime: "codex"
        )

      key
    end

    a = open.()
    b = open.()

    {:ok, chat} =
      Kumbukumbu.main_session(resident.id, witness.id, Actor.new(:witness, witness.id))

    step = %{"household" => witness.id, "task" => 123, "act" => "123.8"}
    {:ok, id: resident.id, a: a, b: b, chat: chat, me: me, step: step}
  end

  defp to_coder(ctx, to_session, text \\ "answer") do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.id,
        ctx.chat,
        %{to: "coder", step: ctx.step, to_session: to_session, text: text},
        ctx.me
      )

    n
  end

  defp numbers(letters), do: Enum.map(letters, & &1.number)

  test "a letter for a bound step reaches its conversation alone, by key", ctx do
    n = to_coder(ctx, ctx.a)

    assert [^n] = numbers(Kumbukumbu.inbox(ctx.id, ctx.a))
    assert [] = Kumbukumbu.inbox(ctx.id, ctx.b)
    assert [^n] = Kumbukumbu.held_letters(ctx.id, ctx.a)
    assert %{to_session: a} = Kumbukumbu.letter_status(ctx.id, n)
    assert a == ctx.a

    assert :ok = Kumbukumbu.read_letters(ctx.id, ctx.a, [n], ctx.me)
    assert [] = Kumbukumbu.inbox(ctx.id, ctx.a)
    assert [] = Kumbukumbu.held_letters(ctx.id, ctx.a)
  end

  test "unread by its addressee as its key's inbox counts it: until the conversation at its key reads it",
       ctx do
    held = to_coder(ctx, nil)
    n = to_coder(ctx, ctx.a)
    unread? = &Kumbukumbu.unread_by_addressee?(Kumbukumbu.letter(ctx.id, &1))

    assert unread?.(held)
    assert unread?.(n)

    :ok = Kumbukumbu.read_letters(ctx.id, ctx.a, [n], ctx.me)
    refute unread?.(n)
    assert [] = Kumbukumbu.inbox(ctx.id, ctx.a)

    # Read by key, the reader's name is on it and `coder` never is: the
    # by-name test this replaces counted it unread for ever.
    refute "coder" in Kumbukumbu.letter(ctx.id, n).read_by
  end

  test "his letter to her coder waits on her until its key reads it, then leaves the list",
       ctx do
    witness = Actor.new(:witness, ctx.step["household"])

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "coder", step: ctx.step, to_session: ctx.a, text: "pick it up"},
        witness
      )

    waiting = fn ->
      for %{kind: "letter", ref: ref} <- WaitingOnHer.list(ctx.id), do: ref
    end

    assert n in waiting.()
    :ok = Kumbukumbu.read_letters(ctx.id, ctx.a, [n], ctx.me)
    refute n in waiting.()
  end

  test "a letter to coder that cites no step is refused by its own kind, and nothing is sent",
       ctx do
    for step <- [nil, %{"task" => 123}] do
      assert {:error, %{kind: :kumbukumbu_letter_step_missing, meaning: meaning}} =
               Kumbukumbu.send_letter(
                 ctx.id,
                 ctx.chat,
                 %{to: "coder", step: step, to_session: ctx.a, text: "x"},
                 ctx.me
               )

      assert meaning =~ "cites no step"
    end

    assert [] = Kumbukumbu.letters(ctx.id)
  end

  test "a letter written before the hand-off is routed at it, and re-routed to a new binding",
       ctx do
    n = to_coder(ctx, nil)
    assert [] = Kumbukumbu.inbox(ctx.id, ctx.a)

    assert {:ok, [^n]} = Kumbukumbu.route_letters(ctx.id, ctx.step, ctx.a, ctx.me)
    assert {:ok, []} = Kumbukumbu.route_letters(ctx.id, ctx.step, ctx.a, ctx.me)
    assert [^n] = numbers(Kumbukumbu.inbox(ctx.id, ctx.a))

    assert {:ok, [^n]} = Kumbukumbu.route_letters(ctx.id, ctx.step, ctx.b, ctx.me)
    assert [] = Kumbukumbu.inbox(ctx.id, ctx.a)
    assert [^n] = numbers(Kumbukumbu.inbox(ctx.id, ctx.b))

    other = Map.put(ctx.step, "act", "123.9")
    assert {:ok, []} = Kumbukumbu.route_letters(ctx.id, other, ctx.a, ctx.me)
  end

  test "a title-addressed letter is still read by name in a coder's conversation", ctx do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.id, ctx.chat, %{to: "Codex · lily-code", text: "hi"}, ctx.me)

    assert n in numbers(Kumbukumbu.inbox(ctx.id, ctx.a))
  end

  test "a wake's nonce makes the turn the platform's, once; a look-alike is his words", ctx do
    n = to_coder(ctx, ctx.a)
    {:ok, %{wake_id: wake_id, nonce: nonce}} = Kumbukumbu.issue_wake(ctx.id, ctx.a, n, :daemon)
    assert nonce =~ ~r/\A[0-9a-f]{32}\z/

    # His own words, no nonce: his.
    {:ok, %{speaker: :witness}} =
      Kumbukumbu.start_turn(ctx.id, ctx.a, Kumbukumbu.turn_ref(), ctx.me, %{})

    # Another conversation's turn presenting it: his (the wake named A).
    {:ok, %{speaker: :witness}} =
      Kumbukumbu.start_turn(ctx.id, ctx.b, Kumbukumbu.turn_ref(), ctx.me, %{wake_nonce: nonce})

    ref = Kumbukumbu.turn_ref()

    {:ok, %{speaker: :platform}} =
      Kumbukumbu.start_turn(ctx.id, ctx.a, ref, ctx.me, %{wake_nonce: nonce})

    assert %{speaker: "platform", wake_id: ^wake_id} = Kumbukumbu.turn_record(ctx.id, ctx.a, ref)

    # Answered once: the same nonce again is his.
    {:ok, %{speaker: :witness}} =
      Kumbukumbu.start_turn(ctx.id, ctx.a, Kumbukumbu.turn_ref(), ctx.me, %{wake_nonce: nonce})

    # A garbled nonce is never an error.
    {:ok, %{speaker: :witness}} =
      Kumbukumbu.start_turn(ctx.id, ctx.a, Kumbukumbu.turn_ref(), ctx.me, %{wake_nonce: "x"})
  end

  test "a pending binding's wake (no key) is answered by the conversation the daemon started",
       ctx do
    n = to_coder(ctx, nil)
    {:ok, %{nonce: nonce}} = Kumbukumbu.issue_wake(ctx.id, nil, n, :daemon)

    {:ok, %{speaker: :platform}} =
      Kumbukumbu.start_turn(ctx.id, ctx.b, Kumbukumbu.turn_ref(), ctx.me, %{wake_nonce: nonce})
  end

  test "a continuation is issued only for a letter waiting here, and within the hour's bound",
       ctx do
    n = to_coder(ctx, ctx.a)

    assert {:error, %{kind: :kumbukumbu_continuation_refused} = e} =
             Kumbukumbu.continuation(ctx.id, ctx.b, n)

    assert e.details[:refusal] == "nothing_waiting"

    assert {:ok, %{nonce: nonce, line: "Oneiroi: letter #" <> _}} =
             Kumbukumbu.continuation(ctx.id, ctx.a, n)

    {:ok, %{speaker: :platform}} =
      Kumbukumbu.start_turn(ctx.id, ctx.a, Kumbukumbu.turn_ref(), ctx.me, %{wake_nonce: nonce})

    for _ <- 2..20, do: {:ok, _} = Kumbukumbu.continuation(ctx.id, ctx.a, n)

    assert {:error, %{details: details}} = Kumbukumbu.continuation(ctx.id, ctx.a, n)
    assert details[:refusal] == "bound_exceeded"
  end
end
