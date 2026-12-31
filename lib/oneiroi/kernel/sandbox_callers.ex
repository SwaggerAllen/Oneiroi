defmodule Oneiroi.SandboxCallers do
  @moduledoc """
  The suite's async seam (conventions §17, apsu#42): an async test's
  events are folded on that test's own sandboxed connection, and its
  strong projections fold in the dispatching process. Compiled in only
  when `config :oneiroi, :sandbox_callers, true` (the test config); in
  every other build each call site generates nothing and this module is
  never called.

  Two mechanisms, one per kind of subscription:

  - **Eventual handlers and projections, routed.** A subscription is one
    process for the whole node, so under the Ecto sandbox it could reach
    only the one shared connection an `async: false` test sets up. The
    dispatch records the dispatching process and its `$callers` on every
    event (`callers/0`, from the router's actor middleware), and the
    subscription takes them as its own `$callers` for that one event
    (`run/2`), which is how DBConnection's ownership finds the owning
    test's connection. They stay eventual, in their own processes, as in
    production. An event whose test has ended is passed over, so it never
    lands in a later test's sandbox.
  - **Strong subscriptions, inline, for an async test's dispatch.** A
    strong subscription folds every test's events in one process, on
    each test's one connection, and every strong dispatch on the node
    waits for it: one test holding its connection (a long transaction, a
    shell-out) held every other test's dispatch (head-of-line blocking,
    the spike's 24 failing files). So a dispatch made for an async test
    (`inline?/0`, the test registered by `Oneiroi.DataCase`) is marked,
    the strong subscription's own process passes over a marked event
    (`elsewhere?/2`), and the dispatch folds it itself through every
    strong subscription before it returns (`fold_inline/6`), and so the
    eventual handlers an `awaiting:` command names (`Oneiroi.Awaited`).
    A sync test's dispatch is not marked and meets the production path
    whole.

  The process manager. The queue's (`Oneiroi.Sunna.Queue.Release`) is
  strong but keeps its state in its own process, so it is not folded
  inline: it handles an async test's events in its own process, on the
  test's connection, and the dispatch does not wait for it, because
  waiting was a queue behind every other test's events. The tests that
  read its effects right after a dispatch are sync.
  """

  require Logger

  alias Commanded.Event.FailureContext
  alias Commanded.EventStore.RecordedEvent

  @key "sandbox_callers"
  @inline_key "sandbox_inline"
  @awaited_key "sandbox_awaited"
  @table :oneiroi_sandbox_inline
  @subscriptions {__MODULE__, :subscriptions}
  @enabled Application.compile_env(:oneiroi, :sandbox_callers, false)

  @doc "Whether the build routes events to their test's sandbox."
  @spec enabled?() :: boolean()
  def enabled?, do: @enabled

  @doc "The metadata key the dispatching pids ride under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The metadata key that marks an async test's dispatch."
  @spec inline_key() :: String.t()
  def inline_key, do: @inline_key

  @doc "The calling process and its callers, as metadata-safe strings."
  @spec callers() :: [String.t()]
  def callers do
    [self() | Process.get(:"$callers", [])]
    |> Enum.filter(&is_pid/1)
    |> Enum.map(&(&1 |> :erlang.pid_to_list() |> to_string()))
  end

  @doc "Makes the table async tests register in; the suite's helper calls it once."
  @spec start() :: :ok
  def start do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @doc "Registers `pid` as an async test: its dispatches fold strong subscriptions inline."
  @spec register_async(pid()) :: :ok
  def register_async(pid) do
    :ets.insert(@table, {pid})
    :ok
  end

  @doc "Removes `pid`'s registration."
  @spec unregister_async(pid()) :: :ok
  def unregister_async(pid) do
    if :ets.whereis(@table) != :undefined, do: :ets.delete(@table, pid)
    :ok
  end

  @doc "Whether this process, or one it works for, is a registered async test."
  @spec inline?() :: boolean()
  def inline? do
    :ets.whereis(@table) != :undefined and
      Enum.any?([self() | Process.get(:"$callers", [])], &(:ets.lookup(@table, &1) != []))
  end

  @doc """
  Whether a subscription's own process passes over the event, because
  the dispatch that wrote it folds it itself (`fold_inline/6`):

  - a strong subscription passes over every event an async test's
    dispatch wrote (`inline?/0`), all of which that dispatch folds;
  - an eventual one passes over the events of an async test's dispatch
    that awaited it by name (`Oneiroi.Awaited`), which that dispatch
    folds; it handles every other event in its own process, as in
    production, on the test's connection (`run/2`).

  The inline fold itself is never passed over.
  """
  @spec elsewhere?(:strong | :eventual, map()) :: boolean()
  def elsewhere?(kind, metadata) do
    metadata = metadata || %{}

    cond do
      Map.get(metadata, :oneiroi_inline, false) -> false
      kind == :strong -> Map.get(metadata, @inline_key) == true
      true -> Map.get(metadata, :handler_name) in Map.get(metadata, @awaited_key, [])
    end
  end

  @doc "The metadata key naming the eventual subscriptions an async test's dispatch folds itself."
  @spec awaited_key() :: String.t()
  def awaited_key, do: @awaited_key

  @doc """
  Runs `fun` with the event's recorded callers as this process's
  `$callers`. An event with none runs as before; one whose callers have
  all exited (the test is over) is passed over with `:ok`.
  """
  @spec run(map(), (-> term())) :: term()
  def run(metadata, fun) do
    case Map.get(metadata || %{}, @key) do
      [_ | _] = strings ->
        pids = Enum.map(strings, &(&1 |> String.to_charlist() |> :erlang.list_to_pid()))

        if Enum.any?(pids, &Process.alive?/1), do: borrowed(pids, fun), else: :ok

      # An event no dispatch stamped (appended straight to the store: a
      # fork, a cutover, a log copy) reaches the shared sandbox of a sync
      # test, and nothing while async tests run; a crash loop on it would
      # take the Commanded app down.
      _none ->
        unowned(fun)
    end
  end

  defp unowned(fun) do
    fun.()
  rescue
    error ->
      if ownership_error?(error), do: :ok, else: reraise(error, __STACKTRACE__)
  catch
    :exit, reason ->
      if owner_gone?(reason), do: :ok, else: exit(reason)
  end

  # An exit carrying DBConnection's connection error, at any depth: the
  # owner that lent the connection has exited (`DBConnection.Ownership`).
  defp owner_gone?(%{__struct__: struct}),
    do: struct == Module.concat([DBConnection, ConnectionError])

  defp owner_gone?(reason) when is_tuple(reason),
    do: reason |> Tuple.to_list() |> Enum.any?(&owner_gone?/1)

  defp owner_gone?(_reason), do: false

  defp passed_over_exit?(reason, pids),
    do: owner_gone?(reason) or (owner_exit?(reason) and ended?(pids))

  # The pool's exit once the connection's owner has stopped, at any depth.
  defp owner_exit?({:noproc, _}), do: true
  defp owner_exit?({:shutdown, "owner " <> _}), do: true

  defp owner_exit?(reason) when is_tuple(reason),
    do: reason |> Tuple.to_list() |> Enum.any?(&owner_exit?/1)

  defp owner_exit?(_reason), do: false

  # DBConnection is not on the boundary's list; named, not referenced.
  defp ownership_error?(error),
    do: error.__struct__ == Module.concat([DBConnection, OwnershipError])

  # The connection's error, or Postgres cancelling the statement in flight
  # when the owner checked its connection in (57014, `query_canceled`).
  defp connection_error?(error),
    do:
      error.__struct__ == Module.concat([DBConnection, ConnectionError]) or
        query_canceled?(error)

  defp query_canceled?(%{__struct__: struct, postgres: %{code: :query_canceled}}),
    do: struct == Module.concat([Postgrex, Error])

  defp query_canceled?(_error), do: false

  # The test is over once the process the callers start from has exited:
  # the last of them, the test's own (`callers/0` is the dispatcher and
  # then its `$callers`, nearest first). The processes nearer the dispatch
  # may live on: an application process that dispatched for the test
  # (a scheduler, a notice's receiver) outlives it, so waiting for every
  # one of them to exit passed over nothing, and the handler crashed on
  # the closed connection until the Commanded app went down (CI
  # 52925051308, `seshat_house_renders`, three times on 2026-12-31).
  defp ended?(pids), do: not Process.alive?(List.last(pids))

  defp scope_rolled_back?(%RuntimeError{message: "scoped transaction failed: :rollback"}),
    do: true

  defp scope_rolled_back?(_error), do: false

  @doc """
  Makes this long-lived process work for the test whose pids these are,
  until it adopts another's (a notice's receiver, `Oneiroi.Apsu.PubSub`):
  its queries and the tasks it starts reach that test's sandbox. Pids of
  a test that has ended are not adopted.
  """
  @spec adopt([String.t()]) :: :ok
  def adopt(strings) do
    pids = Enum.map(strings, &(&1 |> String.to_charlist() |> :erlang.list_to_pid()))

    if Enum.any?(pids, &Process.alive?/1) do
      Process.put(:"$callers", pids)
      Process.put(:oneiroi_sandbox_routed, true)
    end

    :ok
  end

  defp borrowed(pids, fun) do
    previous = Process.get(:"$callers")
    routed = Process.get(:oneiroi_sandbox_routed)
    Process.put(:"$callers", Enum.uniq(pids ++ (previous || [])))
    # Marks the borrow, so a statement budget does not count it as the test's own.
    Process.put(:oneiroi_sandbox_routed, true)

    try do
      fun.() |> ended(pids)
    rescue
      # The test ended (its owner stopped) between the check and the
      # fold, or the dispatcher was a process the test never allowed:
      # either way not this subscription's to crash on, and a crash loop
      # here takes the Commanded app down. So too the owner's exit
      # raised mid-fold as the connection's error (Oban's insert, its
      # retry off under the suite, `Oneiroi.Apsu.Jobs`), once the test
      # has ended; while the test lives it is the fold's.
      # So too `Oneiroi.Scope.run/3`'s raise on a transaction the
      # owner's exit rolled back (a coder's letter wake reading the
      # conversation of a letter its test sent, truss#5), once the test
      # has ended (`ended?/1`).
      error ->
        if ownership_error?(error) or
             ((connection_error?(error) or scope_rolled_back?(error)) and ended?(pids)),
           do: :ok,
           else: reraise(error, __STACKTRACE__)
    catch
      # The same, as an exit: a query in flight when the test's owner
      # stopped exits with the connection's error rather than raising it
      # (an eventual handler still writing after its test ended).
      #
      # So too the pool's own exits once the owner is gone: the holder
      # already stopped (`:noproc` out of `DBConnection.Holder.checkout`)
      # or the owner's exit as a shutdown string. Passed over only once
      # the test has ended; while it lives it is the
      # fold's to crash on.
      :exit, reason ->
        if passed_over_exit?(reason, pids), do: :ok, else: exit(reason)
    after
      put_or_delete(:oneiroi_sandbox_routed, routed)
      put_or_delete(:"$callers", previous)
    end
  end

  # The same, as a returned error: a library that wraps the query in its
  # own transaction answers the owner's exit as `{:error, :rollback}`
  # (Oban's insert, 2026-12-03, which stopped `sima_qian_record_files`).
  # Passed over only once the test has ended; while the
  # test lives, the error is the handler's, as in production.
  defp ended({:error, _} = error, pids),
    do: if(ended?(pids), do: :ok, else: error)

  defp ended(result, _pids), do: result

  defp put_or_delete(key, nil), do: Process.delete(key)
  defp put_or_delete(key, value), do: Process.put(key, value)

  @doc """
  Folds a marked dispatch's events through every strong subscription, in
  the dispatching process, before the dispatch returns: what the
  strong subscription's own process does in production, in the order it
  would, with its failure handled as it would be (retried while
  transient, then parked).

  One value differs: `event_number`. A stream read numbers events by
  their place in the stream, not in the log, so it is replaced by a
  number that only rises (`System.unique_integer/1`, monotonic): the
  projection's `projection_versions` row, shadowed per test, then admits
  each event once and in order, and a projection that orders by it keeps
  this test's order. It is not the log's number. The caller's scope is put back afterwards, on
  the process and on the connection, so the platform scope a projector
  takes does not leak into the test that dispatched.
  """
  @spec fold_inline(
          module(),
          String.t(),
          non_neg_integer(),
          non_neg_integer(),
          map(),
          :strong | [String.t()]
        ) :: :ok
  def fold_inline(application, stream, version, count, metadata, which \\ :strong)

  def fold_inline(application, stream, version, count, metadata, which) when count > 0 do
    subscriptions =
      case which do
        :strong -> subscriptions(:strong)
        names -> for {_m, name} = s <- subscriptions(:eventual), name in names, do: s
      end

    run(metadata, fn ->
      scope = Oneiroi.Scope.current()

      try do
        application
        |> Commanded.EventStore.stream_forward(stream, version - count + 1)
        |> Enum.take(count)
        |> Enum.each(fn event ->
          event = %{event | event_number: System.unique_integer([:monotonic, :positive])}
          Enum.each(subscriptions, &fold(&1, application, event))
        end)
      after
        restore_scope(scope)
      end

      :ok
    end)
  end

  def fold_inline(_application, _stream, _version, _count, _metadata, _which), do: :ok

  defp restore_scope(nil), do: Process.delete(:oneiroi_scope)

  defp restore_scope(scope) do
    :ok = Oneiroi.Scope.put(scope)
    {:ok, _} = Oneiroi.Scope.set_on_connection(Oneiroi.Repo, scope)
  end

  defp fold({module, name}, application, event) do
    metadata =
      RecordedEvent.enrich_metadata(event,
        additional_metadata: %{
          application: application,
          handler_name: name,
          state: nil,
          oneiroi_inline: true
        }
      )

    attempt(module, event.data, metadata, %FailureContext{
      application: application,
      handler_name: name,
      context: %{},
      metadata: metadata
    })
  end

  defp attempt(module, data, metadata, failure) do
    case handled(module, data, metadata) do
      :ok -> :ok
      {:error, _} = error -> failed(module, error, data, metadata, failure)
    end
  end

  # What the subscription's own process would do with the event, its
  # raise kept as the failure its `error/3` reads, as the library keeps it.
  defp handled(module, data, metadata) do
    module.handle(data, metadata)
  rescue
    # oneiroi:allow error_site: handed to the subscription's own error/3, as Commanded hands it
    error -> {:error, error}
  end

  # The subscription's own `error/3` decides, as in its process: retried,
  # or passed over (a projection's parks it, `Oneiroi.Projection.failed/4`).
  defp failed(module, error, data, metadata, failure) do
    if function_exported?(module, :error, 3),
      do: retried(module.error(error, data, failure), module, data, metadata),
      else:
        Logger.error("strong subscription #{inspect(module)} failed inline: #{inspect(error)}")
  end

  defp retried({:retry, _delay, failure}, module, data, metadata),
    do: attempt(module, data, metadata, failure)

  defp retried({:retry, failure}, module, data, metadata),
    do: attempt(module, data, metadata, failure)

  defp retried(_skip_or_stop, _module, _data, _metadata), do: :ok

  # Every subscription of `kind` the build has, `{module, name}`, read once.
  defp subscriptions(kind) do
    all =
      case :persistent_term.get(@subscriptions, nil) do
        nil ->
          {:ok, modules} = :application.get_key(:oneiroi, :modules)

          found =
            for module <- modules,
                Code.ensure_loaded?(module),
                function_exported?(module, :__oneiroi_subscription__, 0),
                do: Tuple.insert_at(module.__oneiroi_subscription__(), 0, module)

          :persistent_term.put(@subscriptions, found)
          found

        found ->
          found
      end

    for {module, ^kind, name} <- all, do: {module, name}
  end
end
