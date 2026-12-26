defmodule OneiroiWeb.LetterRoutesTest do
  @moduledoc """
  apsu#54, kumbukumbu#130 (2026-12-04: Lily's cutover left her letter
  rows #2327 to #2390 with no event behind them, where her next letter
  would be numbered): the operator verifies a resident's house letters
  against her memory stream, writing nothing, and rebuilds them from it
  by the projector's own steps; the rebuild leaves an ops line, numbers
  and never words. Nobody else reaches either.
  """
  # Sync: reads her memory stream and the log, one for every test, never rolled back.
  use OneiroiWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    founder = Fixtures.account!()
    assert Oneiroi.Gaia.operator?(founder.id)
    other = Fixtures.account!()
    resident = Fixtures.resident!(other)
    witness = Actor.new(:witness, other.id)
    {:ok, chat} = Kumbukumbu.main_session(resident.id, other.id, witness)

    {:ok, op_token, _} =
      Oneiroi.Gaia.issue_token(founder.id, "t", Actor.new(:witness, founder.id))

    {:ok, w_token, _} = Oneiroi.Gaia.issue_token(other.id, "t", witness)

    {:ok,
     op: op_token,
     op_id: founder.id,
     witness: w_token,
     actor: witness,
     id: resident.id,
     chat: chat}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp send_letter(ctx, text) do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.id, nil, %{to: "Oneiroi chat", text: text}, ctx.actor)

    n
  end

  defp rows(id),
    do: Enum.map(Kumbukumbu.letters(id), &{&1.number, &1.text, &1.read_by})

  defp stale!(id, numbers) do
    Scope.platform(fn ->
      Repo.insert_all(
        HouseLetter,
        for n <- numbers do
          %{
            resident_id: id,
            number: n,
            from_name: "witness",
            to_name: "Oneiroi chat",
            text: "A letter her stream never held.",
            sent_at: Clock.now()
          }
        end
      )
    end)
  end

  test "verify names what a fold of her stream would change and writes nothing; rebuild makes her rows her stream's",
       ctx do
    assert send_letter(ctx, "The first.") == 1
    assert send_letter(ctx, "The second.") == 2
    assert send_letter(ctx, "The third.") == 3
    # The chat reads them: a read on her stream, its name on each row.
    :ok = Kumbukumbu.read_letters(ctx.id, ctx.chat, [1, 2, 3], ctx.actor)
    folded = rows(ctx.id)
    assert [{1, "The first.", ["Oneiroi chat"]}, _, _] = folded

    # What the cutover left in production: rows past her stream. And a row
    # gone, and a row whose reads were lost, so each kind is named.
    stale!(ctx.id, [4, 5, 6])

    Scope.platform(fn ->
      Repo.delete_all(from(l in HouseLetter, where: l.resident_id == ^ctx.id and l.number == 2))

      Repo.update_all(
        from(l in HouseLetter, where: l.resident_id == ^ctx.id and l.number == 1),
        set: [read_by: []]
      )
    end)

    broken = rows(ctx.id)

    body =
      ctx.op |> as() |> post("/v1/ops/residents/#{ctx.id}/letters/verify") |> json_response(200)

    assert_schema(body, "LetterRepair", OneiroiWeb.ApiSpec.spec())

    assert %{
             "mode" => "verify",
             "letters" => 3,
             "reads" => 1,
             "left_to_projector" => 0,
             "rows_before" => 5,
             "rows_after" => 3,
             "stale" => [4, 5, 6],
             "missing" => [2],
             "differing" => [1],
             "matches" => false
           } = body

    # Nothing written, nothing recorded, and never a letter's words.
    assert rows(ctx.id) == broken
    assert [] = Oneiroi.Apsu.ops_actions(ctx.id)
    refute Jason.encode!(body) =~ "first"

    body =
      ctx.op |> as() |> post("/v1/ops/residents/#{ctx.id}/letters/rebuild") |> json_response(200)

    assert_schema(body, "LetterRepair", OneiroiWeb.ApiSpec.spec())

    assert %{"mode" => "rebuild", "stale" => [4, 5, 6], "missing" => [2], "differing" => [1]} =
             body

    # Her rows are what the projector folded from her stream, reads and all.
    assert rows(ctx.id) == folded

    assert [%{action: "letters_rebuilt", by: by, facts: facts}] =
             Oneiroi.Apsu.ops_actions(ctx.id)

    assert by == ctx.op_id
    assert facts["stale"] == [4, 5, 6] and facts["rows_after"] == 3
    refute Jason.encode!(facts) =~ "first"

    # Her next letter is the stream's next number, and it projects.
    assert send_letter(ctx, "The fourth.") == 4
    assert {4, "The fourth.", []} = List.last(rows(ctx.id))

    assert %{"matches" => true, "rows_before" => 4} =
             ctx.op
             |> as()
             |> post("/v1/ops/residents/#{ctx.id}/letters/verify")
             |> json_response(200)
  end

  # The projector's own subscription can never fold an event twice: what
  # it has not folded yet is left to it, so a read it folds after the
  # rebuild appends its name once.
  test "an event past the projector's last is left to the projector", ctx do
    assert send_letter(ctx, "The first.") == 1
    :ok = Kumbukumbu.read_letters(ctx.id, ctx.chat, [1], ctx.actor)
    {:ok, [last]} = Oneiroi.EventStore.read_all_streams_backward(-1, 1)
    assert last.stream_uuid == "memory-" <> ctx.id

    # As though the projector had not yet folded the read.
    Scope.platform(fn ->
      Repo.update_all(
        from(p in "projection_versions", where: p.projection_name == "kumbukumbu_memory"),
        set: [last_seen_event_number: last.event_number - 1]
      )
    end)

    assert {:ok, %{letters: 1, reads: 0, left_to_projector: 1, differing: [1]}} =
             Kumbukumbu.verify_letters(ctx.id)
  end

  test "each refusal names its check: not an operator, no such resident", ctx do
    for path <- ["verify", "rebuild"] do
      assert %{"error" => %{"kind" => "ops_not_operator"}} =
               ctx.witness
               |> as()
               |> post("/v1/ops/residents/#{ctx.id}/letters/#{path}")
               |> json_response(403)

      assert %{"error" => %{"kind" => "ops_no_such_resident"}} =
               ctx.op
               |> as()
               |> post("/v1/ops/residents/#{Ecto.UUID.generate()}/letters/#{path}")
               |> json_response(404)
    end

    assert [] = Oneiroi.Apsu.ops_actions(ctx.id)
  end
end
