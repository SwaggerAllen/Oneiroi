defmodule Oneiroi.SimaQian.Headroom do
  @moduledoc """
  The export's memory guard (sima-qian#98): before each read of the
  store, the node's total memory is under
  `SIMA_QIAN_EXPORT_MEMORY_BYTES`, or the export lets its own garbage go
  and waits, up to `SIMA_QIAN_EXPORT_MEMORY_WAIT_MS`, for it to come
  back under; still past it, the export stops, named, and its job retries
  it later. So the backup never takes the node over its limit on top of
  something else, a turn's assembly or a house read, and a run that
  cannot have the room fails instead of killing the instance.
  """

  alias Oneiroi.Config

  @poll_ms 500

  defmodule Exhausted do
    @moduledoc "The export's memory guard gave up waiting (sima-qian#98)."
    defexception [:total, :bound]

    @impl true
    def message(e), do: "the node held #{e.total} bytes, past the export's #{e.bound}"
  end

  @doc "Returns once the node has room for the export's next read; raises `Exhausted` when it never did."
  @spec room!() :: :ok
  def room! do
    bound = Config.fetch!(:sima_qian, :export_memory_bytes)

    if :erlang.memory(:total) > bound do
      :erlang.garbage_collect()
      wait(bound, Config.fetch!(:sima_qian, :export_memory_wait_ms))
    else
      :ok
    end
  end

  defp wait(bound, left) do
    total = :erlang.memory(:total)

    cond do
      total <= bound ->
        :ok

      left <= 0 ->
        raise Exhausted, total: total, bound: bound

      true ->
        Process.sleep(min(@poll_ms, left))
        wait(bound, left - @poll_ms)
    end
  end
end
