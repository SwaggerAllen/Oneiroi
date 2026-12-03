defmodule OneiroiWeb.HouseholdFilesRoutesTest do
  @moduledoc "The household's repository as the Records view lists it (seshat#76), in the library's shape: held to `LibraryIndex` (apsu#49)."
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    household = Gaia.household_id(account.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(household)) end)
    {:ok, conn: login(account)}
  end

  test "the house's files read in the library's shape", ctx do
    assert %{"kinds" => kinds, "documents" => docs, "unadopted" => []} =
             files = ctx.conn |> get("/v1/household/files") |> json_response(200)

    assert Enum.any?(docs, &(&1["path"] == "CONTRACT.md"))
    assert Enum.any?(kinds, &(&1["kind"] == "house"))
    assert_schema(files, "LibraryIndex", OneiroiWeb.ApiSpec.spec())
  end
end
