defmodule Oneiroi.Seshat.Citations.HouseIdentity do
  @moduledoc """
  What a house's (or a succession workspace's) commit records of
  identity (seshat#143, #144), called by the household's one commit
  (`Household.Files.commit/4`) once the commit has landed, with the
  repository as it stood before it:

  - **Lineages and the path history.** A house document created by the
    commit is a new lineage, `written` at its path; one the commit
    deletes ends, `removed`. A task index move is recorded separately
    by recovery (seshat/citations#20). A
    document from before this build has no lineage until the identity
    rebuild gives it one from the repository's history; a removal of one
    records nothing here.
  - **Copies.** A house document whose front matter names a `source:`
    (`<slug>:<path>@<commit>`: a promotion's copy, seshat#99, or a post
    or an edit whose words came from her file, #84) gets a `copied_from`
    edge naming her lineage at that commit, when her history places it,
    and the commit; each new source a new edge. No citation follows one.
  - **Occurrences.** Every citation in a document or a thread post the
    commit wrote is kept as its file's occurrences in the house's own
    citing scope; no edge is minted and nothing enters a library index
    (seshat#58).

  A failure here is logged, never the commit's: the words have landed.
  """

  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Binding
  alias Oneiroi.Seshat.Citations.CitationTable
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Citations.Occurrences
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.TaskMove
  alias Oneiroi.Seshat.Citations.WorkspacePort
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Tables
  defp workspace, do: WorkspacePort.impl()

  @doc """
  Records the commit's identity: `repo` the repository's key, `before`
  its files before the commit (`%{path => sha}`), `changes` the commit's,
  `commit` its sha and `author` the name it was committed under.
  """
  @spec record(tuple(), map(), list(), String.t(), map() | String.t() | nil) :: :ok
  def record({kind, _id} = repo, before, changes, commit, author)
      when kind in [:household, :workspace] and is_binary(commit) do
    now = Clock.now()
    {scope_kind, scope_id} = PathHistory.key(repo)

    Scope.platform(fn ->
      # The lineages first, then the occurrences, so a citation of a
      # document the same commit wrote binds to it.
      Enum.each(changes, &change(repo, {scope_kind, scope_id}, before, &1, commit, author, now))
      cite(repo, {scope_kind, scope_id}, changes, commit, now)
    end)

    :ok
  rescue
    e ->
      error = Error.caught(:seshat_identity_unrecorded, :seshat_house_identity_record, e)

      Logger.error(
        "seshat: a house commit's identity was not recorded",
        [component: "seshat"] ++ Oneiroi.Error.metadata(error)
      )

      :ok
  end

  def record(_repo, _before, _changes, _commit, _author), do: :ok

  defp change(repo, scope, _before, {:delete, path, _base}, commit, author, now) do
    if document?(path) do
      case PathHistory.house_lineage(repo, path) do
        nil -> :ok
        lineage -> history(scope, path, lineage, "removed", commit, author, now)
      end
    end
  end

  defp change(repo, scope, before, change, commit, author, now) do
    {path, words} = put(change)

    if document?(path) do
      lineage =
        if Map.has_key?(before, path) do
          PathHistory.house_lineage(repo, path)
        else
          lineage = opening_lineage(scope, path, commit)
          history(scope, path, lineage, "written", commit, author, now)
          lineage
        end

      copied(repo, scope, lineage, path, words, commit, now)
    end
  end

  # The same id a fresh rebuild derives for the opening commit. Older
  # indexes keep the id recorded on their original row.
  defp opening_lineage({"household", id}, "tasks/" <> _ = path, commit),
    do: Lineages.mint("household/#{id}:#{path}@#{commit}", 1)

  defp opening_lineage(_, _, _), do: Ecto.UUID.generate()

  # Each citing file the commit wrote holds its occurrences; a string new
  # in it binds at this commit, its moment (seshat#145), once the
  # identity rebuild has bound the house (seshat#149); a carried one
  # keeps its binding.
  defp cite(repo, scope, changes, commit, now) do
    bind? = RebuildMark.done?(repo)

    Enum.each(changes, &cite_file(repo, scope, &1, commit, now, bind?))
  end

  defp cite_file(_repo, scope, {:delete, path, _base}, _commit, _now, _bind?) do
    if citing?(path), do: Tables.replace_house_references(scope, path, [])
  end

  defp cite_file(repo, scope, change, commit, now, bind?) do
    {path, words} = put(change)

    if citing?(path) and is_binary(words) do
      rows = occurrences(scope, path, words, commit, now)
      {to_bind, other} = Enum.split_with(rows, &(bind? or match?(%{path: "tasks/" <> _}, &1)))

      rows =
        case to_bind do
          [] ->
            other

          indexes ->
            Enum.sort_by(bind_new(repo, scope, path, indexes, commit, now) ++ other, & &1.ordinal)
        end

      Tables.replace_house_references(scope, path, rows)
    end
  end

  defp bind_new(repo, scope, path, rows, commit, now) do
    carried = scope |> Tables.house_references(path) |> MapSet.new(& &1.target)
    {fresh, kept} = Enum.split_with(rows, &(not MapSet.member?(carried, &1.target)))
    ctx = Binding.context(repo, scopes(repo, fresh))
    no_segments = fn ctx -> {ctx, []} end
    {_ctx, bound} = Binding.bind_rows(ctx, no_segments, fresh, moment: {:commit, commit, now})
    Enum.sort_by(bound ++ kept, & &1.ordinal)
  end

  @doc """
  The scopes a house's occurrences name, to their repositories: the
  house's own name and each member's slug a row names (seshat#145's
  binding, here and in the identity rebuild).
  """
  @spec scopes(tuple(), [map()]) :: map()
  def scopes(repo, rows) do
    own = own_name(repo)

    rows
    |> Enum.map(& &1.slug)
    |> Enum.uniq()
    |> Enum.reduce(%{}, fn
      ^own, acc ->
        Map.put(acc, own, repo)

      slug, acc ->
        case String.contains?(slug, "/") or member(repo, slug) do
          id when is_binary(id) -> Map.put(acc, slug, {:resident, id})
          _other -> acc
        end
    end)
  end

  defp own_name({:household, id}) do
    case workspace().house(id) do
      %{slug: slug} when is_binary(slug) -> "house/" <> slug
      _other -> "house"
    end
  end

  defp own_name({_succession, id}) do
    case workspace().succession(id) do
      %{slug: slug} when is_binary(slug) -> "succession/" <> slug
      _other -> nil
    end
  end

  # A house's own file names its own queue by a task's short form
  # (seshat/citations#3); a succession's names none.
  defp house_name("household", id) do
    case workspace().house(id) do
      %{slug: slug} when is_binary(slug) -> slug
      _other -> nil
    end
  end

  defp house_name(_kind, _id), do: nil

  defp put({:create, path, words}), do: {path, words}
  defp put({:put, path, words, _base}), do: {path, words}

  defp history({kind, id}, path, lineage, event, commit, author, now) do
    Tables.insert_house_path_history([
      %{
        scope_kind: kind,
        scope_id: id,
        path: path,
        lineage: lineage,
        event: event,
        commit: commit,
        author: author_name(author),
        at: if(String.starts_with?(path, "tasks/"), do: %{now | microsecond: {0, 6}}, else: now)
      }
    ])
  end

  defp author_name(%{name: name}), do: name
  defp author_name(name) when is_binary(name), do: name
  defp author_name(_none), do: nil

  # ---- copies ----

  defp copied(_repo, _scope, nil, _path, _words, _commit, _now), do: :ok

  defp copied(repo, {kind, id}, lineage, path, words, commit, now) do
    with source when is_binary(source) <- source(words),
         {:ok, slug, from, at} when is_binary(at) <- Ref.parse_housemate(source),
         false <- copied_already?({kind, id}, lineage, from, at) do
      resident = member(repo, slug)

      Tables.insert_copy(%{
        scope_kind: kind,
        scope_id: id,
        lineage: lineage,
        path: path,
        commit: commit,
        act: act(path),
        source_scope_kind: "resident",
        source_scope_id: resident || slug,
        source_lineage: resident && source_lineage(resident, from, at),
        source_path: from,
        source_commit: at,
        at: now
      })
    end

    :ok
  end

  # A refresh at the same source is no new copy.
  defp copied_already?(scope, lineage, from, at),
    do:
      scope
      |> Tables.copies(lineage)
      |> Enum.any?(&(&1.source_path == from and &1.source_commit == at))

  defp act("shared/" <> _), do: "promotion"
  defp act(_path), do: "copy"

  defp source(words) when is_binary(words) do
    case Regex.run(~r/\A---\n(?:.*\n)*?source: (\S+)\n(?:.*\n)*?---\n/, words) do
      [_, source] -> source
      nil -> nil
    end
  end

  defp source(_none), do: nil

  # Her lineage at the source's commit, when her history places it.
  defp source_lineage(resident_id, path, at) do
    case PathHistory.lineage_at(resident_id, path, at) do
      {:ok, lineage} -> lineage
      _unplaced -> nil
    end
  end

  @doc false
  # The member whose slug the source names: the house's, or the
  # workspace's roster.
  def member({:household, id}, slug), do: id |> workspace().house() |> members() |> slug_of(slug)

  def member({_succession, id}, slug) do
    case workspace().succession(id) do
      %{} = w -> w |> members() |> slug_of(slug)
      nil -> nil
    end
  end

  defp members(%{members: members}), do: members
  defp members(_none), do: []

  defp slug_of(members, slug) do
    Enum.find_value(members, fn
      %{kind: kind, id: id} when kind in [:resident, "resident"] ->
        case AgathosDaimon.fetch(id) do
          {:ok, %{slug: ^slug}} -> id
          _other -> nil
        end

      _witness ->
        nil
    end)
  end

  # ---- occurrences ----

  @doc "A citing file's occurrences, as the house's commit records them (and the identity rebuild, for a file from before this build)."
  @spec occurrences(tuple(), String.t(), String.t(), String.t(), DateTime.t()) :: [map()]
  def occurrences({kind, id}, path, words, commit, now) do
    words
    |> CitationTable.extract(fn -> house_name(kind, id) end)
    |> Enum.map(fn occ ->
      occ
      |> Occurrences.fields()
      |> Map.merge(%{
        scope_kind: kind,
        scope_id: id,
        from_path: path,
        ordinal: occ.ordinal,
        commit: commit,
        recorded_at: now
      })
    end)
  end

  # ---- which files ----

  @doc "Whether a house's file is a document: a household kind's file that is no container."
  @spec document?(String.t()) :: boolean()
  def document?(path) do
    case Kinds.kind_of(path) do
      %{} = kind -> Map.get(kind, :household, false) and not Kinds.container?(kind)
      nil -> false
    end
  end

  @doc "Whether a house's file cites: a house document or a thread's post."
  @spec citing?(String.t()) :: boolean()
  def citing?(path),
    do:
      String.ends_with?(path, ".md") and
        (document?(path) or String.starts_with?(path, "threads/"))

  @doc "The commit's two ends and its occurrences land together. Failure leaves the job at record."
  def record_move(repo, move, commit, words) do
    scope = PathHistory.key(repo)
    history = TaskMove.rows(scope, move, commit)
    at = hd(history).at

    Scope.platform(fn ->
      Tables.insert_house_path_history(history)
      carried = Map.new(Tables.house_references(scope, move.old_path), &{&1.target, &1})

      rows =
        occurrences(scope, move.new_path, words, commit.commit, at)
        |> Enum.map(&carry(&1, carried))

      ctx = Binding.context(repo, scopes(repo, rows))

      {_ctx, bound} =
        Binding.bind_rows(ctx, &{&1, []}, rows, moment: {:commit, commit.commit, at})

      Tables.replace_house_references(scope, move.new_path, bound)
      Tables.replace_house_references(scope, move.old_path, [])
    end)
  end

  defp carry(row, carried) do
    case carried[row.target] do
      nil -> row
      was -> Map.merge(row, Map.take(was, [:binding, :moment, :identity]))
    end
  end
end
