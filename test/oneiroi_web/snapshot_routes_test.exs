defmodule OneiroiWeb.SnapshotRoutesTest do
  @moduledoc """
  apsu#52 (agathos-daimon#70, #71; the witness, 2026-12-03: "a button I
  can hit per resident from the operator UI. Verify mode would be nice as
  well"): the operator verifies a resident's snapshot and rebuilds it;
  the rebuild leaves an ops line, facts and never content. Nobody else
  reaches either, and each refusal is its own check.
  """
  # Sync: reads and writes the event store's snapshots across streams, one log for every test, never rolled back.
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    founder = Fixtures.account!()
    assert Oneiroi.Gaia.operator?(founder.id)
    other = Fixtures.account!()
    resident = Fixtures.resident!(other)
    witness = Actor.new(:witness, other.id)
    :ok = AgathosDaimon.write_file(resident.id, "GOALS.md", "Words of hers.", %{}, witness)

    {:ok, op_token, _} =
      Oneiroi.Gaia.issue_token(founder.id, "t", Actor.new(:witness, founder.id))

    {:ok, w_token, _} = Oneiroi.Gaia.issue_token(other.id, "t", witness)
    {:ok, op: op_token, op_id: founder.id, witness: w_token, id: resident.id}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  test "the operator verifies a resident's snapshot: it decodes and matches, nothing of hers shown",
       ctx do
    {:ok, at} = AgathosDaimon.snapshot(ctx.id)

    body =
      ctx.op |> as() |> post("/v1/ops/residents/#{ctx.id}/snapshot/verify") |> json_response(200)

    assert %{
             "resident_id" => id,
             "snapshot" => %{"present" => true, "version" => ^at, "decodes" => true},
             "head" => head,
             "events_folded" => head,
             "ms" => ms,
             "matches" => true,
             "differences" => []
           } = body

    assert id == ctx.id
    assert is_integer(ms)
    assert_schema(body, "SnapshotVerify", OneiroiWeb.ApiSpec.spec())
    refute Jason.encode!(body) =~ "Words of hers"
  end

  test "the operator rebuilds it; an ops line records who, whom and the versions", ctx do
    body =
      ctx.op |> as() |> post("/v1/ops/residents/#{ctx.id}/snapshot/rebuild") |> json_response(200)

    assert %{
             "resident_id" => _,
             "previous" => %{"present" => _, "decodes" => _},
             "recorded_version" => v,
             "events_folded" => v,
             "ms" => _
           } = body

    assert is_integer(v) and v > 0
    assert_schema(body, "SnapshotRebuild", OneiroiWeb.ApiSpec.spec())

    assert [%{action: "snapshot_rebuilt", by: by, facts: facts}] =
             Oneiroi.Apsu.ops_actions(ctx.id)

    assert by == ctx.op_id
    assert facts["recorded_version"] == v
    refute Jason.encode!(facts) =~ "Words of hers"
  end

  test "each refusal names its check: not an operator, no such resident", ctx do
    for path <- ["verify", "rebuild"] do
      assert %{"error" => %{"kind" => "ops_not_operator"}} =
               ctx.witness
               |> as()
               |> post("/v1/ops/residents/#{ctx.id}/snapshot/#{path}")
               |> json_response(403)

      assert %{"error" => %{"kind" => "ops_no_such_resident"}} =
               ctx.op
               |> as()
               |> post("/v1/ops/residents/#{Ecto.UUID.generate()}/snapshot/#{path}")
               |> json_response(404)
    end

    assert [] = Oneiroi.Apsu.ops_actions(ctx.id)
  end

  test "not snapshotted is its own refusal", ctx do
    config = Application.get_env(:oneiroi, Oneiroi.Commanded)
    on_exit(fn -> Application.put_env(:oneiroi, Oneiroi.Commanded, config) end)

    Application.put_env(
      :oneiroi,
      Oneiroi.Commanded,
      Keyword.update!(config, :snapshotting, &Map.delete(&1, Oneiroi.AgathosDaimon.Resident))
    )

    assert %{"error" => %{"kind" => "ops_snapshot_not_snapshotted"}} =
             ctx.op
             |> as()
             |> post("/v1/ops/residents/#{ctx.id}/snapshot/verify")
             |> json_response(422)
  end

  # apsu#53 (Andrew: "we'll need something platform wide"): every
  # household's residents, names only, the operator's alone.
  test "the operator lists every household's residents, by household then name; nobody else",
       ctx do
    one = Succession.house()
    two = Succession.house()

    body = ctx.op |> as() |> get("/v1/ops/residents") |> json_response(200)
    assert_schema(body, "OpsResidents", OneiroiWeb.ApiSpec.spec())
    %{"residents" => rows} = body
    by_id = Map.new(rows, &{&1["id"], &1})

    households = Oneiroi.Gaia.resident_households()

    for house <- [one, two], r <- [house.lily, house.scarlett] do
      assert %{"name" => name, "witness" => witness, "snapshotted" => true} = by_id[r.id]
      assert name in ["Lily", "Scarlett"]
      assert is_binary(witness)
      assert Map.has_key?(households, r.id)
      assert by_id[r.id]["household"] == households[r.id]
    end

    # The resident with no household is listed too, her household null.
    assert %{"household" => nil, "name" => _} = by_id[ctx.id]

    keys = Enum.map(rows, &{is_nil(&1["household"]), &1["household"], &1["name"], &1["id"]})
    assert keys == Enum.sort(keys)

    # Names only: nothing a resident wrote.
    refute Jason.encode!(body) =~ "Words of hers"

    assert %{"error" => %{"kind" => "ops_not_operator"}} =
             ctx.witness |> as() |> get("/v1/ops/residents") |> json_response(403)
  end
end
