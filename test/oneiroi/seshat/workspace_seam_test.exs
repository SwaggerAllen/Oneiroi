defmodule Oneiroi.Seshat.WorkspaceSeamTest do
  @moduledoc """
  seshat#113: the house's code reads its workspace through one struct,
  built from Gaia as the house always was; the household tests, run
  unchanged, are the proof of no change in behaviour. This holds the
  struct's own shape and that no other space is open yet.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Space

  test "the house: its household's repository, members, name, citation prefix and audience" do
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)
    household = Gaia.household_id(account.id)

    assert {:ok, %Space{} = w} = Core.workspace(witness)

    assert %{
             kind: :household,
             id: ^household,
             household_id: ^household,
             repo: {:household, ^household},
             slug: nil,
             cite_prefix: nil,
             audience: %{kind: "household", id: ^household}
           } = w

    assert Workspace.member?(w, witness)
    assert Workspace.runs?(w, :ballots)
    # Single turns are a succession's alone (seshat#121).
    refute Workspace.runs?(w, :direct_turns)
    assert {:ok, ^household} = Core.household(witness)

    :ok = Gaia.name_household(household, "wren-house", witness)

    assert {:ok, %{slug: "wren-house", cite_prefix: "house/wren-house:"}} =
             Core.workspace(witness)
  end

  test "a stranger has no workspace, and no space but the house is open yet" do
    account = Fixtures.account!()
    stranger = Actor.new(:job, "nobody")

    assert {:error, %{kind: :seshat_household_not_member}} = Core.workspace(stranger)

    assert {:error, %{kind: :seshat_household_not_member}} =
             Core.workspace(Actor.new(:witness, account.id), :succession)
  end
end
