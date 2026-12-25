defmodule Oneiroi.SimaQian.FixtureTest do
  @moduledoc """
  The checked-in log, `test/fixtures/sima_qian/records/events/*.jsonl`, is a
  resident's export frozen at the event shapes of the day it was written.
  It replays through the rebuild into today's store and re-exports line
  for line, which is the upcaster guard conventions §6 asks for: a shape
  change is a new version with an upcaster, and this is the test that
  fails when the upcaster is missing.

  Six of the eleven resident events are in it (`ResidentCreated`,
  `IdMinted`, `RecordsRemoteSet`, `RootMismatchDetected`, `Imported`,
  `CustodyTransferred`): the ones a witness and the nightly jobs reach
  through the exports today. `ResidentPaused`, `ResidentWoken` and
  `ExportWallSet` have no command edge yet, and `ExportWritten` and
  `BackupCommitted` are `export: false` by design.

  Beside them, events frozen at an older version than today's, so the
  replay goes through their upcasters: a `SceneWritten` of version 1,
  from before a scene named its people (seshat#57), and a portrait's
  `SeedGraduated` of version 1, from before a portrait named its door
  (ethos#24), after the `SeedPlanted` it closes, itself of version 1,
  from before a seed kept its origin turn (ethos#25). Each re-exports at
  today's version with the upcaster's value, which `@upcast` states;
  every other line re-exports byte for byte.

  Last, the retired work queue's item events (sunna#102), on her `work`
  stream: an item added by each party, ordered, moved, held, the line
  armed, a run started, wrapped and ended, the loop rested and the line
  disarmed. Nothing records them any more; old streams still hold them,
  and they still replay and re-export as written, nothing parked, and the
  work aggregate passes them through (sunna#122).
  """
  use Oneiroi.DataCase, async: false

  alias Commanded.Aggregates.Aggregate
  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.Sunna.Work.Line

  @fixture Path.expand("../../fixtures/sima_qian", __DIR__)

  # A line frozen at an older version: its type and version, and the
  # version and data fields the replay re-exports it with.
  @upcast %{
    {"Oneiroi.Seshat.Events.SceneWritten", 1} => {2, %{"people" => []}},
    {"Oneiroi.Ethos.Events.SeedGraduated", 1} => {2, %{"door" => "days"}},
    {"Oneiroi.Ethos.Events.SeedPlanted", 1} => {2, %{"origin" => nil}}
  }

  defp declared do
    for system <- Oneiroi.Boot.components(),
        Code.ensure_loaded?(system),
        function_exported?(system, :events, 0),
        pair <- system.events(),
        into: %{},
        do: pair
  end

  # The line as today's export writes it: unchanged, or for an upcast
  # one the decoded line at its new version with the upcaster's fields.
  defp today(line) do
    decoded = Jason.decode!(line)

    case @upcast[{decoded["type"], decoded["version"]}] do
      nil ->
        line

      {version, fields} ->
        %{decoded | "version" => version, "data" => Map.merge(decoded["data"], fields)}
    end
  end

  defp fixture_lines do
    [@fixture, "records", "events", "*.jsonl"]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.flat_map(fn path -> path |> File.read!() |> String.split("\n", trim: true) end)
  end

  test "every line names a declared event at a version the store still reads" do
    declared = declared()
    lines = fixture_lines()

    assert Enum.any?(lines, &Map.has_key?(@upcast, type_version(&1))),
           "the fixture carries no line at an older version, so no upcaster is replayed"

    for line <- lines, decoded = Jason.decode!(line) do
      module = String.to_existing_atom("Elixir." <> decoded["type"])
      assert Map.has_key?(declared, module), "#{decoded["type"]} is in no system's events/0"
      assert module.__version__() == declared[module]

      assert module.__version__() == decoded["version"] or
               Upcaster.impl_for(struct(module)) != Upcaster.Any,
             "#{decoded["type"]} v#{decoded["version"]} in the fixture, v#{module.__version__()} now, and no upcaster"

      if decoded["version"] != module.__version__() do
        now = module.__version__()

        assert {^now, _fields} = @upcast[{decoded["type"], decoded["version"]}],
               "#{decoded["type"]} v#{decoded["version"]} is upcast with no line in @upcast saying to what"
      end
    end
  end

  defp type_version(line) do
    decoded = Jason.decode!(line)
    {decoded["type"], decoded["version"]}
  end

  test "the fixture replays into today's store and re-exports line for line" do
    repo = Path.join(System.tmp_dir!(), "oneiroi-fixture-#{System.unique_integer([:positive])}")

    out =
      Path.join(System.tmp_dir!(), "oneiroi-fixture-out-#{System.unique_integer([:positive])}")

    File.mkdir_p!(repo)
    File.cp_r!(Path.join(@fixture, "records"), Path.join(repo, "records"))
    Fixtures.git!(repo, ["init", "-q", "-b", "main"])
    Fixtures.git!(repo, ["add", "-A"])
    Fixtures.git!(repo, ["commit", "-q", "-m", "the fixture, with no trailers"])

    # The fixture's own instants run into 2026-10-27; the clock must be past
    # them before the import, or the watermark holds the lines back and the
    # import's own events land on an earlier day than the lines they follow.
    Clock.Fake.advance(3 * 86_400)

    # Every line folds: a projector that cannot fold one parks it and
    # says so, and none may (the retired work items' folds among them).
    test_pid = self()
    handler = "fixture-parked-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:oneiroi, :projection, :parked],
      fn _event, _measure, facts, _config -> send(test_pid, {:parked, facts}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    b = Fixtures.account!()
    importer = Actor.new(:witness, b.id)

    assert {:ok, %{id: id, attestation: :none, events: 22}} =
             Oneiroi.SimaQian.rebuild(repo, b.id, importer)

    on_exit(fn -> Enum.each([repo, out, Backup.dir(id)], &File.rm_rf!/1) end)

    Clock.Fake.advance(120)
    assert {:ok, %{through: 10}} = Export.write(id, out)

    exported =
      [out, "records", "events", "*.jsonl"]
      |> Path.join()
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.flat_map(fn path -> path |> File.read!() |> String.split("\n", trim: true) end)
      |> Enum.sort_by(&Jason.decode!(&1)["sequence"])

    fixture = fixture_lines()
    replayed = Enum.take(exported, length(fixture))
    assert length(replayed) == length(fixture)

    for {got, line} <- Enum.zip(replayed, fixture) do
      case today(line) do
        ^line -> assert got == line
        upcast -> assert Jason.decode!(got) == upcast
      end
    end

    assert [imported, _custody] =
             exported |> Enum.drop(length(fixture)) |> Enum.map(&Jason.decode!/1)

    refute_received {:parked, _facts}

    # Her work stream folds too: the retired items pass through (sunna#122),
    # and the rest after them is what the line holds.
    assert %Line{rested: "holding: item 2 waits on the witness", runs: runs} =
             Aggregate.aggregate_state(Oneiroi.Commanded, Line, "work-" <> id)

    assert runs == %{}

    assert imported["data"]["attestation"] == "none"
    assert imported["data"]["source"] == repo
  end
end
