defmodule Oneiroi.Seshat.MigrationMark do
  @moduledoc """
  The citation migration's marks (seshat#150), in
  `seshat_citation_migration`: a row a scope (asked, accepted, declined,
  migrated) and one for the platform once every scope is done. Kept
  apart from `Oneiroi.Seshat.CitationMigration`, which writes through
  the library, so the refusal at write (`Oneiroi.Seshat.AtWrite`) reads
  the mark without depending on what it gates.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.PathHistory

  @platform {"platform", "all"}

  @doc """
  Whether the migration is done: for `:platform`, every scope run or
  kept (the mark `CitationMigration.run_all/1` leaves); for a
  repository, migrated or, for a resident, declined.
  """
  @spec done?(tuple() | :platform) :: boolean()
  def done?(:platform), do: match?(%{state: "migrated"}, row(@platform))

  def done?(repo) do
    case row(PathHistory.key(repo)) do
      %{state: state} -> state in ["migrated", "declined"]
      nil -> false
    end
  end

  @doc "A scope's row by its key (`PathHistory.key/1`, or the platform's), or nil."
  @spec row({String.t(), String.t()}) :: map() | nil
  def row({kind, id}) do
    Scope.platform(fn ->
      Repo.one(
        from(m in "seshat_citation_migration",
          where: m.scope_kind == ^kind and m.scope_id == ^id,
          select: %{
            state: m.state,
            strings: m.strings,
            report: m.report,
            commit: m.commit,
            note: m.note,
            asked_at: m.asked_at,
            answered_at: m.answered_at,
            migrated_at: m.migrated_at
          }
        )
      )
    end)
  end

  @doc "A scope's row written in `state`, with `fields`."
  @spec put({String.t(), String.t()}, String.t(), keyword()) :: :ok
  def put({kind, id}, state, fields) do
    row =
      Map.merge(
        %{scope_kind: kind, scope_id: id, state: state, strings: %{}, report: %{}},
        Map.new(fields)
      )

    Scope.platform(fn ->
      Repo.insert_all("seshat_citation_migration", [row],
        on_conflict: {:replace, [:state | Keyword.keys(fields)]},
        conflict_target: [:scope_kind, :scope_id]
      )
    end)

    :ok
  end
end
