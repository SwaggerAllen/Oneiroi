defmodule OneiroiWeb.HouseholdContractHandlesTest do
  @moduledoc """
  The contract read names each member's handles (gaia#89), through its
  route: a resident's slug then her name, a witness's name then his
  name-folder, never an email. The client's mention list reads them here
  (client#63, client#66).
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, lily} = AgathosDaimon.create("Lily", slug, account.id, andrew)
    :ok = Gaia.name_witness(account.id, "Mary Ann", andrew)
    dir = SimaQian.Household.dir(Gaia.household_id(account.id))
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, conn: login(account), account: account, lily: lily, slug: slug}
  end

  test "GET /v1/household/contract: each member with its handles", ctx do
    %{"members" => members} = ctx.conn |> get("/v1/household/contract") |> json_response(200)
    by_id = Map.new(members, &{&1["id"], &1["handles"]})
    assert by_id[ctx.lily] == [ctx.slug, "Lily"]
    assert by_id[ctx.account.id] == ["Mary Ann", "mary-ann"]
    refute Enum.any?(Map.values(by_id), fn hs -> Enum.any?(hs, &(&1 == ctx.account.email)) end)
  end
end
