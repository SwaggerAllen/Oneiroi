defmodule Oneiroi.SimaQian.ExportMemoryTest do
  @moduledoc """
  The export's memory (sima-qian#98): its index costs a fixed few words
  an event, and it never reads the store while the node is past its
  memory bound.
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
end
