defmodule Oneiroi.Brain.SurfaceKindTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  test "opening names normalize without inferring a kind from purpose or mode" do
    assert SurfaceKind.normalize("rounds") == :rounds
    assert SurfaceKind.normalize(:letters) == :letters
    assert SurfaceKind.normalize("round") == :unclassified
    assert SurfaceKind.normalize(nil) == :unclassified
    assert SurfaceKind.conversation("main") == :chat
    assert SurfaceKind.conversation("triage") == :triage
    assert SurfaceKind.conversation("other") == :unclassified
  end

  test "captured kinds and failed kinds are available from their records" do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:resident, resident.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, Actor.new(:witness, witness.id))
    ref = Kumbukumbu.turn_ref()
    at = DateTime.utc_now()

    assert {:ok, %{kind: "letters", additions: ["letter"], opened_at: %DateTime{} = opened_at}} =
             Kumbukumbu.open_turn_surface(resident.id, key, ref, "letters", ["letter"], actor)

    assert {:ok, %{kind: "letters", additions: ["letter"], opened_at: ^opened_at}} =
             Kumbukumbu.open_turn_surface(resident.id, key, ref, "chat", [], actor)

    assert :ok =
             Kumbukumbu.capture(
               resident.id,
               key,
               ref,
               at,
               [%{role: :assistant, content: "Done", sent_at: at, actor: actor}],
               actor,
               surface_kind: "letters"
             )

    assert [%{surface_kind: "letters"}] = Kumbukumbu.turn_messages(resident.id, ref)

    assert :ok =
             Kumbukumbu.fail_capture(resident.id, key, ref, "fixture failure", actor,
               surface_kind: "letters"
             )

    assert %{surface_kind: "letters"} = Kumbukumbu.failure(resident.id, ref)
  end
end
