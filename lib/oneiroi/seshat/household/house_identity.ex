defmodule Oneiroi.Seshat.HouseIdentity do
  @moduledoc """
  What a house's (or a succession workspace's) commit records of
  identity (seshat#143, #144), called by the household's one commit
  (`Household.Files.commit/4`) once the commit has landed, with the
  repository as it stood before it:

  - **Lineages and the path history.** A house document created by the
    commit is a new lineage, `written` at its path; one the commit
    deletes ends, `removed`. The house has no move and no archive of a
    document, so nothing else gives a lineage a path or takes one. A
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
  alias Oneiroi.Seshat.CitationTable
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Occurrences
  alias Oneiroi.Seshat.PathHistory
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Workspace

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
      Enum.each(changes, &change(repo, {scope_kind, scope_id}, before, &1, commit, author, now))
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

    if citing?(path), do: Store.replace_house_references(scope, path, [])
  end

  defp change(repo, scope, before, change, commit, author, now) do
    {path, words} = put(change)

    if document?(path) do
      lineage =
        if Map.has_key?(before, path) do
          PathHistory.house_lineage(repo, path)
        else
          lineage = Ecto.UUID.generate()
          history(scope, path, lineage, "written", commit, author, now)
          lineage
        end

      copied(repo, scope, lineage, path, words, commit, now)
    end

    if citing?(path) and is_binary(words),
      do:
        Store.replace_house_references(scope, path, occurrences(scope, path, words, commit, now))
  end

  defp put({:create, path, words}), do: {path, words}
  defp put({:put, path, words, _base}), do: {path, words}

  defp history({kind, id}, path, lineage, event, commit, author, now) do
    Store.insert_house_path_history([
      %{
        scope_kind: kind,
        scope_id: id,
        path: path,
        lineage: lineage,
        event: event,
        commit: commit,
        author: author_name(author),
        at: now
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

      Store.insert_copy(%{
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
      |> Store.copies(lineage)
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

  # The member whose slug the source names: the house's, or the
  # workspace's roster.
  defp member({:household, id}, slug), do: id |> Workspace.house() |> members() |> slug_of(slug)

  defp member({_succession, id}, slug) do
    case Workspace.succession(id) do
      %Workspace{} = w -> w |> members() |> slug_of(slug)
      nil -> nil
    end
  end

  defp members(%Workspace{members: members}), do: members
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

  defp occurrences({kind, id}, path, words, commit, now) do
    words
    |> CitationTable.extract()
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

  # A house document: a household kind's file that is no container.
  defp document?(path) do
    case Kinds.kind_of(path) do
      %{} = kind -> Map.get(kind, :household, false) and not Kinds.container?(kind)
      nil -> false
    end
  end

  # A file whose words cite: a house document or a thread's post.
  defp citing?(path),
    do:
      String.ends_with?(path, ".md") and
        (document?(path) or String.starts_with?(path, "threads/"))
end
