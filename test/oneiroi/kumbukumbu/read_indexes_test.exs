defmodule Oneiroi.Kumbukumbu.ReadIndexesTest do
  @moduledoc """
  The conversation tables are indexed by what their reads name, and a
  transcript page counts only its own turns (kumbukumbu#122).
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Store.ContextInjection
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @indexes ~w(
    kumbukumbu_context_injection_turn_index
    kumbukumbu_retrieval_use_feedback_index
    kumbukumbu_message_session_order_index
    kumbukumbu_message_turn_index
    kumbukumbu_message_sent_at_index
  )

  test "the migration built every read index, valid" do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT c.relname FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
        WHERE c.relname = ANY($1) AND i.indisvalid
        """,
        [@indexes]
      )

    assert Enum.sort(List.flatten(rows)) == Enum.sort(@indexes)
  end

  test "drew_on/3 counts the turns asked for alone; drew_on/2 the whole session's" do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    at = DateTime.utc_now()

    row = fn turn, position, label ->
      %{
        resident_id: resident.id,
        account_id: witness.id,
        session_key: "s",
        turn_ref: turn,
        position: position,
        label: label,
        tokens: 1,
        reason: "r",
        at: at
      }
    end

    rows =
      [row.("t1", 0, "pins"), row.("t1", 1, "state"), row.("t1", 2, "context")] ++
        [row.("t2", 0, "pins"), row.("t3", 0, "pins")]

    Scope.resident(resident.id, fn -> Repo.insert_all(ContextInjection, rows) end)
    scope = {:account, witness.id}

    assert %{"t1" => 2, "t3" => 1} == Kumbukumbu.drew_on(scope, "s", ["t1", "t3", "absent"])
    assert %{} == Kumbukumbu.drew_on(scope, "s", [])
    assert %{"t1" => 2, "t2" => 1, "t3" => 1} == Kumbukumbu.drew_on(scope, "s")
  end
end
