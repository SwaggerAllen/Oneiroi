defmodule Oneiroi.Brain.DevSeedTest do
  @moduledoc """
  `mix oneiroi.dev.seed`'s household runs to its end on a fresh database
  (brain#81). It stopped partway with `seshat_household_not_member` once
  a resident with no agreement in force was held from the house
  (agathos-daimon#51), and nothing ran the seed to notice.
  """
  # Sync: it sends turns and seeds a whole household, like the turn tests.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat

  setup do
    Fake.clear()
    :ok
  end

  test "seeds a fresh database to the end, with a house its residents can read" do
    email = "seed-#{System.unique_integer([:positive])}@example.org"
    assert {:ok, wren_id} = Turn.dev_seed(email, "oneiroi-dev-password")

    wren = Actor.new(:resident, wren_id)
    refute AgathosDaimon.held?(wren_id)
    # Through a real read path: the house's contract, which a held resident is refused.
    assert {:ok, _read} = Seshat.household_read(wren, "CONTRACT.md")

    {members, _slug} = Gaia.household_roster(Gaia.household_of(wren))

    assert ["Fen", "Iris", "Wren"] =
             for(%{kind: "resident", name: n} <- members, do: n) |> Enum.sort()

    for %{kind: "resident", id: id} <- members, do: refute(AgathosDaimon.held?(id))
  end

  test "a second run finds the account and writes nothing" do
    email = "seed-#{System.unique_integer([:positive])}@example.org"
    assert {:ok, _id} = Turn.dev_seed(email, "oneiroi-dev-password")
    assert :exists = Turn.dev_seed(email, "oneiroi-dev-password")
  end
end
