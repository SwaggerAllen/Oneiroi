defmodule Oneiroi.Apsu.MemoryWatch do
  @moduledoc """
  The memory watch (apsu#67): every `APSU_MEMORY_WATCH_MS` the node's
  total memory is read, and past `APSU_MEMORY_WATCH_BYTES` one warning
  line says where it is: the totals by kind, the processes holding the
  most (on their heaps, and in the binaries they reference), each with
  its name or first call, what it is running now and its log metadata,
  and the largest ETS tables. At most one line every
  `APSU_MEMORY_WATCH_QUIET_MS`, so a spike is named, never flooded.

  Names and sizes only, never a process's state or a message: what it
  writes is what a stack trace would.
  """
  use GenServer

  require Logger

  alias Oneiroi.Config

  @top 10

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: :apsu_memory_watch)

  @impl GenServer
  def init(:ok) do
    schedule()
    {:ok, %{last_at: nil}}
  end

  @impl GenServer
  def handle_info(:check, state) do
    schedule()
    {:noreply, check(state, :erlang.memory(:total), System.monotonic_time(:millisecond))}
  end

  @doc false
  # Public for its test: the decision whether to report, given the total
  # and the monotonic clock in milliseconds.
  def check(state, total, now) do
    over? = total > Config.fetch!(:apsu, :memory_watch_bytes)

    quiet? =
      state.last_at != nil and now - state.last_at < Config.fetch!(:apsu, :memory_watch_quiet_ms)

    if over? and not quiet? do
      Logger.warning(report(total))
      %{state | last_at: now}
    else
      state
    end
  end

  @doc "The report line for a node at `total` bytes."
  def report(total) do
    memory = :erlang.memory()
    processes = Enum.flat_map(Process.list(), &facts/1)

    """
    memory watch: #{mb(total)} total \
    (processes #{mb(memory[:processes])}, binary #{mb(memory[:binary])}, \
    ets #{mb(memory[:ets])}, code #{mb(memory[:code])}, atom #{mb(memory[:atom])})
    by heap: #{processes |> top(:memory) |> Enum.map_join("; ", &line/1)}
    by binary: #{processes |> top(:binary) |> Enum.map_join("; ", &line/1)}
    ets: #{ets() |> Enum.map_join("; ", fn {name, bytes} -> "#{name} #{mb(bytes)}" end)}\
    """
  end

  defp facts(pid) do
    case Process.info(pid, [
           :memory,
           :binary,
           :registered_name,
           :current_function,
           :initial_call,
           :message_queue_len,
           :dictionary
         ]) do
      nil ->
        []

      info ->
        [
          %{
            pid: pid,
            memory: info[:memory],
            binary: info[:binary] |> Enum.map(&elem(&1, 1)) |> Enum.sum(),
            name: name(info),
            current: mfa(info[:current_function]),
            queue: info[:message_queue_len],
            meta: meta(info[:dictionary])
          }
        ]
    end
  end

  defp name(info) do
    case info[:registered_name] do
      name when is_atom(name) and name != [] ->
        inspect(name)

      _none ->
        dict = info[:dictionary] || []
        mfa(Keyword.get(dict, :"$initial_call") || info[:initial_call])
    end
  end

  # The component, request, trace and turn the process logs under, when any.
  defp meta(dict) do
    case List.keyfind(dict || [], :"$logger_metadata$", 0) do
      {_, meta} when is_map(meta) ->
        meta
        |> Map.take([:component, :request_id, :trace_id, :turn_ref, :session_key])
        |> Enum.map_join(" ", fn {k, v} -> "#{k}=#{text(v)}" end)

      _none ->
        ""
    end
  end

  defp text(v) when is_binary(v), do: v
  defp text(v), do: inspect(v)

  defp mfa({m, f, a}), do: "#{inspect(m)}.#{f}/#{a}"
  defp mfa(other), do: inspect(other)

  defp top(processes, key),
    do: processes |> Enum.sort_by(&Map.fetch!(&1, key), :desc) |> Enum.take(@top)

  defp line(p),
    do:
      "#{inspect(p.pid)} #{p.name} heap #{mb(p.memory)} bin #{mb(p.binary)} " <>
        "q #{p.queue} in #{p.current} #{p.meta}"

  defp ets do
    word = :erlang.system_info(:wordsize)

    :ets.all()
    |> Enum.flat_map(fn table ->
      case :ets.info(table, :memory) do
        :undefined -> []
        words -> [{inspect(:ets.info(table, :name)), words * word}]
      end
    end)
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.take(@top)
  end

  defp mb(bytes) when is_integer(bytes), do: "#{div(bytes, 1_048_576)}MB"
  defp mb(_none), do: "?"

  defp schedule,
    do: Process.send_after(self(), :check, Config.fetch!(:apsu, :memory_watch_ms))
end
