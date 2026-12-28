defmodule OneiroiWeb.HouseholdReachRoutesTest do
  @moduledoc """
  The household reach read's route (seshat/household#8): her own
  witness asks; anyone else gets the answer an unknown resident gives,
  and nothing is recorded (screen:next-shell, the picker's example 35).
  The answer is held to `HouseholdReach` (apsu#49).
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Seal
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    {:ok, _} = Seshat.household_name(andrew, "rook-#{System.unique_integer([:positive])}")

    {:ok, id} =
      AgathosDaimon.create(
        "Lily",
        "lily-#{System.unique_integer([:positive])}",
        account.id,
        andrew
      )

    Fixtures.agreed!(id, account.id)
    lily = Actor.new(:resident, id)
    {:ok, _} = Seshat.write(id, "design/note.md", "Words.\n", lily)
    {:ok, _} = Seshat.classify(id, "design/note.md", nil, nil, "common", lily)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(account.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok, conn: login(account), id: id}
  end

  defp ask(conn, id, paths),
    do: post(conn, "/v1/residents/#{id}/household/reach", %{paths: paths})

  test "her witness reads each path's reach, in the shape the client is generated from", ctx do
    body = ctx.conn |> ask(ctx.id, ["design/note.md", "design/none.md"]) |> json_response(200)

    assert %{
             "documents" => [
               %{"path" => "design/note.md", "reach" => "promotable", "commit" => commit},
               %{"path" => "design/none.md", "reach" => "held", "commit" => nil}
             ]
           } = body

    assert commit =~ ~r/^[0-9a-f]{40}$/
    assert_schema(body, "HouseholdReach", OneiroiWeb.ApiSpec.spec())
  end

  # Example 35.
  test "anyone not her witness is answered as for an unknown resident, and nothing is recorded",
       ctx do
    other = login(Fixtures.account!())
    before = Seal.snapshot(ctx.id)

    refused = other |> ask(ctx.id, ["design/note.md"]) |> json_response(404)
    unknown = other |> ask(Ecto.UUID.generate(), ["design/note.md"]) |> json_response(404)

    assert Map.take(refused, ~w(kind meaning remedy site)) ==
             Map.take(unknown, ~w(kind meaning remedy site))

    Seal.assert_unchanged(before, ctx.id)
  end

  test "a malformed ask is refused", ctx do
    assert %{"error" => %{"kind" => "seshat_household_reach_paths"}} =
             ctx.conn |> ask(ctx.id, []) |> json_response(422)
  end
end
