defmodule Oneiroi.Awaited do
  @moduledoc """
  Read-your-writes on one dispatch, from named eventual handlers
  (conventions §16, apsu#41): strong per call site, by handler name, not
  per handler.

  Commanded's own targeted consistency cannot do it. In 1.4.11 an
  eventual handler is never put on `Commanded.Subscriptions.Registry`
  and never acks (`Subscriptions.ack_event/4` is a no-op for it), and
  `dispatch(command, consistency: ["name"])` waits only on registered
  handlers among those named: naming an eventual one waits on nothing
  and returns at once, silently ("you cannot opt-in to strong
  consistency for a handler that has been configured as eventually
  consistent", the router's own doc). A handler registered strong is
  waited on by every `:strong` dispatch on the platform, which is the
  tax and the outage of 2026-12-02. So the wait is the platform's:

  - every eventual `Oneiroi.Handler` and `Oneiroi.Projection` says, once
    it has handled an event (a projection after its fold commits), that
    it has, by name, stream and version, on Apsu's `handled` topic
    (`handled/2`);
  - a router's command listed in `awaiting: [{"Name", ["handler"]}]`
    (`Oneiroi.Router`) is dispatched through `dispatch/2`: a listener
    subscribes before the command is dispatched, so no word can come
    before it is heard, and the dispatch returns once every named
    handler has handled the command's last event on its stream.

  A dispatch that writes no event waits on nothing. Past the timeout,
  Commanded's own for a strong dispatch, the answer is
  `{:error, :consistency_timeout}`, as a strong dispatch's would be: the
  command has landed, the read it was for may not, and the router's
  `dispatch_sited/1` answers it as recorded late (`Oneiroi.Router`).
  """

  alias Oneiroi.Apsu.PubSub

  # Commanded's default consistency timeout for a strong dispatch. The
  # wait reads the setting Commanded reads for it, so one setting bounds
  # both waits (`Commanded.Subscriptions`); a test sets it to 0.
  @timeout 5_000

  # How far back from a stream's end a late command's events are looked
  # for (`recorded/2`): they were appended a moment before, so only what
  # other commands appended since can lie between them and the end.
  @recorded_window 200

  # How often `readable/2` reads again.
  @readable_poll_ms 100

  @doc """
  The events a command dispatched under `command_uuid` recorded on
  `stream`, in order, read back from the store (apsu#99): what its
  dispatch would have answered had its read copy not been late. `:error`
  when none are found among the stream's last events, or the store
  cannot be read.
  """
  @spec recorded(String.t() | nil, String.t()) :: {:ok, [struct()]} | :error
  def recorded(nil, _command_uuid), do: :error

  def recorded(stream, command_uuid) when is_binary(stream) and is_binary(command_uuid) do
    case Oneiroi.EventStore.read_stream_backward(stream, -1, @recorded_window) do
      {:ok, events} -> caused_by(events, command_uuid)
      {:error, _} -> :error
    end
  end

  # The events a command caused, oldest first, from the stream read newest first.
  defp caused_by(events, command_uuid) do
    case for(%{causation_id: ^command_uuid, data: data} <- events, do: data) do
      [] -> :error
      mine -> {:ok, Enum.reverse(mine)}
    end
  end

  @doc """
  What `read` answers once it answers anything but nil or false, read
  again until then for at most `wait_ms` (apsu#99): the row a caller
  reads after a command recorded with its read copy late. Nil when the
  copy has not caught up within the wait.
  """
  @spec readable((-> term()), non_neg_integer()) :: term()
  def readable(read, wait_ms) when is_function(read, 0) and is_integer(wait_ms),
    do: readable(read, wait_ms, 0)

  defp readable(read, wait_ms, waited) do
    case read.() do
      falsy when falsy in [nil, false] and waited < wait_ms ->
        Process.sleep(@readable_poll_ms)
        readable(read, wait_ms, waited + @readable_poll_ms)

      falsy when falsy in [nil, false] ->
        nil

      found ->
        found
    end
  end

  @doc """
  Says an eventual subscription has handled the event `metadata` names,
  when `result` is `:ok`; answers `result` as it came.
  """
  @spec handled(term(), map()) :: term()
  def handled(:ok, %{handler_name: name, stream_id: stream, stream_version: version})
      when is_binary(name) and is_binary(stream) and is_integer(version) do
    PubSub.broadcast(:apsu, :handled, {name, stream, version})
    :ok
  end

  def handled(result, _metadata), do: result

  @doc """
  Dispatches through `dispatch` (a router's `dispatch/2`, given its
  options) and, when `names` is not empty, returns once each named
  subscription has handled the events it wrote. Answers the events.
  """
  @spec dispatch((keyword() -> {:ok, term()} | {:error, term()}), [String.t()]) ::
          {:ok, [struct()]} | {:error, term()}
  def dispatch(dispatch, []), do: dispatch.([])

  def dispatch(dispatch, names) when is_list(names) do
    if inline?(), do: inline(dispatch, names), else: waited(dispatch, names)
  end

  # Under the suite, an async test's dispatch folds the handlers it awaits
  # itself, before it returns, rather than waiting on their shared
  # processes (`Oneiroi.SandboxCallers`, conventions §17, apsu#47): the
  # caller reads what the named handlers wrote, as here, and those
  # processes pass over the events. Compiled out of every other build.
  @sandboxed Application.compile_env(:oneiroi, :sandbox_callers, false)
  if @sandboxed do
    defp inline?, do: Oneiroi.SandboxCallers.inline?()

    defp inline(dispatch, names) do
      metadata = %{Oneiroi.SandboxCallers.awaited_key() => names}

      case dispatch.(returning: :execution_result, metadata: metadata) do
        {:ok, %{events: []}} ->
          {:ok, []}

        {:ok, %{aggregate_uuid: stream, aggregate_version: version, events: events}} ->
          Oneiroi.SandboxCallers.fold_inline(
            Module.concat([Oneiroi, Commanded]),
            stream,
            version,
            length(events),
            %{Oneiroi.SandboxCallers.key() => Oneiroi.SandboxCallers.callers()},
            names
          )

          {:ok, events}

        other ->
          other
      end
    end
  else
    defp inline?, do: false
    defp inline(dispatch, names), do: waited(dispatch, names)
  end

  defp waited(dispatch, names) do
    listener = listen()

    case dispatch.(returning: :execution_result) do
      {:ok, %{events: []}} ->
        stop(listener)
        {:ok, []}

      {:ok, %{aggregate_uuid: stream, aggregate_version: version, events: events}} ->
        with :ok <- wait(listener, names, stream, version), do: {:ok, events}

      other ->
        stop(listener)
        other
    end
  end

  # The listener is its own process, so a word heard after the wait is
  # over dies with it and never reaches the caller's mailbox (a handler's,
  # which logs every message it does not expect).
  defp listen do
    caller = self()
    ref = make_ref()

    task =
      Task.async(fn ->
        :ok = PubSub.subscribe(:apsu, :handled)
        send(caller, {ref, :listening})

        receive do
          {^ref, :stop} -> :ok
          {^ref, :wait, names, stream, version} -> heard(names, stream, version, deadline())
        end
      end)

    receive do
      {^ref, :listening} -> {task, ref}
    end
  end

  defp stop({task, ref}) do
    send(task.pid, {ref, :stop})
    Task.await(task, :infinity)
  end

  defp wait({task, ref}, names, stream, version) do
    send(task.pid, {ref, :wait, Enum.uniq(names), stream, version})
    Task.await(task, :infinity)
  end

  defp deadline,
    do:
      System.monotonic_time(:millisecond) +
        Application.get_env(:commanded, :dispatch_consistency_timeout, @timeout)

  defp heard([], _stream, _version, _deadline), do: :ok

  defp heard(names, stream, version, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:oneiroi, _topic, {name, ^stream, seen}, _trace} when seen >= version ->
        heard(List.delete(names, name), stream, version, deadline)
    after
      # oneiroi:allow error_site: Commanded's own reason, sited by the router's failed/2 as a strong dispatch's is
      left -> {:error, :consistency_timeout}
    end
  end
end
