defmodule Oneiroi.Seshat.Citations.RewriteMaps do
  @moduledoc """
  The maps a rewrite records (seshat#149): every string a migration
  (seshat#150), an import (sima-qian#88) or a server rename (apsu#64)
  rewrote in a scope's repository, each line `old`, `new`, `file`,
  `line`, the rewrite's `commit`, its `act` and `by` whom, in
  `seshat_rewrite_map`. A rewrite changes an occurrence's string, not
  the occurrence: the binding reads the map so a string that first
  appeared in a rewrite's commit takes its moment from the map's old
  string (`old_string/4`), and from that string's own map if it too was
  a rewrite. The maps are part of the record.

  A scope is a repository's key as the identity tables hold it
  (`PathHistory.key/1`): `{"resident", id}`, `{"household", id}`,
  `{"workspace", id}`.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.PathHistory

  @acts ~w(migration import rename)

  @doc "The acts a map may record."
  @spec acts() :: [String.t()]
  def acts, do: @acts

  @doc """
  Records a rewrite's map: `repo` the repository (`{:resident, id}`,
  `{:household, id}` or a succession workspace's repository), `commit` the rewrite's
  commit, `entries` each `%{old, new, file, line}`, `act` one of
  `acts/0`, `by` the actor's name. Answers how many lines were recorded.
  """
  @spec record(tuple(), String.t(), [map()], String.t(), String.t()) :: non_neg_integer()
  def record(repo, commit, entries, act, by)
      when is_binary(commit) and act in @acts and is_binary(by) do
    {kind, id} = PathHistory.key(repo)
    now = Clock.now()

    rows =
      Enum.map(entries, fn e ->
        %{
          scope_kind: kind,
          scope_id: id,
          file: e.file,
          line: Map.get(e, :line),
          old: e.old,
          new: e.new,
          commit: commit,
          act: act,
          by: by,
          at: now
        }
      end)

    {n, _} = Scope.platform(fn -> Repo.insert_all("seshat_rewrite_map", rows) end)
    n
  end

  @doc """
  The old string a rewrite at `commit` (full or a prefix either way)
  replaced with `new` in `file`, or nil when no map says it did.
  """
  @spec old_string(tuple(), String.t(), String.t(), String.t()) :: String.t() | nil
  def old_string(repo, file, commit, new) do
    {kind, id} = PathHistory.key(repo)

    Scope.platform(fn ->
      from(m in "seshat_rewrite_map",
        where: m.scope_kind == ^kind and m.scope_id == ^id and m.file == ^file and m.new == ^new,
        select: %{old: m.old, commit: m.commit},
        order_by: m.id
      )
      |> Repo.all()
    end)
    |> Enum.find_value(fn m -> if same?(m.commit, commit), do: m.old end)
  end

  @doc "A scope's map, every line, oldest first: what a resident reads of her own and an export carries."
  @spec all(tuple()) :: [map()]
  def all(repo) do
    {kind, id} = PathHistory.key(repo)

    Scope.platform(fn ->
      Repo.all(
        from(m in "seshat_rewrite_map",
          where: m.scope_kind == ^kind and m.scope_id == ^id,
          order_by: m.id,
          select: %{
            file: m.file,
            line: m.line,
            old: m.old,
            new: m.new,
            commit: m.commit,
            act: m.act,
            by: m.by,
            at: m.at
          }
        )
      )
    end)
  end

  defp same?(a, b), do: String.starts_with?(a, b) or String.starts_with?(b, a)
end
