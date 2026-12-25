defmodule OneiroiWeb.ToolUseRoutesTest do
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.SimaQian.Household

  @platform "platform_reads_tool_use"
  @witness "witness_reads_tool_use"

  setup do
    Process.put(Gaia.Door, "counts-#{System.unique_integer([:positive])}")
    operator = Fixtures.account!()
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)

    {:ok, _} =
      Oneiroi.Seshat.household_propose_contract(witness, "Our house", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    resident = Fixtures.resident!(account)
    on_exit(fn -> File.rm_rf!(Household.dir(account.id)) end)

    {:ok,
     id: resident.id,
     account: account,
     witness: witness,
     token: token(account),
     op: token(operator)}
  end

  defp token(account) do
    {:ok, token, _} = Gaia.issue_token(account.id, "t", Actor.new(:witness, account.id))
    token
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp report(token, path),
    do: get(as(token), "/v1/" <> path) |> json_response(200) |> Map.fetch!("counts")

  defp agree(ctx, id, terms) do
    {:ok, version} = AgathosDaimon.propose_contract(id, terms, "", "proposal", ctx.witness)
    :ok = AgathosDaimon.agree_contract(id, version, "yes", Actor.new(:resident, id))
  end

  defp turn(id),
    do: %{
      resident_id: id,
      resident: Actor.new(:resident, id),
      model: "model",
      surface_kind: :chat
    }

  defp neither_alone(ctx) do
    {words, _} =
      Tools.execute(
        "contract",
        Jason.encode!(%{action: "safe", key: @platform, note: "move"}),
        turn(ctx.id)
      )

    assert words =~ "requires a version"

    assert %{"error" => %{"kind" => "agathos_daimon_mutual_only"}} =
             post(
               as(ctx.token),
               "/v1/residents/#{ctx.id}/agreement/switches/#{@platform}/safe",
               %{note: "move"}
             )
             |> json_response(422)

    assert [] == AgathosDaimon.contract(ctx.id).overrides
  end

  test "first draft names on, omission later means off, no lone move in any state", ctx do
    neither_alone(ctx)
    refute AgathosDaimon.switch_on?(ctx.id, @platform)

    assert {"Proposed version" <> _, _} =
             Tools.execute("contract", ~s({"action":"propose","note":"start"}), turn(ctx.id))

    assert %{open: %{version: v, terms: %{@platform => true}}} = AgathosDaimon.contract(ctx.id)
    refute AgathosDaimon.switch_on?(ctx.id, @platform)
    :ok = AgathosDaimon.agree_contract(ctx.id, v, "yes", ctx.witness)
    neither_alone(ctx)
    assert AgathosDaimon.switch_on?(ctx.id, @platform)
    agree(ctx, ctx.id, %{})
    refute Map.has_key?(AgathosDaimon.contract(ctx.id).in_force.terms, @platform)
    neither_alone(ctx)
    refute AgathosDaimon.switch_on?(ctx.id, @platform)
  end

  test "a proposer can name off even in the first version", ctx do
    agree(ctx, ctx.id, %{@platform => false})
    assert %{@platform => false} = AgathosDaimon.contract(ctx.id).in_force.terms
    neither_alone(ctx)
    refute AgathosDaimon.switch_on?(ctx.id, @platform)
  end

  test "12, 30, 31: one household member, independent switches, history disappears on the next read",
       ctx do
    path = "residents/#{ctx.id}/tool-use"
    Tools.execute("journal", ~s({"action":"help"}), turn(ctx.id))
    own = eventually(fn -> ToolUse.own(ctx.id, %{}) end)
    assert [_] = own
    assert [] == Brain.tool_use(:platform)
    assert [] == report(ctx.token, "household/tool-use")
    assert get(as(ctx.token), "/v1/" <> path) |> response(403)
    assert get(as(ctx.op), "/v1/" <> path) |> response(404)
    assert get(as(ctx.token), "/v1/ops/tool-use") |> response(403)
    agree(ctx, ctx.id, %{@witness => true, @platform => true})
    expected = Jason.decode!(Jason.encode!(own))
    assert expected == report(ctx.token, path)
    assert expected == report(ctx.token, "household/tool-use")
    assert expected == report(ctx.op, "ops/tool-use")

    {:ok, :moved} =
      AgathosDaimon.move_switch_to_safety(ctx.id, @witness, "pause", turn(ctx.id).resident)

    assert [] == report(ctx.token, "household/tool-use")
    assert get(as(ctx.token), "/v1/" <> path) |> response(403)
    assert expected == report(ctx.op, "ops/tool-use")
    agree(ctx, ctx.id, %{@platform => false})
    assert [] == report(ctx.op, "ops/tool-use")
    assert own == ToolUse.own(ctx.id, %{})
  end

  test "11, 32: two participants, no floor, no identifiers or identity filter", ctx do
    other = Fixtures.resident!(ctx.account)

    for {id, calls} <- [{ctx.id, 2}, {other.id, 3}] do
      agree(ctx, id, %{@platform => true, @witness => id == ctx.id})

      for _ <- 1..calls do
        Tools.execute("letter", ~s({"action":"send"}), %{turn(id) | surface_kind: :runner})
      end

      Tools.execute("seed", ~s({"action":"plant"}), %{turn(id) | surface_kind: :runner})

      assert length(
               eventually(
                 fn -> ToolUse.own(id, %{}) end,
                 &(Enum.sum_by(&1, fn row -> row.calls end) == calls + 1)
               )
             ) == 2
    end

    rows = report(ctx.op, "ops/tool-use?resident_id=#{ctx.id}&household=arbitrary")

    assert [
             %{
               "family" => "letter",
               "action" => "send",
               "kind" => "write",
               "outcome" => "refused",
               "calls" => 5,
               "model" => "model"
             },
             %{"family" => "seed", "calls" => 2}
           ] = rows

    for row <- rows,
        do:
          assert(
            Enum.sort(Map.keys(row)) ==
              ~w(action calls family kind model outcome period turn_kind)
          )

    assert [%{"calls" => 2}, %{"calls" => 1}] = report(ctx.token, "household/tool-use")
  end
end
