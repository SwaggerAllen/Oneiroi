defmodule Oneiroi.Kumbukumbu.CoderTurnsTest do
  @moduledoc """
  A coder's conversation (kumbukumbu#169, #170): each turn records what
  its runtime reported and who spoke; her primary's turns carry a lease
  open from the turn's start to its terminal, never stored but as its
  hash; and the delegations registered against a lease keep that turn
  for life, whichever turn is open later (examples 18, 91–93).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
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

    {:ok, key} =
      Kumbukumbu.open_adapter(resident.id, "coder-codex", [witness.id], me,
        label: "/home/w/Oneiroi/lily-code",
        runtime: "codex"
      )

    Process.put(:household, witness.id)
    {:ok, id: resident.id, key: key, me: me, witness: witness}
  end

  defp start(ctx, attrs \\ %{}) do
    ref = Kumbukumbu.turn_ref()
    {:ok, started} = Kumbukumbu.start_turn(ctx.id, ctx.key, ref, ctx.me, attrs)
    {ref, started}
  end

  test "a turn records the runtime's turn id and the model as reported, nil as unreported", ctx do
    {ref, %{speaker: :witness}} = start(ctx, %{runtime_turn_id: "T1", model: " gpt-6.3-astra "})

    assert %{model: "gpt-6.3-astra", runtime_turn_id: "T1", speaker: "witness"} =
             Kumbukumbu.turn_record(ctx.id, ctx.key, ref)

    {ref2, _} = start(ctx, %{model: ""})
    assert %{model: nil} = Kumbukumbu.turn_record(ctx.id, ctx.key, ref2)
  end

  test "the lease is 32 hex, stored only as its hash, and lives as long as its conversation",
       ctx do
    {t1, %{lease: l1}} = start(ctx)
    assert l1 =~ ~r/\A[0-9a-f]{32}\z/
    refute Kumbukumbu.turn_record(ctx.id, ctx.key, t1).lease_id == l1

    assert {:ok, %{turn_ref: ^t1, session_key: key}} = Kumbukumbu.lease_check(ctx.id, l1)
    assert key == ctx.key

    # The next turn start closes T1 (`next_turn`); L1 still names T1, and
    # the newer L2 does not make it stale.
    {t2, %{lease: l2}} = start(ctx)
    assert %{closed_how: "next_turn"} = Kumbukumbu.turn_record(ctx.id, ctx.key, t1)
    assert {:ok, %{turn_ref: ^t1}} = Kumbukumbu.lease_check(ctx.id, l1)
    assert {:ok, %{turn_ref: ^t2}} = Kumbukumbu.lease_check(ctx.id, l2)
    assert Kumbukumbu.turn_open?(ctx.id, ctx.key, t2)
    refute Kumbukumbu.turn_open?(ctx.id, ctx.key, t1)

    # The conversation's end makes every lease of it stale.
    :ok = Kumbukumbu.end_session(ctx.id, ctx.key, "exit", ctx.me)

    for lease <- [l1, l2] do
      assert {:error, %{kind: :kumbukumbu_lease_stale} = e} =
               Kumbukumbu.lease_check(ctx.id, lease)

      assert e.details[:refusal] == "stale_lease"
      assert e.details[:closed] == "session_end"
    end
  end

  test "only her primary's conversations carry a lease", ctx do
    {:ok, other} =
      Kumbukumbu.open_adapter(ctx.id, "coder-claude-code", [ctx.witness.id], ctx.me,
        label: "lily-code",
        runtime: "claude-code"
      )

    assert {:ok, %{lease: nil}} =
             Kumbukumbu.start_turn(ctx.id, other, Kumbukumbu.turn_ref(), ctx.me, %{})

    {:ok, chat} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.me)

    assert {:ok, %{lease: nil}} =
             Kumbukumbu.start_turn(ctx.id, chat, Kumbukumbu.turn_ref(), ctx.me, %{})
  end

  test "a missing, garbled or another resident's lease is unknown", ctx do
    {_t, %{lease: lease}} = start(ctx)
    other = Fixtures.resident!(ctx.witness)

    for bad <- [nil, "", "nothex", String.upcase(lease), lease <> "0"] do
      assert {:error, %{kind: :kumbukumbu_lease_unknown} = e} =
               Kumbukumbu.lease_check(ctx.id, bad)

      assert e.details[:refusal] == "unknown_lease"
    end

    assert {:error, %{kind: :kumbukumbu_lease_unknown}} = Kumbukumbu.lease_check(other.id, lease)
  end

  test "a capture at Stop closes the turn; one ended without stop waits for its terminal", ctx do
    {t1, %{lease: l1}} = start(ctx, %{runtime_turn_id: "R1"})

    :ok =
      Kumbukumbu.capture(ctx.id, ctx.key, t1, DateTime.utc_now(), [msg("user", "hi")], ctx.me,
        coder: true,
        runtime_turn_id: "R1",
        ending: "ended_without_stop",
        reply_unavailable: true
      )

    assert {:ok, _} = Kumbukumbu.lease_check(ctx.id, l1)

    assert %{ending: "ended_without_stop", reply_unavailable: true} =
             Kumbukumbu.turn_record(ctx.id, ctx.key, t1)

    {t2, %{lease: l2}} = start(ctx)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        t2,
        DateTime.utc_now(),
        [msg("user", "go"), msg("assistant", "done. OUROBOROS and more")],
        ctx.me,
        coder: true
      )

    assert {:error, %{kind: :kumbukumbu_lease_stale}} = Kumbukumbu.lease_check(ctx.id, l2)

    assert %{closed_how: "stop", stopped: "ouroboros"} =
             Kumbukumbu.turn_record(ctx.id, ctx.key, t2)

    {:ok, _s, messages} = Kumbukumbu.transcript({:resident, ctx.id}, ctx.key)
    assert Enum.any?(messages, &(&1.content == "done. OUROBOROS"))
  end

  test "the session's end closes its open turn, and a resume is recorded only after an end",
       ctx do
    {t1, %{lease: l1}} = start(ctx)
    assert :ok = Kumbukumbu.resume_session(ctx.id, ctx.key, ctx.me)
    assert %{ended: false, open_turn: ^t1} = Kumbukumbu.conversation(ctx.id, ctx.key)

    assert :ok = Kumbukumbu.end_session(ctx.id, ctx.key, "exit", ctx.me)
    assert :ok = Kumbukumbu.end_session(ctx.id, ctx.key, "exit", ctx.me)
    assert {:error, %{kind: :kumbukumbu_lease_stale}} = Kumbukumbu.lease_check(ctx.id, l1)
    assert %{ended: true, open_turn: nil} = Kumbukumbu.conversation(ctx.id, ctx.key)
    assert [] = Kumbukumbu.open_coder_conversations(ctx.id, "codex")

    assert :ok = Kumbukumbu.resume_session(ctx.id, ctx.key, ctx.me)
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, ctx.key)

    assert [%{session_key: key, title: "Codex · lily-code"}] =
             Kumbukumbu.open_coder_conversations(ctx.id, "codex")

    assert key == ctx.key
  end

  # Examples 91 and 92: each run names the turn whose lease registered
  # it, never the turn open at registration or later.
  test "delegations keep their lease's turn for life, and end once", ctx do
    {t1, %{lease: l1}} = start(ctx)
    {:ok, c1} = Kumbukumbu.lease_check(ctx.id, l1)

    {:ok, %{delegation_id: d1}} =
      Kumbukumbu.start_delegation(ctx.id, delegation(c1, "wt-a"), ctx.me)

    {t2, %{lease: l2}} = start(ctx)
    {:ok, c2} = Kumbukumbu.lease_check(ctx.id, l2)

    {:ok, %{delegation_id: d2}} =
      Kumbukumbu.start_delegation(ctx.id, delegation(c2, "wt-b"), ctx.me)

    {:ok, %{delegation_id: d3}} =
      Kumbukumbu.start_delegation(ctx.id, delegation(c2, "wt-c"), ctx.me)

    assert %{turn_ref: ^t1} = Kumbukumbu.delegation(ctx.id, d1)
    assert %{turn_ref: ^t2} = Kumbukumbu.delegation(ctx.id, d2)
    assert %{turn_ref: ^t2} = Kumbukumbu.delegation(ctx.id, d3)
    assert [^d1, ^d2, ^d3] = Enum.map(Kumbukumbu.open_delegations(ctx.id), & &1.delegation_id)

    ended = %{outcome: "done", model: "gpt-6.3-astra", brief: "b", final_message: "f"}

    assert {:ok, %{outcome: "done", first: true}} =
             Kumbukumbu.end_delegation(ctx.id, d1, ended, ctx.me)

    assert {:ok, %{outcome: "done", first: false}} =
             Kumbukumbu.end_delegation(ctx.id, d1, %{ended | outcome: "failed"}, ctx.me)

    assert :ok = Kumbukumbu.mark_abandoned(ctx.id, [d1, d2], ctx.me)
    assert %{outcome: "done"} = Kumbukumbu.delegation(ctx.id, d1)
    assert %{outcome: "abandoned"} = Kumbukumbu.delegation(ctx.id, d2)
    assert [^d3] = Enum.map(Kumbukumbu.open_delegations(ctx.id), & &1.delegation_id)

    assert [_, _, _] = Kumbukumbu.delegations_for_step(ctx.id, ctx.witness.id, 123, "123.8")

    assert {:error, %{kind: :kumbukumbu_no_such_delegation}} =
             Kumbukumbu.end_delegation(ctx.id, Ecto.UUID.generate(), ended, ctx.me)
  end

  defp delegation(c, worktree),
    do: %{
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      lease_id: c.lease_id,
      household: Process.get(:household),
      task: 123,
      act: "123.8",
      runtime: "claude-code",
      worktree: worktree
    }

  defp msg(role, content),
    do: %{
      role: String.to_existing_atom(role),
      content: content,
      sent_at: nil,
      actor: Actor.new(:resident, nil),
      refusal: false
    }
end
