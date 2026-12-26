defmodule Oneiroi.DataCase do
  @moduledoc """
  Sandbox-checked-out database tests (conventions §9). Async by default,
  projectors and handlers included: their writes land on the test's own
  connection (`sandbox/1`, `Oneiroi.SandboxCallers`, conventions §17). A
  test that cannot run async says why on its `use` line.

  Every test runs under a scope, because an unscoped query is refused
  (`Oneiroi.Repo`): the platform scope by default, which sees every row,
  so a test that asserts tenancy sets the narrower scope it means.
  """
  use ExUnit.CaseTemplate

  # Its own boundary, as `Oneiroi.Fixtures` is, so the fixtures can call
  # its drain and the core never depends on it.
  use Boundary,
    top_level?: true,
    deps: [Oneiroi, Ecto.Adapters.SQL, Ecto.Adapters.SQL.Sandbox, Oban]

  import ExUnit.Assertions

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.SandboxCallers

  using do
    quote do
      alias Oneiroi.Repo
      import Oneiroi.DataCase

      import Oneiroi.StatementBudget,
        only: [assert_statements: 2, count_statements: 1, statements: 1]
    end
  end

  setup tags do
    sandbox(tags)
  end

  @doc """
  Checks the sandbox out for a test (conventions §9, §17); every case
  template's setup calls it, `OneiroiWeb.ConnCase` and
  `OneiroiWeb.ChannelCase` included.

  A sync test gets the shared sandbox, so every process reaches its
  connection. An async test gets its own, and three things more:

  - it is registered with `Oneiroi.SandboxCallers`, so its dispatches
    fold strong subscriptions, and the eventual ones they await, inline,
    and every other eventual subscription folds its events on its
    connection (apsu#47);
  - `projection_versions` is shadowed by a temporary table of the same
    shape: every projector upserts its one row there, and two tests'
    open transactions upserting one row wait on each other's lock until
    one test ends. A temporary table, made inside the test's transaction,
    shadows the shared one on this connection alone (temporary schemas
    come first on the search path) and goes with the rollback;
  - `nisaba_model`, the platform's one model catalog, is shadowed the
    same way, seeded from the shared table: fixtures refresh it whole
    (delete, insert), and two tests' refreshes met the same locks.
  """
  def sandbox(tags) do
    # A test of real model calls (the rehearsal on OpenRouter) holds its
    # connection past the sandbox's 120 s default; it names its own.
    pid =
      Sandbox.start_owner!(Oneiroi.Repo,
        shared: not tags[:async],
        ownership_timeout: tags[:ownership_timeout] || 120_000
      )

    on_exit(fn -> Sandbox.stop_owner(pid) end)

    if tags[:async] do
      test = self()
      :ok = SandboxCallers.register_async(test)
      on_exit(fn -> SandboxCallers.unregister_async(test) end)
      # Identical tool lists across turns would otherwise contend on the global digest.
      Enum.each(
        [
          {"projection_versions", false},
          {"nisaba_model", true},
          {"brain_surface_snapshot", false}
        ],
        &shadow/1
      )
    end

    :ok
  end

  defp shadow({table, copy?}) do
    SQL.query!(
      Oneiroi.Repo,
      "CREATE TEMPORARY TABLE #{table} (LIKE public.#{table} INCLUDING ALL)",
      [],
      oneiroi_unscoped: true
    )

    if copy?,
      do:
        SQL.query!(
          Oneiroi.Repo,
          "INSERT INTO #{table} SELECT * FROM public.#{table}",
          [],
          oneiroi_unscoped: true
        )
  end

  @doc """
  Sets settings for this test and the processes working for it (its
  `$callers`: tasks, a drained job, a projector folding its event, its
  brain session), never for the tests running beside it (conventions
  §17). `changes` maps `{slug, key}` to the value; cleared when the test
  ends.
  """
  def configure(changes) when is_map(changes) do
    if Application.get_env(:oneiroi, :sandbox_callers, false) do
      test = self()
      :ok = Oneiroi.Config.override(test, changes)
      on_exit({__MODULE__, :configure}, fn -> Oneiroi.Config.clear_override(test) end)
      :ok
    else
      # The async suite off (apsu#47): every file that sets a setting runs
      # sync, and the processes working for a test (its brain session, a
      # handler folding its event) no longer carry its `$callers`, so the
      # setting is the store's own for the test's length, as before
      # conventions §17, and put back when it ends.
      values = :persistent_term.get({Oneiroi.Config, :values})
      on_exit(fn -> :persistent_term.put({Oneiroi.Config, :values}, values) end)
      :persistent_term.put({Oneiroi.Config, :values}, Map.merge(values, changes))
      :ok
    end
  end

  @doc """
  `configure/1` given the whole store as a test built it, from the
  values it read (`Map.put(values, key, value)`): sets the keys that
  differ from the store's.
  """
  def configure_values(values) when is_map(values) do
    stored = :persistent_term.get({Oneiroi.Config, :values})

    configure(
      for {key, value} <- values, Map.get(stored, key) != value, into: %{}, do: {key, value}
    )
  end

  @doc """
  Drains `queue` and asserts no job failed or was discarded, returning
  Oban's counts. `opts` go to `Oban.drain_queue/1` (`with_recursion:`,
  `with_scheduled:`); safety is off, so a raise surfaces here.

  A worker takes the platform scope and keeps it on the draining
  process; the scope is cleared after every drain, so a later call with
  no scope of its own raises here as it does in production rather than
  passing on the leak (`CLAUDE.md`, "Under the sandbox a
  transaction-local `set_config` outlives its savepoint").
  """
  def drain(queue, opts \\ []) do
    result = Oban.drain_queue([queue: queue, with_safety: false] ++ opts)
    Process.delete(:oneiroi_scope)
    assert %{failure: 0, discard: 0} = result
    result
  end

  @doc """
  Reads `read` until `done?` holds of its value, every 20 ms for up to
  three seconds, and returns the last value read: the caller asserts on
  it, so a value that never settles fails there with what it was.
  `done?` defaults to a value that is neither `nil`, `false` nor `[]`.
  """
  def eventually(read, done? \\ &settled?/1), do: eventually(read, done?, 150)

  defp eventually(read, done?, tries) do
    value = read.()

    if done?.(value) or tries == 0 do
      value
    else
      Process.sleep(20)
      eventually(read, done?, tries - 1)
    end
  end

  defp settled?(value), do: value not in [nil, false, []]

  @doc """
  The brain's turn tasks this test started: the children of the global
  `:brain_turns` supervisor whose `$callers` reach the test process,
  which a session takes from its caller under the suite
  (`Oneiroi.SandboxCallers`). A turn another test started, or one an
  earlier file left running, is not this test's, so an assertion on the
  supervisor's whole list races every other test's turns.
  """
  def own_turns do
    me = self()

    for pid <- Task.Supervisor.children(:brain_turns),
        callers = callers_of(pid),
        me in callers,
        do: pid
  end

  defp callers_of(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dictionary} -> Keyword.get(dictionary, :"$callers", [])
      nil -> []
    end
  end
end
