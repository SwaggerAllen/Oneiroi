defmodule Oneiroi.Apsu.NoticesTest do
  @moduledoc """
  A replay of missed notices (apsu#24) holds a batch, never the scan: it
  reads the global order `APSU_EVENT_READ_BATCH` events at a time and
  keeps only the notices, so a page far behind costs the same memory as
  one a few events behind. What it answers is unchanged: her notices in
  order, or a reset past the scan or the cap.
  """
  # Sync: appends to the event store, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Test.PlainEvent

  # Each event about 200 KB; 200 of them are 40 MB of text decoded. The
  # store's batch of 500 held them all at once; a capped batch holds 25.
  @events 200
  @size 200_000
  @bound_bytes 16 * 1024 * 1024

  defp events(n, size) do
    for i <- 1..n do
      %EventStore.EventData{
        event_type: "Elixir.Oneiroi.Test.PlainEvent",
        data: %PlainEvent{
          actor: Oneiroi.Actor.platform(),
          at: ~U[2026-12-19 00:00:00Z],
          name: Integer.to_string(i) <> :binary.copy("x", size)
        },
        metadata: %{}
      }
    end
  end

  defp append!(stream, events), do: :ok = Oneiroi.EventStore.append_to_stream(stream, 0, events)

  # Replays in a process killed past `bound`: answers the replay, or `:killed`.
  defp bounded_since(resident_id, position, bound) do
    words = div(bound, :erlang.system_info(:wordsize))

    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:max_heap_size, %{
          size: words,
          kill: true,
          error_logger: false,
          include_shared_binaries: true
        })

        exit({:replayed, Notices.since(resident_id, position)})
      end)

    receive do
      {:DOWN, ^ref, :process, ^pid, {:replayed, answer}} -> answer
      {:DOWN, ^ref, :process, ^pid, :killed} -> :killed
    after
      60_000 -> flunk("the replay did not finish")
    end
  end

  test "a replay far behind holds a batch, and answers her notices in order" do
    resident_id = Ecto.UUID.generate()
    head = Notices.head()
    append!("notices-test-" <> resident_id, events(@events, @size))
    append!("notices-test-" <> Ecto.UUID.generate(), events(3, 10))

    assert {:ok, notices} = bounded_since(resident_id, head, @bound_bytes)
    assert length(notices) == @events
    assert Enum.all?(notices, &(&1.kind == "PlainEvent" and &1.stream == "notices-test"))
    assert Enum.all?(notices, &(&1.ref == nil))
    positions = Enum.map(notices, & &1.position)
    assert positions == Enum.sort(positions)
    assert hd(positions) > head
  end

  test "past the cap of notices found, or the scan of events read, it answers reset" do
    resident_id = Ecto.UUID.generate()
    head = Notices.head()
    append!("notices-test-" <> resident_id, events(500, 1))
    assert {:ok, notices} = Notices.since(resident_id, head)
    assert length(notices) == 500

    :ok = Oneiroi.EventStore.append_to_stream("notices-test-" <> resident_id, 500, events(1, 1))
    assert :reset = Notices.since(resident_id, head)

    another = Ecto.UUID.generate()
    head = Notices.head()
    append!("notices-test-" <> Ecto.UUID.generate(), events(5_000, 1))
    assert {:ok, []} = Notices.since(another, head)

    append!("notices-test-" <> Ecto.UUID.generate(), events(1, 1))
    assert :reset = Notices.since(another, head)
  end
end
