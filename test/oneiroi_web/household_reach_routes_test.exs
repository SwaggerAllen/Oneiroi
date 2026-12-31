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

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, account.id, andrew)

    Fixtures.agreed!(id, account.id)
    lily = Actor.new(:resident, id)
    {:ok, _} = Seshat.write(id, "design/note.md", "Words.\n", lily)
    {:ok, _} = Seshat.classify(id, "design/note.md", nil, nil, "common", lily)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(account.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok, conn: login(account), id: id, slug: slug, lily: lily}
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

  # 195.9: the picker's follow (client#48) of a journal row, through the
  # route the client calls: the row by its day and number, never another
  # row of that day; a number the day lacks is unresolved, in words.
  test "her witness follows a journal row as the picker does", ctx do
    {:ok, _} = Seshat.journal_add(ctx.id, "2026-12-01", "note", "first row words", ctx.lily)
    {:ok, _} = Seshat.journal_add(ctx.id, "2026-12-01", "note", "second row words", ctx.lily)
    follow = &get(ctx.conn, "/v1/residents/#{ctx.id}/library/follow", %{citation: &1})

    row = "#{ctx.slug}:journal/2026-12-01/2"

    assert %{
             "resolved" => true,
             "label" => "journal/2026-12-01/2",
             "content" => "second row words",
             "opens" => %{"kind" => "journal", "ref" => "2026-12-01/2"}
           } = body = follow.(row) |> json_response(200)

    assert_schema(body, "CitationFollow", OneiroiWeb.ApiSpec.spec())

    assert %{"resolved" => false, "words" => "no journal 2026-12-01/9"} =
             follow.("#{ctx.slug}:journal/2026-12-01/9") |> json_response(200)
  end
end
