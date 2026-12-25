defmodule Oneiroi.Seshat.Citations.MigrationMark do
  @moduledoc """
  The citation migration's marks (seshat#150), in
  `seshat_citation_migration`: a row a scope (asked, accepted, declined,
  migrated) and one for the platform once every scope is done. Kept
  apart from `Oneiroi.Seshat.Citations.CitationMigration`, which writes through
  the library, so the refusal at write (`Oneiroi.Seshat.Citations.AtWrite`) reads
  the mark without depending on what it gates.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.PathHistory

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

  @doc """
  A platform write's citation that would not have resolved for its
  owner (seshat#148's exemption): appended to the platform row's report
  under `platform_writes`, so the migration's report names it and
  nothing goes silent. Nothing is kept before the platform is marked.
  """
  @spec finding(map()) :: :ok
  def finding(finding) when is_map(finding) do
    {kind, id} = @platform

    Scope.platform(fn ->
      Repo.query!(
        """
        UPDATE seshat_citation_migration
           SET report = jsonb_set(report, '{platform_writes}',
                 coalesce(report->'platform_writes', '[]'::jsonb) || jsonb_build_array($3::jsonb))
         WHERE scope_kind = $1 AND scope_id = $2
        """,
        [kind, id, finding]
      )
    end)

    :ok
  end

  @doc "The platform writes' findings (`finding/1`), oldest first, each a map with string keys."
  @spec findings() :: [map()]
  def findings do
    case row(@platform) do
      %{report: %{"platform_writes" => found}} when is_list(found) -> found
      _none -> []
    end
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
