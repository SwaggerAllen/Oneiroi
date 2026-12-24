defmodule Oneiroi.Apsu.MemoryWatchTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Oneiroi.Apsu.MemoryWatch

  @bound Oneiroi.Config.fetch!(:apsu, :memory_watch_bytes)
  @quiet Oneiroi.Config.fetch!(:apsu, :memory_watch_quiet_ms)

  test "under the bound nothing is logged and nothing is remembered" do
    log =
      capture_log(fn ->
        assert MemoryWatch.check(%{last_at: nil}, @bound, 1_000) == %{last_at: nil}
      end)

    refute log =~ "memory watch"
  end

  test "past the bound one report is logged, then none until the quiet time has passed" do
    log =
      capture_log(fn ->
        send(self(), {:state, MemoryWatch.check(%{last_at: nil}, @bound + 1, 1_000)})
      end)

    assert log =~ "memory watch:"
    assert_received {:state, %{last_at: 1_000} = state}

    quiet =
      capture_log(fn ->
        assert MemoryWatch.check(state, @bound + 1, 1_000 + @quiet - 1) == state
      end)

    refute quiet =~ "memory watch"

    again =
      capture_log(fn ->
        assert %{last_at: _} = MemoryWatch.check(state, @bound + 1, 1_000 + @quiet)
      end)

    assert again =~ "memory watch:"
  end

  test "the report names the processes holding the most, with their log metadata, and the largest tables" do
    me = self()

    holder =
      spawn_link(fn ->
        Logger.metadata(request_id: "req-watch", turn_ref: 7)
        big = :binary.copy("x", 50_000_000)
        send(me, :ready)

        receive do
          :done -> byte_size(big)
        end
      end)

    assert_receive :ready, 5_000
    table = :ets.new(:memory_watch_test_table, [])
    :ets.insert(table, for(i <- 1..200_000, do: {i, i}))

    report = MemoryWatch.report(:erlang.memory(:total))
    send(holder, :done)

    assert report =~ ~r/^memory watch: \d+MB total \(processes/
    [_, by_binary] = Regex.run(~r/by binary: (.*)/, report)
    assert by_binary =~ inspect(holder)
    assert by_binary =~ "request_id=req-watch"
    assert by_binary =~ "turn_ref=7"
    assert report =~ ~r/ets: .*:memory_watch_test_table/
  end

  # apsu#87: the watch held 75 MB of its own heap between reports
  # (2026-12-24), every process's binary list read and kept.
  test "a report leaves the watching process's heap as it found it" do
    me = self()

    holder =
      spawn_link(fn ->
        many = for i <- 1..200_000, do: :binary.copy(<<i::64>>, 12)
        send(me, :ready)

        receive do
          :done -> length(many)
        end
      end)

    assert_receive :ready, 10_000
    {:binary, held} = Process.info(holder, :binary)
    assert length(held) == 200_000

    watcher =
      spawn(fn ->
        :erlang.garbage_collect()
        {:memory, before} = Process.info(self(), :memory)
        capture_log(fn -> MemoryWatch.check(%{last_at: nil}, @bound + 1, 1_000) end)
        {:memory, later} = Process.info(self(), :memory)
        send(me, {:grew, later - before})
      end)

    assert_receive {:grew, grew}, 30_000
    send(holder, :done)
    refute Process.alive?(watcher)
    assert grew < 2_000_000, "the watch kept #{grew} bytes of its report"
  end
end
