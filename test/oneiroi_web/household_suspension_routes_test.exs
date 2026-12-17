defmodule OneiroiWeb.HouseholdSuspensionRoutesTest do
  @moduledoc "Her witness clears a resident's suspension from the house's rounds (gaia#78, seshat#167); the pushes carry `wakes_failing`."
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    {:ok, id} =
      AgathosDaimon.create(
        "Lily",
        "lily-#{System.unique_integer([:positive])}",
        account.id,
        andrew
      )

    Fixtures.agreed!(id, account.id)
    household = Gaia.household_id(account.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(household)) end)
    {:ok, conn: login(account), household: household, lily: id}
  end

  test "a witness switches the wakes_failing push; clearing a resident not suspended is refused by name",
       ctx do
    assert %{"pushes" => %{"wakes_failing" => true}} =
             ctx.conn |> get("/v1/household/pushes") |> json_response(200)

    assert %{"pushes" => %{"wakes_failing" => false}} =
             ctx.conn
             |> put("/v1/household/pushes", %{kind: "wakes_failing", on: false})
             |> json_response(200)

    assert %{"error" => %{"kind" => "gaia_rounds_not_suspended"}} =
             ctx.conn
             |> delete("/v1/household/rounds/suspensions/#{ctx.lily}")
             |> json_response(422)
  end

  test "her witness clears her suspension: she is out of the list after", ctx do
    failed = %{"stage" => "undelivered", "kind" => "k", "reason" => "the wake did not start: k"}

    for n <- 1..2 do
      thread = "threads/t#{n}"

      {:ok, [_ | _] = events} =
        Gaia.start_rounds(ctx.household, thread, [ctx.lily], nil, 300, nil, Actor.platform())

      %{turn_id: turn_id} = Enum.find(events, &match?(%Gaia.Events.RoundTurnIssued{}, &1))

      {:ok, _} =
        Gaia.end_round_turn(ctx.household, turn_id, "wake_failed", Actor.platform(), failed)
    end

    assert %{"round_suspended" => [%{"clearable" => true}]} =
             ctx.conn |> get("/v1/household/turns") |> json_response(200)

    assert %{"round_suspended" => []} =
             ctx.conn
             |> delete("/v1/household/rounds/suspensions/#{ctx.lily}")
             |> json_response(200)
  end
end
