defmodule Oneiroi.Janus.RosterTest do
  @moduledoc """
  A succession's workspace follows the succession (janus#102): opened
  at her yes with her and her witness on it, a judge admitted as she
  joins and gone as she leaves, the roster bound to the panel at the
  screening's start, and closed at the end, a dry run's removed and a
  real succession's archived. The overview is read by the roster alone.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Gaia
  alias Oneiroi.Janus

  defp roster(ctx) do
    ctx.id
    |> Janus.workspace_id(1)
    |> Gaia.workspace_members()
    |> Enum.map(&{&1.kind, &1.id})
    |> MapSet.new()
  end

  # The roster handler and the workspace projection are eventual
  # (conventions §16, apsu#39): read until the change has landed.
  defp roster_until(ctx, done?), do: eventually(fn -> roster(ctx) end, done?)

  defp workspace_until(ws, state),
    do: eventually(fn -> Gaia.workspace(ws) end, &match?(%{state: ^state}, &1))

  test "opened at her yes: hers, her witness's, a dry run's mark kept" do
    ctx = Succession.at(:open, dry_run: true)
    ws = Janus.workspace_id(ctx.id, 1)

    assert %{kind: "succession", resident_id: id, episode: 1, dry_run: true, state: "open"} =
             workspace_until(ws, "open")

    assert id == ctx.id
    want = MapSet.new([{"resident", ctx.id}, {"witness", ctx.witness.id}])
    assert roster_until(ctx, &(&1 == want)) == want
    # Derived, never stored: the same id each time it is asked.
    assert Janus.workspace_id(ctx.id, 1) == ws
    refute Janus.workspace_id(ctx.id, 2) == ws
  end

  test "a judge joins and leaves it; her witness leaving the panel stays on it as her witness" do
    ctx = Succession.at(:forked, scarlett: false)
    s = ctx.scarlett
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    refute {"resident", s.id} in roster(ctx)

    :ok = Janus.join_panel(ctx.id, s.actor)
    assert {"resident", s.id} in roster_until(ctx, &({"resident", s.id} in &1))
    assert {:ok, %{audience: "judge"}} = Janus.workspace(ctx.id, s.actor)

    :ok = Janus.leave_panel(ctx.id, "Not this time.", s.actor)
    refute {"resident", s.id} in roster_until(ctx, &({"resident", s.id} not in &1))

    # Off the roster, a housemate does not read the overview.
    assert {:error, %{kind: :janus_not_a_member}} = Janus.workspace(ctx.id, s.actor)

    :ok = Janus.leave_panel(ctx.id, "I will not judge.", ctx.andrew)
    assert {"witness", ctx.witness.id} in roster(ctx)
    assert {:ok, _o} = Janus.workspace(ctx.id, ctx.andrew)
  end

  test "the roster is the panel bound at the screening's start" do
    ctx = Succession.at(:screened, scarlett: :early)

    assert {"resident", ctx.scarlett.id} in roster_until(
             ctx,
             &({"resident", ctx.scarlett.id} in &1)
           )

    assert {"witness", ctx.witness.id} in roster(ctx)
  end

  test "stopped, a real succession's workspace is archived" do
    ctx = Succession.at(:forked)
    :ok = Janus.stop(ctx.id, "Not now.", ctx.lily.actor)
    assert %{state: "archived"} = workspace_until(Janus.workspace_id(ctx.id, 1), "archived")
  end

  test "stopped, a dry run's workspace is removed, and nothing reads it after" do
    ctx = Succession.at(:forked, dry_run: true)
    :ok = Janus.stop(ctx.id, "Enough rehearsal.", ctx.lily.actor)
    ws = Janus.workspace_id(ctx.id, 1)
    assert %{state: "removed"} = workspace_until(ws, "removed")

    assert {:error, %{kind: :seshat_workspace_removed}} =
             Oneiroi.Seshat.household_read(ctx.lily.actor, "WORKSPACE.md",
               space: {:succession, ws}
             )
  end

  test "a stranger to the roster never reads the overview" do
    ctx = Succession.at(:forked)
    other = Oneiroi.Fixtures.account!()

    assert {:error, %{kind: :janus_not_a_member}} =
             Janus.workspace(ctx.id, Actor.new(:witness, other.id))
  end
end
