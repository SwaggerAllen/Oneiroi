defmodule Oneiroi.Sunna.DelegationsTest do
  @moduledoc """
  A secondary's run (sunna#218, kumbukumbu#170): registration's checks in
  their order, each refusal naming its word; the run's end recorded once,
  a limited end recording the secondary limited, and the late letter.
  Acceptance examples 66, 81 and 87.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Delegations
  alias Oneiroi.Sunna.Queue.Reads

  setup tags do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id)
    h = witness.id

    {:ok, _} = AgathosDaimon.register_adapter(resident.id, "coder-claude-code", "brain", andrew)
    Clock.Fake.advance(60)
    {:ok, _} = AgathosDaimon.register_adapter(resident.id, "coder-codex", "brain", andrew)

    key =
      if tags[:legacy] do
        Fixtures.legacy_adapter!(resident.id, "coder-claude-code", "claude-code", witness.id, me)
      else
        {:ok, key} =
          Kumbukumbu.open_adapter(resident.id, "coder-claude-code", [witness.id], me,
            label: "lily-code",
            runtime: "claude-code"
          )

        key
      end

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{resident.id}"}]]
        },
        me
      )

    act = "#{n}.1"
    :ok = Sunna.queue_hand_off(h, n, act, "letter", me)
    :ok = Sunna.queue_take(h, n, act, me)

    %{id: resident.id, h: h, me: me, andrew: andrew, key: key, n: n, act: act}
  end

  defp lease(ctx) do
    turn = Kumbukumbu.turn_ref()
    {:ok, %{lease: lease}} = Kumbukumbu.start_turn(ctx.id, ctx.key, turn, ctx.me, %{})
    {lease, turn}
  end

  defp register(ctx, lease, worktree \\ "/home/w/Oneiroi/lily-code/wt-a"),
    do: Delegations.register(ctx.id, %{step: ctx.act, lease: lease, worktree: worktree}, ctx.me)

  defp refusal({:error, %{details: details}}), do: details[:refusal]

  describe "registration (sunna#218)" do
    test "registers against the lease's turn and answers the secondary, the cap and the fallback",
         ctx do
      {lease, turn} = lease(ctx)

      assert {:ok, r} = register(ctx, lease)
      assert %{runtime: "codex", turn_ref: ^turn, cap: 4, running: 1, fallback: true} = r
      assert r.session_key == ctx.key
      assert r.step == ctx.act
      assert [%{delegation_id: id, turn_ref: ^turn}] = Kumbukumbu.open_delegations(ctx.id)
      assert id == r.delegation_id
    end

    test "each check refuses with its word, in order", ctx do
      assert refusal(register(ctx, "0" |> String.duplicate(32))) == "unknown_lease"

      {lease, _turn} = lease(ctx)
      other = %{ctx | act: "#{ctx.n}.9"}
      assert refusal(register(other, lease)) == "not_bound"

      :ok =
        AgathosDaimon.set_coders(
          ctx.id,
          %{primary: "claude-code", secondaries: [], fallback: true, cap: 1},
          ctx.andrew
        )

      assert refusal(register(ctx, lease)) == "no_secondary"

      :ok =
        AgathosDaimon.set_coders(
          ctx.id,
          %{primary: "claude-code", secondaries: ["codex"], fallback: true, cap: 1},
          ctx.andrew
        )

      assert {:ok, %{delegation_id: holder}} = register(ctx, lease)
      assert {:error, %{details: busy}} = register(ctx, lease)
      assert busy[:refusal] == "worktree_busy"
      assert busy[:holder] == holder
      assert {:error, %{details: full}} = register(ctx, lease, "/home/w/Oneiroi/lily-code/wt-b")
      assert full[:refusal] == "at_capacity"
      assert full[:cap] == 1

      reset = DateTime.add(Clock.now(), 3600, :second)

      :ok =
        AgathosDaimon.record_secondary_limited(
          ctx.id,
          %{runtime: "codex", reset: reset},
          Actor.platform()
        )

      assert {:error, %{details: limited}} =
               register(ctx, lease, "/home/w/Oneiroi/lily-code/wt-c")

      assert limited[:refusal] == "limited"
      assert limited[:reset] == DateTime.to_iso8601(reset)
    end

    @tag :legacy
    test "a step bound to another conversation is the wrong session", ctx do
      other = Fixtures.legacy_adapter!(ctx.id, "coder-claude-code", "claude-code", ctx.h, ctx.me)

      turn = Kumbukumbu.turn_ref()
      {:ok, %{lease: lease}} = Kumbukumbu.start_turn(ctx.id, other, turn, ctx.me, %{})
      assert refusal(register(ctx, lease)) == "wrong_session"
    end
  end

  describe "the lease lives as long as its conversation (kumbukumbu#170)" do
    test "an earlier turn's lease registers while its conversation lives; the run is the minting turn's",
         ctx do
      {lease, minted} = lease(ctx)
      {_later, now} = lease(ctx)
      refute Kumbukumbu.turn_open?(ctx.id, ctx.key, minted)
      :ok = Kumbukumbu.close_turn(ctx.id, ctx.key, now, "stop", ctx.me)

      assert {:ok, %{delegation_id: id, turn_ref: ^minted}} = register(ctx, lease)
      assert [%{delegation_id: ^id, turn_ref: ^minted}] = Kumbukumbu.open_delegations(ctx.id)

      # Its late outcome goes by letter, naming the minting turn, not the open one.
      assert {:ok, %{letter: "sent"}} =
               Delegations.finish(ctx.id, id, %{"outcome" => "done"}, ctx.me)

      assert [%{text: text}] =
               Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.text =~ "delegation #{id}"))

      assert text =~ "started in turn #{minted}"
      refute text =~ now
    end

    test "a lease whose conversation ended is refused stale_lease", ctx do
      {lease, _turn} = lease(ctx)
      :ok = Kumbukumbu.end_session(ctx.id, ctx.key, "exit", ctx.me)
      assert refusal(register(ctx, lease)) == "stale_lease"
    end
  end

  describe "the end (sunna#218)" do
    test "66, 81: done, once; the brief and final message on the record and the task page", ctx do
      {lease, turn} = lease(ctx)
      {:ok, %{delegation_id: id}} = register(ctx, lease)

      ended = %{
        "outcome" => "done",
        "model" => "gpt-6.3-astra",
        "brief" => "Build the thing",
        "final_message" => "Built."
      }

      # The delegating turn still open: no letter; the outcome is on stdout.
      assert {:ok, %{outcome: "done", letter: "none", fallback: true}} =
               Delegations.finish(ctx.id, id, ended, ctx.me)

      assert {:ok, %{outcome: "done"}} =
               Delegations.finish(ctx.id, id, %{ended | "outcome" => "failed"}, ctx.me)

      row = ctx.h |> Reads.task(ctx.n) |> Map.fetch!(:layers) |> List.flatten() |> hd()

      assert [
               %{
                 runtime: "codex",
                 model: "gpt-6.3-astra",
                 brief: "Build the thing",
                 turn_ref: ^turn
               }
             ] =
               Sunna.queue_delegations(ctx.h, row)
    end

    test "a bumped turn's secondary stays recorded there and its outcome goes to the holder",
         ctx do
      {lease, turn} = lease(ctx)
      {:ok, %{delegation_id: id}} = register(ctx, lease)

      {:ok, holder} =
        Kumbukumbu.open_adapter(ctx.id, "coder-claude-code", [ctx.h], ctx.me,
          label: "new coder",
          runtime: "claude-code"
        )

      assert %{closed_how: "session_end"} = Kumbukumbu.turn_record(ctx.id, ctx.key, turn)
      assert refusal(register(ctx, lease)) == "stale_lease"

      assert {:ok, %{letter: "sent"}} =
               Delegations.finish(ctx.id, id, %{"outcome" => "done"}, ctx.me)

      row = ctx.h |> Reads.task(ctx.n) |> Map.fetch!(:layers) |> List.flatten() |> hd()

      assert [%{session_key: key, turn_ref: ^turn, outcome: "done"}] =
               Sunna.queue_delegations(ctx.h, row)

      assert key == ctx.key

      assert [%{to_session: ^holder, text: text}] =
               Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.text =~ "delegation #{id}"))

      assert text =~ "started in turn #{turn}"
      assert [] = Kumbukumbu.held_letters(ctx.id, ctx.key)
    end

    test "87: ended after its turn closed, the platform's letter goes to the lease's conversation",
         ctx do
      {lease, turn} = lease(ctx)
      {:ok, %{delegation_id: a}} = register(ctx, lease)
      {:ok, %{delegation_id: b}} = register(ctx, lease, "/home/w/Oneiroi/lily-code/wt-b")
      :ok = Kumbukumbu.close_turn(ctx.id, ctx.key, turn, "stop", ctx.me)

      for id <- [a, b] do
        assert {:ok, %{letter: "sent"}} =
                 Delegations.finish(ctx.id, id, %{"outcome" => "done"}, ctx.me)
      end

      letters =
        for l <- Kumbukumbu.letters(ctx.id), l.to_name == "coder", l.text =~ "delegation", do: l

      assert length(letters) == 2

      for l <- letters do
        assert l.to_session == ctx.key

        assert l.text =~
                 ~r/\AOneiroi: delegation \S+ for #{Regex.escape(ctx.act)}, started in turn #{turn}, ended: done\z/
      end
    end

    test "a limited end records the secondary limited; a late end with the binding gone rings the bell",
         ctx do
      {lease, turn} = lease(ctx)
      {:ok, %{delegation_id: id}} = register(ctx, lease)
      :ok = Kumbukumbu.close_turn(ctx.id, ctx.key, turn, "stop", ctx.me)

      :ok = Sunna.queue_block(ctx.h, ctx.n, ctx.act, "stuck", nil, ctx.andrew)
      :ok = Sunna.queue_reopen(ctx.h, ctx.n, ctx.act, "again", ctx.andrew)
      assert Sunna.binding(ctx.h, ctx.n, ctx.act) == nil

      reset = "2099-01-01T00:00:00Z"

      assert {:ok, %{letter: "bell", outcome: "limited"}} =
               Delegations.finish(ctx.id, id, %{"outcome" => "limited", "reset" => reset}, ctx.me)

      assert %{limited: %{"codex" => %{delegation_id: ^id}}} = AgathosDaimon.coders(ctx.id)
      kinds = Enum.map(Sunna.coder_bells(ctx.id), & &1.kind)
      assert "delegation_orphaned" in kinds
      assert "secondary_limited" in kinds
    end
  end
end
