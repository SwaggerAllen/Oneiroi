defmodule Oneiroi.Gaia.WorkspaceTest do
  @moduledoc """
  gaia#61 (the witness, 2026-12-01: one repository per succession,
  reusing the household workspace; a succession is not a household row):
  the platform opens a succession's workspace under its household, admits
  and removes its roster, and closes it, archived or removed; each member
  reaches only its own workspaces, and the rows keep the household
  tables' tenancy.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Store
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Export

  setup do
    a = Fixtures.account!()
    b = Fixtures.account!()
    lily = Fixtures.resident!(a)
    judge = Fixtures.resident!(b)
    {:ok, a: a, b: b, lily: lily, judge: judge, household: Gaia.household_id(a.id)}
  end

  defp open!(ctx, attrs \\ %{}) do
    {:ok, id} =
      Gaia.open_workspace(
        Map.merge(
          %{
            kind: "succession",
            household_id: ctx.household,
            resident_id: ctx.lily.id,
            episode: 1,
            dry_run: false
          },
          attrs
        ),
        "the succession opened",
        Actor.platform()
      )

    id
  end

  test "opened, admitted, left and archived: the row, the roster and the state", ctx do
    id = open!(ctx)

    assert %{
             kind: "succession",
             household_id: household,
             resident_id: resident,
             episode: 1,
             dry_run: false,
             state: "open",
             closed_at: nil
           } = Gaia.workspace(id)

    assert household == ctx.household
    assert resident == ctx.lily.id

    p = Actor.platform()
    assert :ok = Gaia.admit(id, {:resident, ctx.lily.id}, "she is its subject", p)
    assert :ok = Gaia.admit(id, {:resident, ctx.judge.id}, "a judge joined", p)
    assert :ok = Gaia.admit(id, {:witness, ctx.a.id}, "her witness", p)
    # Admitting twice is no event.
    assert :ok = Gaia.admit(id, {:witness, ctx.a.id}, "her witness again", p)

    assert [
             %{kind: "resident", id: lily},
             %{kind: "resident", id: judge},
             %{kind: "witness", id: witness}
           ] = Gaia.workspace_members(id)

    assert {lily, judge, witness} == {ctx.lily.id, ctx.judge.id, ctx.a.id}

    assert :ok = Gaia.leave(id, {:resident, ctx.judge.id}, "the judge was removed", p)
    assert Enum.map(Gaia.workspace_members(id), & &1.id) == [ctx.lily.id, ctx.a.id]

    assert :ok = Gaia.close_workspace(id, :archive, "the succession ended", p)
    assert %{state: "archived", closed_at: %DateTime{}} = Gaia.workspace(id)

    # Closed is closed: nothing admitted, no second outcome, the same one no event.
    assert {:error, %Gaia.Error{kind: :gaia_workspace_closed}} =
             Gaia.admit(id, {:resident, ctx.judge.id}, "too late", p)

    assert {:error, %Gaia.Error{kind: :gaia_workspace_closed}} =
             Gaia.close_workspace(id, :remove, "changed my mind", p)

    assert :ok = Gaia.close_workspace(id, :archive, "the succession ended", p)
  end

  test "a dry run's workspace is removed, and its events stay", ctx do
    id = open!(ctx, %{dry_run: true})
    assert %{dry_run: true} = Gaia.workspace(id)
    assert :ok = Gaia.close_workspace(id, :remove, "the dry run ended", Actor.platform())
    assert %{state: "removed"} = Gaia.workspace(id)

    events = Oneiroi.EventStore.stream_forward("workspace-" <> id) |> Enum.to_list()

    assert [Gaia.Events.WorkspaceOpened, Gaia.Events.WorkspaceClosed] ==
             Enum.map(events, & &1.data.__struct__)

    assert Enum.all?(events, &(&1.data.actor && &1.data.at && &1.data.note))
  end

  test "the roster is the platform's to write; every change carries a note; a member is a resident or a witness",
       ctx do
    witness = Actor.new(:witness, ctx.a.id)

    assert {:error, %Gaia.Error{kind: :gaia_workspace_not_platform}} =
             Gaia.open_workspace(
               %{
                 kind: "succession",
                 household_id: ctx.household,
                 resident_id: ctx.lily.id,
                 episode: 1
               },
               "mine",
               witness
             )

    id = open!(ctx)

    assert {:error, %Gaia.Error{kind: :gaia_workspace_not_platform}} =
             Gaia.admit(id, {:witness, ctx.b.id}, "let me in", witness)

    assert {:error, %Gaia.Error{kind: :gaia_workspace_invalid}} =
             Gaia.admit(id, {:witness, ctx.b.id}, " ", Actor.platform())

    assert {:error, %Gaia.Error{kind: :gaia_workspace_invalid}} =
             Gaia.admit(id, {:judge, ctx.b.id}, "a judge", Actor.platform())

    assert {:error, %Gaia.Error{kind: :gaia_workspace_invalid}} =
             Gaia.open_workspace(
               %{
                 kind: "household",
                 household_id: ctx.household,
                 resident_id: ctx.lily.id,
                 episode: 1
               },
               "not a succession",
               Actor.platform()
             )

    assert {:error, %Gaia.Error{kind: :gaia_workspace_invalid}} =
             Gaia.close_workspace(id, :keep, "neither", Actor.platform())

    assert {:error, %Gaia.Error{kind: :gaia_no_such_workspace}} =
             Gaia.admit(Ecto.UUID.generate(), {:witness, ctx.b.id}, "nowhere", Actor.platform())

    assert Gaia.workspace(Ecto.UUID.generate()) == nil
  end

  test "a succession is not a household row: the household's members and the member's household are untouched",
       ctx do
    before = Gaia.household_members(ctx.household)
    id = open!(ctx)
    :ok = Gaia.admit(id, {:resident, ctx.judge.id}, "a judge", Actor.platform())
    :ok = Gaia.admit(id, {:witness, ctx.b.id}, "the judge's witness", Actor.platform())

    assert Gaia.household_members(ctx.household) == before
    assert Gaia.household_id(ctx.b.id) != ctx.household
    assert Gaia.household_of(Actor.new(:resident, ctx.judge.id)) != ctx.household
    assert Scope.platform(fn -> Repo.get(Store.Household, id) end) == nil
  end

  test "each member reaches its own workspaces and nobody else's", ctx do
    one = open!(ctx)
    two = open!(ctx, %{episode: 2})
    p = Actor.platform()
    :ok = Gaia.admit(one, {:resident, ctx.judge.id}, "a judge", p)
    :ok = Gaia.admit(one, {:witness, ctx.a.id}, "her witness", p)
    :ok = Gaia.admit(two, {:witness, ctx.a.id}, "her witness", p)

    assert [one] == Enum.map(Gaia.workspaces_of(Actor.new(:resident, ctx.judge.id)), & &1.id)

    assert Enum.sort([one, two]) ==
             Enum.sort(Enum.map(Gaia.workspaces_of(Actor.new(:witness, ctx.a.id)), & &1.id))

    assert [] == Gaia.workspaces_of(Actor.new(:witness, ctx.b.id))
    assert [] == Gaia.workspaces_of(Actor.new(:resident, ctx.lily.id))
    assert [] == Gaia.workspaces_of(Actor.platform())
  end

  test "the rows keep the household tables' tenancy: platform for the workspace, the member's own for each membership",
       ctx do
    id = open!(ctx)
    p = Actor.platform()
    :ok = Gaia.admit(id, {:resident, ctx.judge.id}, "a judge", p)
    :ok = Gaia.admit(id, {:witness, ctx.a.id}, "her witness", p)

    # A query with no scope raises.
    assert_raise Oneiroi.Repo.UnscopedError, fn -> Repo.all(Store.Workspace) end

    # The workspace row is the platform's alone: a member's own scope sees none.
    assert [] == Scope.account(ctx.a.id, fn -> Repo.all(Store.Workspace) end)
    assert [] == Scope.resident(ctx.judge.id, fn -> Repo.all(Store.Workspace) end)

    # Each membership row is its member's own.
    assert [%{account_id: a}] =
             Scope.account(ctx.a.id, fn -> Repo.all(Store.WorkspaceWitness) end)

    assert a == ctx.a.id
    assert [] == Scope.account(ctx.b.id, fn -> Repo.all(Store.WorkspaceWitness) end)

    assert [%{resident_id: j}] =
             Scope.resident(ctx.judge.id, fn -> Repo.all(Store.WorkspaceResident) end)

    assert j == ctx.judge.id
    assert [] == Scope.resident(ctx.lily.id, fn -> Repo.all(Store.WorkspaceResident) end)

    # A write into another member's row is refused by the policy.
    error =
      assert_raise Postgrex.Error, fn ->
        Scope.resident(ctx.lily.id, fn ->
          Repo.query!(
            "INSERT INTO gaia_workspace_resident (workspace_id, resident_id, joined_at) VALUES ($1, $2, now())",
            [Ecto.UUID.dump!(id), Ecto.UUID.dump!(ctx.judge.id)]
          )
        end)
      end

    assert %Postgrex.Error{postgres: %{code: :insufficient_privilege}} = error
  end

  test "the workspace stream is not exported, with its reason" do
    assert Export.not_exported()["workspace"] =~ "sealed with the succession"
  end
end
