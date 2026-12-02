defmodule Oneiroi.DataCase do
  @moduledoc """
  Sandbox-checked-out database tests (conventions §9). Async by default;
  a test that drives Commanded's projectors, which write from their own
  processes, takes `async: false` and the shared sandbox so the
  projector's connection is the test's.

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

  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      alias Oneiroi.Repo
      import Oneiroi.DataCase

      import Oneiroi.StatementBudget,
        only: [assert_statements: 2, count_statements: 1, statements: 1]
    end
  end

  setup tags do
    # A test of real model calls (the rehearsal on OpenRouter) holds its
    # connection past the sandbox's 120 s default; it names its own.
    pid =
      Sandbox.start_owner!(Oneiroi.Repo,
        shared: not tags[:async],
        ownership_timeout: tags[:ownership_timeout] || 120_000
      )

    on_exit(fn -> Sandbox.stop_owner(pid) end)

    # SPIKE (refactor A4): every projector upserts its one row in
    # `projection_versions`; two async tests' open transactions upserting
    # the same projector's row would wait on each other's row lock until
    # one test ended. A temporary table of the same shape, made inside
    # this test's transaction, shadows it on this connection alone (temp
    # schemas come first on the search path) and goes with the rollback.
    if tags[:async] do
      # The model catalog is the platform's one list, refreshed whole by
      # fixtures (delete, insert): shadowed the same way, seeded with what
      # the shared table holds, so two tests' refreshes never meet.
      for {table, copy?} <- [{"projection_versions", false}, {"nisaba_model", true}] do
        shadow =
          "CREATE TEMPORARY TABLE #{table} (LIKE public.#{table} INCLUDING ALL)"

        Ecto.Adapters.SQL.query!(Oneiroi.Repo, shadow, [], oneiroi_unscoped: true)

        if copy?,
          do:
            Ecto.Adapters.SQL.query!(
              Oneiroi.Repo,
              "INSERT INTO #{table} SELECT * FROM public.#{table}",
              [],
              oneiroi_unscoped: true
            )
      end
    end

    :ok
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
end
