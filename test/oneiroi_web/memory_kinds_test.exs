defmodule OneiroiWeb.MemoryKindsTest do
  @moduledoc """
  The record kinds on the memory route (kumbukumbu#127, the witness's
  ruling of 2026-11-30): a tagging may target every taggable kind of the
  kind table, not the three the route once listed; a row another system
  owns is asked of it through the records port, and one that is not
  there is refused by name. Synthetic residents only.
  """
  use OneiroiWeb.ConnCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Actor
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref.Kinds
  alias Oneiroi.Seshat

  setup do
    Sandbox.start_owner!(Oneiroi.Repo, shared: true)
    |> then(&on_exit(fn -> Sandbox.stop_owner(&1) end))

    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    him = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, him)
    :ok = Kumbukumbu.create_tag(resident.id, "kept", him)
    {:ok, witness: witness, id: resident.id, him: him, brain: brain, key: key}
  end

  defp tag(ctx, kind, target),
    do:
      ctx.witness
      |> login()
      |> post("/v1/residents/#{ctx.id}/taggings", %{
        tag: "kept",
        target_kind: kind,
        target_id: target
      })

  test "the route's enum is the kind table's taggable list, all eleven" do
    assert Kinds.taggable() ==
             ~w(bookmark conversation turn position prediction date figure document journal habit seed)

    op = OneiroiWeb.ApiSpec.spec().paths["/v1/residents/{id}/taggings"].post
    schema = op.requestBody.content["application/json"].schema
    assert schema.properties.target_kind.enum == Kinds.taggable()
  end

  test "a position, a journal row and a document are tagged on the route; an absent one is refused by name",
       ctx do
    {:ok, 1} =
      Eunomia.take_position(
        ctx.id,
        "Bread needs time.",
        %{session_key: ctx.key, turn_ref: "t1"},
        ctx.brain
      )

    {:ok, %{day: day, number: n}} =
      Seshat.journal_add(ctx.id, "2026-10-26", "note", "The oven runs hot.", ctx.brain)

    {:ok, _} = Seshat.write(ctx.id, "writing/bread.md", "# Bread\n\nIt needs time.", ctx.brain)

    assert response(tag(ctx, "position", "1"), 201)
    assert response(tag(ctx, "journal", "#{day}/#{n}"), 201)
    assert response(tag(ctx, "journal", day), 201)
    assert response(tag(ctx, "document", "writing/bread.md"), 201)

    assert ~w(document journal journal position) ==
             ctx.id |> Kumbukumbu.tagged("kept") |> Enum.map(& &1.target_kind) |> Enum.sort()

    for {kind, absent} <- [
          {"position", "9"},
          {"journal", "#{day}/9"},
          {"document", "writing/none.md"},
          {"seed", "1"}
        ] do
      %{"error" => error} = json_response(tag(ctx, kind, absent), 422)
      assert error["kind"] == "kumbukumbu_target_invalid", kind
      assert error["site"] == "kumbukumbu_memories_target_record_absent", kind
    end

    # A kind the table does not let a tag reach is still refused by kind.
    %{"error" => error} = json_response(tag(ctx, "letter", "1"), 422)
    assert error["site"] == "kumbukumbu_memories_target_kind_unknown"
  end
end
