defmodule Oneiroi.SimaQian.ExportTest do
  @moduledoc "An unchanged store exports identical bytes; the resident's id never appears (plan P0.7)."
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Export

  @keys ["sequence", "stream", "type", "version", "at", "actor", "data"]

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    actor = Actor.new(:witness, a.id)
    {:ok, 1} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    {:ok, 2} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    dir = Path.join(System.tmp_dir!(), "oneiroi-export-#{System.unique_integer([:positive])}")
    working = Backup.dir(r.id)

    on_exit(fn ->
      File.rm_rf!(dir)
      File.rm_rf!(working)
    end)

    {:ok, r: r, a: a, actor: actor, dir: dir}
  end

  defp lines(dir, day \\ "2026-10-26") do
    dir
    |> Path.join("records/events/#{day}.jsonl")
    |> File.read!()
    |> String.split("\n", trim: true)
  end

  test "the identity files land at the repository root as last written", %{
    r: r,
    actor: actor,
    dir: dir
  } do
    :ok =
      Oneiroi.AgathosDaimon.write_file(r.id, "SOUL.md", "# Soul\n", %{origin: "authored"}, actor)

    :ok =
      Oneiroi.AgathosDaimon.write_file(r.id, "GOALS.md", "# You\n", %{origin: "uploaded"}, actor)

    :ok =
      Oneiroi.AgathosDaimon.write_file(
        r.id,
        "SOUL.md",
        "# Soul\n\nRevised.\n",
        %{origin: "authored"},
        actor
      )

    Clock.Fake.advance(120)

    assert {:ok,
            %{
              files: [
                "GOALS.md",
                "SOUL.md",
                "records/README.md" | _
              ]
            }} =
             Export.write(r.id, dir)

    # The soul lands rendered with its line markers (agathos-daimon#27).
    assert File.read!(Path.join(dir, "SOUL.md")) == "# Soul\n\n[soul/1] Revised.\n"
    assert File.read!(Path.join(dir, "GOALS.md")) == "# You\n"
  end

  test "identical bytes twice, keys in order, lines numbered from 1, the id as $self", %{
    r: r,
    dir: dir
  } do
    Clock.Fake.advance(120)

    assert {:ok,
            %{
              through: 3,
              files: [
                "records/README.md",
                "records/citations.json",
                "records/events/2026-10-26.jsonl"
              ]
            }} =
             Export.write(r.id, dir)

    first = File.read!(Path.join(dir, "records/events/2026-10-26.jsonl"))
    assert {:ok, _} = Export.write(r.id, dir)
    assert File.read!(Path.join(dir, "records/events/2026-10-26.jsonl")) == first

    lines = lines(dir)
    assert length(lines) == 3
    refute first =~ r.id
    assert first =~ "$self"

    for {line, n} <- Enum.with_index(lines, 1) do
      decoded = Jason.decode!(line, objects: :ordered_objects)
      assert Enum.map(decoded.values, &elem(&1, 0)) == @keys
      assert decoded["sequence"] == n
      assert decoded["stream"] == "resident"
      assert decoded["version"] == 1
      assert decoded["actor"]["kind"] in ["platform", "witness"]
    end

    assert [created, minted, _] = Enum.map(lines, &Jason.decode!/1)
    assert created["type"] == "Oneiroi.AgathosDaimon.Events.ResidentCreated"
    assert created["data"]["id"] == "$self"
    assert created["data"]["slug"] == r.slug
    assert minted["data"] == %{"id" => "$self", "kind" => "bookmark", "number" => 1}
  end

  test "the watermark holds back what may still be being written", %{r: r, dir: dir} do
    assert {:ok, %{through: 0, files: ["records/README.md", "records/citations.json"]}} =
             Export.write(r.id, dir)

    refute File.exists?(Path.join(dir, "records/events/2026-10-26.jsonl"))
    Clock.Fake.advance(61)
    assert {:ok, %{through: 3}} = Export.write(r.id, dir)
  end

  test "days split by the event's own instant", %{r: r, dir: dir, actor: actor} do
    Clock.Fake.advance(86_400)
    {:ok, 3} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    Clock.Fake.advance(120)

    assert {:ok,
            %{through: 4, files: ["records/README.md", "records/citations.json", first, second]}} =
             Export.write(r.id, dir)

    assert first == "records/events/2026-10-26.jsonl"
    assert second == "records/events/2026-10-27.jsonl"
    assert length(lines(dir, "2026-10-26")) == 3
    assert [line] = lines(dir, "2026-10-27")
    assert Jason.decode!(line)["sequence"] == 4
  end

  test "a stream whose days interleave in its versions is read back a day at a time (sima-qian#54)",
       %{r: r, a: a, dir: dir, actor: actor} do
    brain = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(r.id, a.id, actor)
    now = Clock.now()
    before = DateTime.add(now, -86_400)

    # As an import writes them: an old turn appended between two of today's.
    for {ref, at} <- [{"t-1", now}, {"t-old", before}, {"t-2", now}] do
      Clock.Fake.put(at)

      :ok =
        Oneiroi.Kumbukumbu.capture(
          r.id,
          key,
          ref,
          at,
          [%{role: :user, content: "words of " <> ref, sent_at: at, actor: actor}],
          brain
        )
    end

    Clock.Fake.put(DateTime.add(now, 120))
    assert {:ok, %{files: files}} = Export.write(r.id, dir)
    today = Date.to_iso8601(DateTime.to_date(now))
    yesterday = Date.to_iso8601(DateTime.to_date(before))
    assert "records/events/#{yesterday}.jsonl" in files

    turns = fn day ->
      for l <- lines(dir, day),
          d = Jason.decode!(l),
          d["type"] == "Oneiroi.Kumbukumbu.Events.TurnCaptured",
          do: {d["sequence"], d["data"]["turn_ref"]}
    end

    assert [{old_seq, "t-old"}] = turns.(yesterday)
    assert [{first, "t-1"}, {second, "t-2"}] = turns.(today)
    assert first < old_seq and old_seq < second

    read = &File.read!(Path.join(dir, "records/conversations/#{&1}.md"))
    assert read.(yesterday) =~ "words of t-old"
    refute read.(yesterday) =~ "words of t-1"
    assert read.(today) =~ "words of t-2"
  end

  test "a redacted field is written as null and its plaintext is nowhere", %{
    r: r,
    dir: dir,
    actor: actor
  } do
    :ok =
      Oneiroi.SimaQian.set_remote(r.id, "https://example.invalid/lily.git", "ghp_secret", actor)

    Clock.Fake.advance(120)
    assert {:ok, %{through: 4}} = Export.write(r.id, dir)
    body = File.read!(Path.join(dir, "records/events/2026-10-26.jsonl"))
    refute body =~ "ghp_secret"
    assert [_, _, _, remote] = Enum.map(lines(dir), &Jason.decode!/1)
    assert remote["type"] == "Oneiroi.AgathosDaimon.Events.RecordsRemoteSet"
    assert remote["data"]["url"] == "https://example.invalid/lily.git"
    assert remote["data"]["token_ciphertext"] == nil
  end

  test "the export's own bookkeeping stays in the log and out of the export", %{
    r: r,
    dir: dir,
    actor: actor
  } do
    Clock.Fake.advance(120)
    assert {:ok, %{through: 3}} = Oneiroi.SimaQian.backup(r.id, actor)
    Clock.Fake.advance(120)
    assert {:ok, %{through: 5}} = Export.write(r.id, dir)
    assert length(lines(dir)) == 3

    assert {:ok, [_, _, _, written, committed]} =
             Oneiroi.EventStore.read_stream_forward("resident-" <> r.id)

    assert %Oneiroi.AgathosDaimon.Events.ExportWritten{through: 3} = written.data
    assert %Oneiroi.AgathosDaimon.Events.BackupCommitted{sequence: 3} = committed.data
  end

  # The author's law (spec §6.10): all raw text is in the repository but
  # for the reasons the spec lists, and the export's table is the code's
  # copy of that list. Read from the spec's own block, so an exception
  # added in either place without the other is a failure here.
  test "the exceptions the export keeps out are the spec's list, key for key, and every stream it leaves out is one" do
    spec = File.read!(Path.join(File.cwd!(), "design/oneiroi-spec.md"))
    [_, block] = String.split(spec, "<!-- oneiroi:db-only -->", parts: 2)
    [block, _] = String.split(block, "<!-- /oneiroi:db-only -->", parts: 2)

    listed =
      for line <- String.split(block, "\n"),
          [_, key] <- [Regex.run(~r/^\s*- `([^`]+)`:/, line)],
          do: key

    assert listed != []
    assert Enum.sort(listed) == listed |> Enum.uniq() |> Enum.sort()
    assert Enum.sort(listed) == Enum.sort(Map.keys(Export.exceptions()))

    for {stream, why} <- Export.not_exported() do
      assert Export.exceptions()[stream] == why
    end

    assert Enum.all?(Map.values(Export.exceptions()), &(&1 =~ ~r/\w/))
  end
end
