defmodule Oneiroi.Sunna.TakeBindingTest do
  @moduledoc """
  A take binds (sunna#219, kumbukumbu#170): her primary coder's take of
  its own step from one of its conversations binds the step there, live,
  when it is unbound or its binding has ended, by the event a handoff
  binds with; a step bound live to another conversation keeps its
  binding. The delegate path then accepts the step.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Coder.Delegations
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.TaskRouter
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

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

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      witness_id: witness.id,
      key: key,
      n: n,
      act: "#{n}.1"
    }
  end

  defp lease(ctx, key) do
    {:ok, %{lease: lease}} =
      Kumbukumbu.start_turn(ctx.id, key, Kumbukumbu.turn_ref(), ctx.me, %{})

    lease
  end

  defp register(ctx, lease),
    do:
      Delegations.register(
        ctx.id,
        %{step: ctx.act, lease: lease, worktree: "/home/w/Oneiroi/lily-code/wt-a"},
        ctx.me
      )

  defp refusal({:error, %{details: details}}), do: details[:refusal]

  defp row(ctx),
    do:
      ctx.h
      |> Reads.task(ctx.n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.act_id == ctx.act))

  test "a take from her primary's conversation binds the unbound step there, live; the delegate path accepts it",
       ctx do
    assert Sunna.binding(ctx.h, ctx.n, ctx.act) == nil
    assert :ok = Service.take(ctx.h, ctx.n, ctx.act, ctx.me, from_session: ctx.key)

    key = ctx.key

    assert %{state: :live, session_key: ^key, runtime: "claude-code"} =
             Sunna.binding(ctx.h, ctx.n, ctx.act)

    assert %{status: "active", binding_attempt_id: attempt} = row(ctx)
    assert is_binary(attempt)
    assert %{state: "live", words: "taken in " <> _} = Sunna.queue_binding_view(row(ctx))

    assert {:ok, %{session_key: ^key}} = register(ctx, lease(ctx, ctx.key))
  end

  test "a take with no conversation binds nothing, and the run is refused not_bound", ctx do
    assert :ok = Service.take(ctx.h, ctx.n, ctx.act, ctx.me)
    assert Sunna.binding(ctx.h, ctx.n, ctx.act) == nil
    assert refusal(register(ctx, lease(ctx, ctx.key))) == "not_bound"
  end

  test "only her coder's own take binds: her witness's take carrying a binding binds nothing",
       ctx do
    assert Bindings.for_take(ctx.h, ctx.n, ctx.act, ctx.key, ctx.andrew) == :none

    assert {:ok, _events} =
             TaskRouter.dispatch_sited(%C.TakeActivity{
               actor: ctx.andrew,
               at: Clock.now(),
               id: ctx.h,
               task: ctx.n,
               act: ctx.act,
               resident_id: ctx.id,
               runtime: "claude-code",
               session_key: ctx.key,
               title: "lily-code",
               letters: []
             })

    assert %{status: "active"} = row(ctx)
    assert Sunna.binding(ctx.h, ctx.n, ctx.act) == nil
  end

  test "a take from a key that is no open conversation of her primary's binds nothing", ctx do
    assert :ok = Service.take(ctx.h, ctx.n, ctx.act, ctx.me, from_session: "no-such-key")
    assert Sunna.binding(ctx.h, ctx.n, ctx.act) == nil
  end

  test "a take rebinds a step whose binding ended", ctx do
    :ok = Sunna.queue_hand_off(ctx.h, ctx.n, ctx.act, "letter", ctx.me)
    :ok = Kumbukumbu.end_session(ctx.id, ctx.key, "exit", ctx.me)
    :ok = Coders.session_ended(ctx.id, ctx.key, "exit", Clock.now())
    assert %{state: :ended} = Sunna.binding(ctx.h, ctx.n, ctx.act)

    {:ok, next} =
      Kumbukumbu.open_adapter(ctx.id, "coder-claude-code", [ctx.witness_id], ctx.me,
        label: "lily-code-2",
        runtime: "claude-code"
      )

    assert %{state: :ended} = Sunna.binding(ctx.h, ctx.n, ctx.act)
    assert :ok = Service.take(ctx.h, ctx.n, ctx.act, ctx.me, from_session: next)
    assert %{state: :live, session_key: ^next} = Sunna.binding(ctx.h, ctx.n, ctx.act)
    assert {:ok, %{session_key: ^next}} = register(ctx, lease(ctx, next))
  end

  @tag :legacy
  test "a take leaves a step bound live to another conversation as it is: wrong_session", ctx do
    other = Fixtures.legacy_adapter!(ctx.id, "coder-claude-code", "claude-code", ctx.h, ctx.me)
    :ok = Sunna.queue_hand_off(ctx.h, ctx.n, ctx.act, "letter", ctx.me, session_key: ctx.key)

    # The edge binds nothing over a live binding, and the step's own
    # stream refuses to even when a take carries one.
    assert Bindings.for_take(ctx.h, ctx.n, ctx.act, other, ctx.me) == :none

    assert {:ok, _events} =
             TaskRouter.dispatch_sited(%C.TakeActivity{
               actor: ctx.me,
               at: Clock.now(),
               id: ctx.h,
               task: ctx.n,
               act: ctx.act,
               resident_id: ctx.id,
               runtime: "claude-code",
               session_key: other,
               title: "other",
               letters: []
             })

    key = ctx.key
    assert %{state: :live, session_key: ^key} = Sunna.binding(ctx.h, ctx.n, ctx.act)
    assert refusal(register(ctx, lease(ctx, other))) == "wrong_session"
  end
end
