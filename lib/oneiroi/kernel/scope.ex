defmodule Oneiroi.Scope do
  @moduledoc """
  The tenancy scope every query runs under (conventions §12, spec §2.2).

  Three scopes: `{:resident, id}`, `{:account, id}` and `:platform`. The
  scope is set in two places that must agree: on the connection, as
  transaction-local settings the row-level policies read
  (`current_setting('oneiroi.scope')`, `oneiroi.resident_id`,
  `oneiroi.account_id`), and on the process, which is what
  `Oneiroi.Repo.prepare_query/3` checks so an unscoped read is refused
  before it reaches the database. The database is the enforcement; the
  process check is the early, legible failure.

  `:platform` is the cross-tenant scope. Every policy admits it, so a job
  that walks every resident takes it explicitly and is named in its
  system doc; the projectors take it by construction (`Oneiroi.Projection`).
  There is no scope that reads nothing and no default: a process with no
  scope set cannot query at all.
  """

  require Ecto.Query

  # `Oneiroi.Repo` reads this key by the same literal; see its comment.
  @key :oneiroi_scope
  # What the connection holds, `{repo, scope}`, kept only while a
  # transaction this module opened is open in this process, on that
  # repo (the process's dynamic repo, which Kvasir's pools move): `:unset`
  # before its first scope, moved by every `set_on_connection/2` on the
  # Repo, and gone when that transaction ends (apsu#69).
  @held :oneiroi_scope_held
  # When the transaction this module opened in this process began, in
  # monotonic milliseconds, kept while it is open: a bounded read counts
  # its checkout's time from it (apsu#97).
  @since :oneiroi_scope_since

  @type t :: {:resident, String.t()} | {:account, String.t()} | :platform

  @doc """
  Runs `fun` under `scope`, in a transaction, restoring the previous
  scope after: on the process, and, when this run was nested inside a
  transaction that holds one, on the connection too.

  The connection half is the bleed's third cause (kumbukumbu#126). A
  nested run joins the outer transaction, and a transaction-local
  `set_config` holds until that transaction ends. So a
  `Scope.platform/1` inside a `Scope.resident/2` (the citation pattern's
  first build reads every resident's kinds) left the rest of the
  resident's transaction reading and writing every resident's rows, and
  a `Scope.resident/2` for one resident inside another's left the rest
  reading hers.

  Inside a transaction a scope opened (this one or `batch/1`), the
  process keeps what the connection holds, and a nested run whose scope
  the connection already holds sets nothing (apsu#69): a request read
  under one transaction pays the scope's statements once per change of
  scope, not once per query. Anywhere else (no transaction, or one this
  module did not open) every run sets its scope, as before.
  """
  @spec run(t(), (-> result), keyword()) :: result when result: term()
  def run(scope, fun, opts \\ []) when is_function(fun, 0) do
    validate!(scope)
    previous = Process.get(@key)
    put(scope)

    try do
      result =
        opened(
          fn ->
            {:ok, _} = held_or_set(scope)
            fun.()
          end,
          opts
        )

      if previous != nil and previous != scope and Oneiroi.Repo.in_transaction?(),
        do: {:ok, _} = set_on_connection(Oneiroi.Repo, previous)

      result
    after
      restore(previous)
    end
  end

  @doc """
  Runs `fun` in one transaction that sets no scope of its own
  (apsu#69): every `run/3` inside it joins it, and sets the connection
  only when its scope is not the one the connection already holds. The
  process scope is left as it was, so a query inside `fun` that no
  `run/3` scopes is refused as anywhere. Inside a transaction already
  open, `fun` joins it.
  """
  @spec batch((-> result)) :: result when result: term()
  def batch(fun) when is_function(fun, 0), do: opened(fun, [])

  @doc "`batch/1` with the transaction's options (a bounded checkout's `timeout:`, kumbukumbu#251)."
  @spec batch((-> result), keyword()) :: result when result: term()
  def batch(fun, opts) when is_function(fun, 0) and is_list(opts), do: opened(fun, opts)

  # `fun` in a transaction: joining the one this module opened on this
  # repo, or opening (or joining another's) and keeping what the
  # connection holds until it ends. Tracking from `:unset` on a
  # transaction opened elsewhere is safe: until a run here sets a scope,
  # nothing is taken as held.
  defp opened(fun, opts) do
    repo = Oneiroi.Repo.get_dynamic_repo()
    outer = Process.get(@held)
    joined = match?({^repo, _}, outer)
    began = Process.get(@since)

    try do
      Oneiroi.Repo.transaction(
        fn ->
          unless joined do
            Process.put(@held, {repo, :unset})
            Process.put(@since, System.monotonic_time(:millisecond))
          end

          fun.()
        end,
        opts
      )
      |> case do
        {:ok, result} -> result
        {:error, reason} -> raise "scoped transaction failed: #{inspect(reason)}"
      end
    after
      unless joined do
        put_back(@held, outer)
        put_back(@since, began)
      end
    end
  end

  @doc """
  When the transaction this module opened in this process began, in
  `System.monotonic_time(:millisecond)`, or nil outside one: its
  checkout's start, from which a bounded read counts (apsu#97).
  """
  @spec since() :: integer() | nil
  def since, do: Process.get(@since)

  defp put_back(key, nil), do: Process.delete(key)
  defp put_back(key, outer), do: Process.put(key, outer)

  # The scope set on the connection unless the transaction this module
  # opened already holds it there.
  defp held_or_set(scope) do
    if Process.get(@held) == {Oneiroi.Repo.get_dynamic_repo(), scope},
      do: {:ok, scope},
      else: set_on_connection(Oneiroi.Repo, scope)
  end

  @doc "`run/2` under the resident's scope."
  @spec resident(String.t(), (-> result)) :: result when result: term()
  def resident(id, fun), do: run({:resident, id}, fun)

  @doc "`run/2` under the account's scope."
  @spec account(String.t(), (-> result)) :: result when result: term()
  def account(id, fun), do: run({:account, id}, fun)

  @doc "`run/2` under the platform scope: every row, by name, in a reviewed call."
  @spec platform((-> result)) :: result when result: term()
  def platform(fun), do: run(:platform, fun)

  @doc "`platform/1` with the transaction's options (a long copy's `timeout:`, sima-qian#72)."
  @spec platform((-> result), keyword()) :: result when result: term()
  def platform(fun, opts), do: run(:platform, fun, opts)

  @doc """
  The tenant predicate on a query's first binding, from the scope the
  process holds (apsu#80): `where: ^tenant(), where: ...`.

  The row policy is a disjunction (`platform OR resident_id = ...`),
  never an index condition, so a query that leaves the tenant to it
  reads every tenant's rows. Under a resident's scope this names her
  (`resident_id`), and under an account's the account (`account_id`):
  exactly the rows the policy already admits, said where the planner can
  use them. `column` is the table's tenant column, `:both` for a table
  carrying both (the scope picks). Any other scope, the platform's among
  them, adds nothing and leaves the rows to the policy, as before.
  """
  @spec tenant(:resident_id | :account_id | :both) :: Ecto.Query.dynamic_expr()
  def tenant(column \\ :resident_id) do
    case {column, current()} do
      {column, {:resident, id}} when column in [:resident_id, :both] ->
        Ecto.Query.dynamic([x], x.resident_id == type(^id, :binary_id))

      {column, {:account, id}} when column in [:account_id, :both] ->
        Ecto.Query.dynamic([x], x.account_id == type(^id, :binary_id))

      _other ->
        Ecto.Query.dynamic(true)
    end
  end

  @doc "The scope the current process holds, or `nil`."
  @spec current() :: t() | nil
  def current, do: Process.get(@key)

  @doc "Sets the process scope without a transaction (a long-lived worker's init)."
  @spec put(t()) :: :ok
  def put(scope) do
    validate!(scope)
    Process.put(@key, scope)
    :ok
  end

  @doc """
  Sets the scope on the connection for the rest of the transaction.

  `set_config(..., true)` is transaction-local, so a scope cannot outlive
  the transaction that set it, and a pooled connection returns to the pool
  with no scope at all.
  """
  @spec set_on_connection(module(), t()) :: {:ok, t()}
  def set_on_connection(repo, scope) do
    validate!(scope)
    {kind, resident, account} = settings(scope)

    repo.query!(
      "SELECT set_config('oneiroi.scope', $1, true), set_config('oneiroi.resident_id', $2, true), " <>
        "set_config('oneiroi.account_id', $3, true)",
      [kind, resident, account]
    )

    held(repo, scope)
    {:ok, scope}
  end

  # What the connection now holds, kept when a transaction this module
  # opened on the process's repo is open.
  defp held(Oneiroi.Repo, scope) do
    repo = Oneiroi.Repo.get_dynamic_repo()
    if match?({^repo, _}, Process.get(@held)), do: Process.put(@held, {repo, scope})
  end

  defp held(_repo, _scope), do: nil

  defp settings({:resident, id}), do: {"resident", id, ""}
  defp settings({:account, id}), do: {"account", "", id}
  defp settings(:platform), do: {"platform", "", ""}

  defp restore(nil), do: Process.delete(@key)
  defp restore(scope), do: Process.put(@key, scope)

  defp validate!({:resident, id}) when is_binary(id), do: :ok
  defp validate!({:account, id}) when is_binary(id), do: :ok
  defp validate!(:platform), do: :ok
  defp validate!(other), do: raise(ArgumentError, "not a scope: #{inspect(other)}")
end
