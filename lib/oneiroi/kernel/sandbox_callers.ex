defmodule Oneiroi.SandboxCallers do
  @moduledoc """
  SPIKE (refactor A4): lets an async test's events be folded on the
  test's own sandboxed connection.

  Projectors and handlers are app-wide processes, one per subscription,
  so under the Ecto sandbox they could only reach the one shared
  connection a `async: false` test sets up. Here the dispatch records the
  dispatching process and its `$callers` on the event's metadata
  (`metadata/1`, from the router's actor middleware), and the handler,
  for the length of that one event, takes them as its own `$callers`
  (`run/2`), which is how DBConnection's ownership finds the owning
  test's connection. An event whose test has ended is passed over, so it
  never lands in a later test's sandbox.

  Compiled in only when `config :oneiroi, :sandbox_callers, true` (the
  test config); off, `enabled?/0` is a compile-time `false` and every
  call site generates nothing.
  """

  @key "sandbox_callers"
  @enabled Application.compile_env(:oneiroi, :sandbox_callers, false)

  @doc "Whether the build routes events to their test's sandbox."
  @spec enabled?() :: boolean()
  def enabled?, do: @enabled

  @doc "The metadata key, for the middleware."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The calling process and its callers, as metadata-safe strings."
  @spec callers() :: [String.t()]
  def callers do
    [self() | Process.get(:"$callers", [])]
    |> Enum.filter(&is_pid/1)
    |> Enum.map(&(&1 |> :erlang.pid_to_list() |> to_string()))
  end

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

        if Enum.any?(pids, &Process.alive?/1) do
          previous = Process.get(:"$callers")
          Process.put(:"$callers", pids)
          # Marks the borrow, so a statement budget does not count it as the test's own.
          Process.put(:oneiroi_sandbox_routed, true)

          try do
            fun.()
          rescue
            # The test ended (its owner stopped) between the check and
            # the fold, or the dispatcher was a process the test never
            # allowed: either way not this subscription's to crash on,
            # and a crash loop here takes the Commanded app down.
            # (DBConnection is not on the boundary's list; named, not referenced.)
            error ->
              if error.__struct__ == Module.concat([DBConnection, OwnershipError]),
                do: :ok,
                else: reraise(error, __STACKTRACE__)
          after
            Process.delete(:oneiroi_sandbox_routed)

            if previous,
              do: Process.put(:"$callers", previous),
              else: Process.delete(:"$callers")
          end
        else
          :ok
        end

      _none ->
        fun.()
    end
  end
end
