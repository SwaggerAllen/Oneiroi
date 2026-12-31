defmodule Oneiroi.SimaQian.ExportMemoryTest do
  @moduledoc """
  The export's memory (sima-qian#98): its index costs a fixed few words
  an event, it never reads the store while the node is past its memory
  bound, and no read holds more of the store's bytes than its bound,
  however few events that is (sima-qian#101).
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Events.IdMinted
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Export

  @events 2_000

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    actor = Actor.new(:witness, a.id)
    dir = Path.join(System.tmp_dir!(), "oneiroi-export-mem-#{System.unique_integer([:positive])}")

    on_exit(fn ->
      File.rm_rf!(dir)
      File.rm_rf!(Backup.dir(r.id))
    end)

    # A long history on one of her streams, a few days of it; no
    # projection reads these.
    for part <- Enum.chunk_every(1..@events, 500) do
      events =
        for n <- part do
          if rem(n, 500) == 0, do: Clock.Fake.advance(86_400)

          %EventStore.EventData{
            event_type: "Elixir.Oneiroi.AgathosDaimon.Events.IdMinted",
            data: %IdMinted{actor: actor, at: Clock.now(), id: r.id, kind: "note", number: n},
            metadata: %{}
          }
        end

      :ok = Oneiroi.EventStore.append_to_stream("journal-#{r.id}", :any_version, events)
    end

    Clock.Fake.advance(120)
    {:ok, r: r, dir: dir}
  end

  test "the index costs a fixed few words an event, its strings shared across the run", %{r: r} do
    {index, []} = Export.index(r.id, Clock.now())
    assert length(index) >= @events

    # Words, sharing counted once, as the process holds them. An entry
    # was a hundred words and more: its own stream id, name, type, day
    # and instant each.
    words = div(:erts_debug.size(index), length(index))
    assert words < 40, "an index entry costs #{words} words"
  end

  test "past its memory bound the export waits, then stops by name and reads nothing", %{
    r: r,
    dir: dir
  } do
    configure(%{
      {:sima_qian, :export_memory_bytes} => 1,
      {:sima_qian, :export_memory_wait_ms} => 0
    })

    assert {:error, %{kind: :sima_qian_export_memory_high}} = Export.write(r.id, dir)
    refute File.exists?(Path.join(dir, "records/events"))
  end

  test "no read takes more of the store's bytes than its bound, the index's or a day's (sima-qian#101)",
       %{r: r, dir: dir} do
    # Large events on one of her streams, a traversal's run's size in
    # kind: by count alone, a read took twenty-five of them at once.
    big = String.duplicate("x", 100_000)
    actor = Actor.new(:witness, r.id)

    events =
      for n <- 1..30 do
        %EventStore.EventData{
          event_type: "Elixir.Oneiroi.AgathosDaimon.Events.IdMinted",
          data: %IdMinted{actor: actor, at: Clock.now(), id: r.id, kind: big, number: n},
          metadata: %{}
        }
      end

    stream = "library-#{r.id}"
    :ok = Oneiroi.EventStore.append_to_stream(stream, :any_version, events)
    Clock.Fake.advance(120)

    configure(%{{:sima_qian, :export_batch} => 25, {:sima_qian, :export_read_bytes} => 250_000})
    test = self()
    handler = "export-read-bytes-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:oneiroi, :sima_qian, :export, :read],
      fn _event, measures, meta, _config -> send(test, {:read, meta[:stream], measures}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    assert {:ok, _} = Export.write(r.id, dir)

    reads =
      Stream.repeatedly(fn ->
        receive do
          {:read, ^stream, measures} -> measures
        after
          0 -> nil
        end
      end)
      |> Enum.take_while(&(&1 != nil))

    # The index's reads and the day's, every one within the bound or a
    # single event alone, and every event read: two of these a read.
    assert reads != []
    assert Enum.all?(reads, &(&1.events == 1 or &1.bytes <= 250_000)), inspect(reads)
    assert Enum.max(Enum.map(reads, & &1.events)) <= 2
    assert Enum.sum(Enum.map(reads, & &1.events)) >= 2 * 30

    # Nothing of the history left out for it.
    lines =
      Path.join([dir, "records", "events", "*.jsonl"])
      |> Path.wildcard()
      |> Enum.flat_map(&(File.read!(&1) |> String.split("\n", trim: true)))

    assert Enum.count(lines, &String.contains?(&1, big)) == 30
  end

  test "a single event past the bound is read alone, never refused", %{r: r} do
    configure(%{{:sima_qian, :export_read_bytes} => 1})
    {index, []} = Export.index(r.id, Clock.now())
    assert length(index) >= @events
    assert Enum.all?(index, &(&1.bytes > 0))

    # The store's own sizes, by version, read through its module: the
    # schema the read pins (conventions §12).
    assert [{1, one}, {2, _}, {3, _}] = Oneiroi.EventStore.sizes("journal-#{r.id}", 0, 3)
    assert one > 0
    assert [{2000, _}] = Oneiroi.EventStore.sizes("journal-#{r.id}", 2000, 25)
    assert [] = Oneiroi.EventStore.sizes("journal-none", 0, 25)
  end
end
