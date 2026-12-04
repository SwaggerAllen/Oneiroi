defmodule Oneiroi.Kvasir.Executor do
  @moduledoc """
  Runs a registered operation (db-access-consent §4.1, kvasir#5): inside
  a transaction of its own, under the resident's row-level scope, made
  READ ONLY and switched to `kvasir_reader` (no BYPASSRLS, SELECT on the
  registry's relations alone) before the operation's SQL runs, and
  rolled back after it: nothing it does can write, and nothing it set
  outlives it. Even a wrong operation implementation cannot write
  (T-V4). An operation that raises is an evaluation failure, which is
  content (§5.7): the buffer holds it, and nothing outside says so.
  """

  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "Whether the application can take the reader's role: checked at validation, before any mint."
  @spec reader?() :: boolean()
  def reader?, do: Independence.within(:custody, &checked/0)

  defp checked do
    Scope.platform(fn ->
      case Repo.query(
             "SELECT pg_has_role(current_user, 'kvasir_reader', 'MEMBER') " <>
               "AND NOT rolbypassrls FROM pg_roles WHERE rolname = 'kvasir_reader'"
           ) do
        {:ok, %{rows: [[true]]}} -> true
        _ -> false
      end
    end)
  end

  @doc "The evaluated outcome: `{:ok, rows}`, or `{:failed, \"evaluation_failed\"}`."
  @spec run(module(), map()) :: {:ok, [map()]} | {:failed, String.t()}
  def run(op, req) do
    # A savepoint of its own, rolled back whatever happens: Ecto's
    # nested transaction is no savepoint, and its rollback would take
    # the scope's whole transaction with it. Rolling back to the
    # savepoint undoes the read-only mode and the role (they were set
    # LOCAL after it) and recovers a transaction the operation aborted.
    Scope.resident(req.resident, fn ->
      Repo.query!("SAVEPOINT kvasir_executor")

      try do
        Repo.query!("SET LOCAL transaction_read_only = on")
        Repo.query!("SET LOCAL ROLE kvasir_reader")

        case op.run(req) do
          {:ok, rows} when is_list(rows) -> {:ok, rows}
          _other -> {:failed, "evaluation_failed"}
        end
      rescue
        # Caught and kept nowhere: what failed is content (§5.7, §5.8).
        error ->
          _ = Error.caught(:kvasir_evaluation_failed, :kvasir_executor_raised, error)
          {:failed, "evaluation_failed"}
      after
        Repo.query!("ROLLBACK TO SAVEPOINT kvasir_executor")
        Repo.query!("RELEASE SAVEPOINT kvasir_executor")
      end
    end)
  end
end
