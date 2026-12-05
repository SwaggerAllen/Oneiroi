defmodule OneiroiWeb.RecordClassificationProposalTest do
  @moduledoc """
  The witness proposes a classification of one of her records by his
  route (kumbukumbu#135): it classifies nothing, waits on her and is
  listed for him; a domain the agreement does not declare is refused.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    Fixtures.declare_domains!(resident.id, account.id, ~w(recovery))
    andrew = Actor.new(:witness, account.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    turn = %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t-now",
      resident: Actor.new(:resident, resident.id)
    }

    Tools.run("letter_send", Jason.encode!(%{to: "house", text: "To the house."}), turn)
    [letter] = Kumbukumbu.letters(resident.id)

    {:ok, conn: login(account), id: resident.id, number: to_string(letter.number)}
  end

  defp path(id), do: "/v1/residents/#{id}/record-classification-proposals"

  test "he proposes, it waits on her and is listed, and nothing is classified", ctx do
    assert %{"domain" => "recovery", "kind" => "letter"} =
             ctx.conn
             |> post(path(ctx.id), %{
               kind: "letter",
               record_id: ctx.number,
               domain: "recovery",
               note: "the meeting"
             })
             |> json_response(200)

    assert [%{"kind" => "letter", "id" => id, "domain" => "recovery", "note" => "the meeting"}] =
             ctx.conn |> get(path(ctx.id)) |> json_response(200)

    assert id == ctx.number
    assert Kumbukumbu.classified_labels(ctx.id, "letter", [ctx.number]) == %{}
  end

  test "a domain the agreement does not declare is refused", ctx do
    assert %{"error" => %{"kind" => "kumbukumbu_domain_undeclared"}} =
             ctx.conn
             |> post(path(ctx.id), %{kind: "letter", record_id: ctx.number, domain: "poetry"})
             |> json_response(422)
  end
end
