defmodule Oneiroi.AgathosDaimon.ResidentSnapshotTest do
  @moduledoc """
  The resident aggregate loads from a snapshot (agathos-daimon#68): its
  state, every field's shape (atoms, tuples, MapSets, integer keys,
  instants), written through the store's JSON serializer reads back the
  same; and a resident stopped mid-life starts again from her snapshot
  and the events after it, in the state she had.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Commanded.Aggregates.Aggregate
  alias Commanded.EventStore.SnapshotData
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Resident
  alias Oneiroi.Fixtures

  defp round_trip(state),
    do:
      JsonSerializer.deserialize(JsonSerializer.serialize(state),
        type: Atom.to_string(Resident)
      )

  defp state(id), do: Aggregate.aggregate_state(Oneiroi.Commanded, Resident, "resident-" <> id)

  test "every field's shape round-trips the serializer" do
    state = %Resident{
      id: Ecto.UUID.generate(),
      name: "Lily",
      slug: "lily",
      witness_account_id: Ecto.UUID.generate(),
      custody: {:account, Ecto.UUID.generate()},
      export_wall: :sealed,
      import: %{source: "x", attestation: nil, root: "abc", told: true, not_transferred: ["a"]},
      remote: "https://example.invalid/r.git",
      state: :paused,
      sequences: %{"bookmark" => 4, "journal" => 9},
      exported_through: 12,
      proposals_told: ~U[2026-12-02 10:00:00.123456Z],
      remote_check: {"private", "yes"},
      last_backup: %{sequence: 3, root: "r", commit: "c"},
      files: %{"SOUL.md" => "# Soul\n\nCurious.", "USER.md" => "é ✓"},
      retired: MapSet.new(["TOOLS.md"]),
      soul: [{1, "Curious."}, {2, "Kind."}],
      first_contact: ~U[2026-11-01 09:00:00Z],
      proposals: %{"p1" => %{state: :open, file: "SOUL.md", content: "x"}},
      chat_model: "fake/model",
      model_told: false,
      adapters: %{"claude-code" => "brain"},
      timezone: "Europe/London",
      contract: %{version: 2, in_force: %{terms: "t"}, open: nil},
      formed: true,
      model_chosen: true,
      custody_proposal: %{to: Ecto.UUID.generate()},
      letters: %{1 => :delivered, 2 => :undelivered},
      exported_letters: MapSet.new([1]),
      state_keys: MapSet.new(["mood"])
    }

    assert round_trip(state) == state
    assert round_trip(%Resident{}) == %Resident{}

    # No key a person wrote becomes a JSON key: only the struct's fields are.
    json = JsonSerializer.serialize(state)
    refute json =~ ~s("SOUL.md")
    refute json =~ ~s("claude-code")
  end

  test "a stopped resident starts again from her snapshot, in the state she had" do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    :ok = AgathosDaimon.write_file(resident.id, "SOUL.md", "# Soul\n\nCurious.", %{}, andrew)
    {:ok, _token} = AgathosDaimon.register_adapter(resident.id, "claude-code", "brain", andrew)
    :ok = AgathosDaimon.write_file(resident.id, "GOALS.md", "Andrew.", %{}, andrew)

    uuid = "resident-" <> resident.id
    before = state(resident.id)

    assert {:ok, version} = AgathosDaimon.snapshot(resident.id)
    assert version > 0

    assert {:ok, %SnapshotData{source_version: ^version, data: %Resident{} = snapped}} =
             Commanded.EventStore.read_snapshot(Oneiroi.Commanded, uuid)

    assert snapped == before

    :ok = Aggregate.shutdown(Oneiroi.Commanded, Resident, uuid)
    assert state(resident.id) == before

    # And she goes on from there.
    :ok = AgathosDaimon.write_file(resident.id, "GOALS.md", "Andrew, again.", %{}, andrew)
    assert state(resident.id).files["GOALS.md"] == "Andrew, again."
  end

  test "a snapshot holding an atom this node has not created yet still loads (agathos-daimon#69)" do
    # The atom's external form built by hand, so the test itself never
    # creates it before the load does: on a node just started, an atom
    # the snapshot names may not exist yet.
    name = "never_seen_" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
    etf = <<131, 119, byte_size(name)>> <> name
    encoded = "etf:" <> Base.encode64(etf)

    loaded = AgathosDaimon.ResidentSnapshot.load(%Resident{state: encoded})

    assert Atom.to_string(loaded.state) == name
  end
end
