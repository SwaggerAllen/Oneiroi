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

  # ---- verify and rebuild (agathos-daimon#70, #71) ----

  defp lived(_ctx \\ nil) do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    :ok = AgathosDaimon.write_file(resident.id, "SOUL.md", "# Soul\n\nCurious.", %{}, andrew)
    :ok = AgathosDaimon.write_file(resident.id, "GOALS.md", "Andrew.", %{}, andrew)
    %{id: resident.id, uuid: "resident-" <> resident.id, andrew: andrew}
  end

  defp record!(uuid, version, data) do
    :ok =
      Commanded.EventStore.record_snapshot(Oneiroi.Commanded, %SnapshotData{
        source_uuid: uuid,
        source_version: version,
        source_type: Atom.to_string(Resident),
        data: data,
        metadata: %{"snapshot_module_version" => 1}
      })
  end

  defp head(uuid) do
    Oneiroi.Commanded
    |> Commanded.EventStore.stream_forward(uuid, 0, 1_000)
    |> Enum.reduce(0, fn e, _ -> e.stream_version end)
  end

  test "verify folds her whole stream and finds her snapshot the state it folds to, writing nothing" do
    r = lived()
    {:ok, at} = AgathosDaimon.snapshot(r.id)

    assert {:ok, v} = AgathosDaimon.verify_snapshot(r.id)
    assert v.snapshot == %{present: true, version: at, decodes: true, error: nil}
    assert v.head == head(r.uuid)
    assert v.events_folded == v.head
    assert v.matches == true
    assert v.differences == []
    assert is_integer(v.ms)

    # Nothing written: the snapshot is the one taken.
    assert {:ok, %SnapshotData{source_version: ^at}} =
             Commanded.EventStore.read_snapshot(Oneiroi.Commanded, r.uuid)
  end

  test "verify names a field that differs by its shape and size, never its words" do
    r = lived()
    at = head(r.uuid)
    state = state(r.id)

    tampered = %{
      state
      | files: Map.put(state.files, "GOALS.md", "the secret garden words"),
        sequences: Map.put(state.sequences, "extra", 3)
    }

    record!(r.uuid, at, tampered)

    assert {:ok, v} = AgathosDaimon.verify_snapshot(r.id)
    assert v.snapshot.decodes
    assert v.matches == false
    fields = Map.new(v.differences, &{&1.field, &1.detail})
    assert Map.keys(fields) |> Enum.sort() == ["files", "sequences"]
    assert fields["sequences"] == "1 entry rebuilt, 2 entries in snapshot"
    assert fields["files"] =~ ~r/^\d+ entries rebuilt, \d+ entries in snapshot$/
    refute inspect(v) =~ "secret"
    refute inspect(v) =~ "Andrew"
  end

  test "a snapshot that will not decode is named by its field; a rebuild leaves her answering commands" do
    r = lived()
    at = head(r.uuid)

    # The bytes built by hand, as a field `dump/1` never writes: not Base64.
    record!(r.uuid, at, %{"state" => "etf:!!not base64!!"})
    :ok = Aggregate.shutdown(Oneiroi.Commanded, Resident, r.uuid)

    assert {:ok, v} = AgathosDaimon.verify_snapshot(r.id)
    assert v.snapshot.present
    refute v.snapshot.decodes
    assert v.snapshot.version == nil
    assert v.snapshot.error =~ "state"
    assert v.matches == nil
    assert v.differences == []

    assert {:ok, rebuilt} = AgathosDaimon.rebuild_snapshot(r.id)
    assert rebuilt.previous == %{present: true, version: nil, decodes: false}
    assert rebuilt.recorded_version == at
    assert rebuilt.events_folded == at

    assert {:ok, %SnapshotData{source_version: ^at, data: %Resident{}}} =
             Commanded.EventStore.read_snapshot(Oneiroi.Commanded, r.uuid)

    # Her next command starts from the fresh snapshot and is recorded.
    :ok = AgathosDaimon.write_file(r.id, "GOALS.md", "Andrew, after.", %{}, r.andrew)
    assert state(r.id).files["GOALS.md"] == "Andrew, after."

    assert {:ok, %{matches: true}} = AgathosDaimon.verify_snapshot(r.id)
  end

  test "a rebuild stops her running aggregate, so its next command reads the fresh snapshot" do
    r = lived()
    _ = state(r.id)

    [{pid, _}] =
      Registry.lookup(Oneiroi.Commanded.LocalRegistry, {Oneiroi.Commanded, Resident, r.uuid})

    ref = Process.monitor(pid)

    assert {:ok, %{recorded_version: at}} = AgathosDaimon.rebuild_snapshot(r.id)
    assert at == head(r.uuid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000

    :ok = AgathosDaimon.write_file(r.id, "GOALS.md", "Andrew, again.", %{}, r.andrew)
    assert state(r.id).files["GOALS.md"] == "Andrew, again."
  end

  test "neither runs where the aggregate is not snapshotted" do
    r = lived()
    config = Application.get_env(:oneiroi, Oneiroi.Commanded)
    on_exit(fn -> Application.put_env(:oneiroi, Oneiroi.Commanded, config) end)

    Application.put_env(
      :oneiroi,
      Oneiroi.Commanded,
      Keyword.update!(config, :snapshotting, &Map.delete(&1, Resident))
    )

    assert AgathosDaimon.snapshotted() == nil

    assert {:error, %{kind: :agathos_daimon_not_snapshotted}} =
             AgathosDaimon.verify_snapshot(r.id)

    assert {:error, %{kind: :agathos_daimon_not_snapshotted}} =
             AgathosDaimon.rebuild_snapshot(r.id)
  end
end
