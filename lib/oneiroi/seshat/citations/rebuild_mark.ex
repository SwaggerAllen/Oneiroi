defmodule Oneiroi.Seshat.Citations.RebuildMark do
  @moduledoc """
  The mark the identity rebuild leaves (seshat#149): one row a scope it
  has bound (`{"resident", id}`, `{"household", id}`, `{"workspace",
  id}`), and one for the platform (`{"platform", "all"}`) once it has run
  over every scope, each with when it completed and its figures, in
  `seshat_identity_rebuild`. The order is fixed: the rebuild, then the
  migration (seshat#150), then the refusal at write (seshat#148), and
  both later stages check `done?/1` first. The index and a house's
  commit bind new occurrences only in a scope the rebuild has bound
  (`done?/1`): before it, a path's history is not whole, and nothing is
  bound or canonicalized before the rebuild has bound it.

  A scope whose history began after the platform's mark (a resident set
  up since) has no history from before this build, so the platform's
  mark covers it.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @platform {"platform", "all"}

  @doc "Whether the rebuild has bound `repo` (a repository's tuple, or `:platform` for every scope)."
  @spec done?(tuple() | :platform) :: boolean()
  def done?(:platform), do: mark(@platform) != nil
  def done?(repo), do: mark(key(repo)) != nil or done?(:platform)

  @doc "The mark the rebuild left for `repo` (or `:platform`): `%{completed_at, figures}`, or nil."
  @spec mark(tuple() | :platform) :: map() | nil
  def mark(:platform), do: mark(@platform)

  def mark({kind, id}) when is_binary(kind) do
    Scope.platform(fn ->
      Repo.one(
        from(m in "seshat_identity_rebuild",
          where: m.scope_kind == ^kind and m.scope_id == ^id,
          select: %{completed_at: m.completed_at, figures: m.figures}
        )
      )
    end)
  end

  def mark(repo), do: repo |> key() |> mark()

  @doc "Records that the rebuild has bound `repo` (or `:platform`), with its figures; a re-run records its own."
  @spec put(tuple() | :platform, map()) :: :ok
  def put(repo, figures) when is_map(figures) do
    {kind, id} = if repo == :platform, do: @platform, else: key(repo)

    Scope.platform(fn ->
      Repo.insert_all(
        "seshat_identity_rebuild",
        [%{scope_kind: kind, scope_id: id, completed_at: Clock.now(), figures: figures}],
        on_conflict: {:replace, [:completed_at, :figures]},
        conflict_target: [:scope_kind, :scope_id]
      )
    end)

    :ok
  end

  defp key({kind, id}) when is_atom(kind), do: {Atom.to_string(kind), to_string(id)}
  defp key({kind, id}) when is_binary(kind), do: {kind, to_string(id)}
end
