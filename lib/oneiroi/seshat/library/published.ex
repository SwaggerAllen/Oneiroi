defmodule Oneiroi.Seshat.Library.Published do
  @moduledoc """
  Publishing (seshat/library#20, #21): a draft of a file made public to
  the household, one commit at a time, and taken back whole.

  **Per commit, explicit.** What is public is a commit of a file, never
  the file: a later draft is public only when it too is published, so
  nothing drifts public by default. While a file is published only a
  draft after the public one can be published; once it is unpublished,
  any draft of it can be.

  **What is a draft.** A commit that changed the author's words. A commit
  that changed only the platform's own front matter (the publication
  this module writes, `Oneiroi.Seshat.Library.PlatformMatter`) is the
  draft before it, so the front matter written at a publish never counts
  as a later draft, and naming it names the draft it marks.

  **Where it is recorded.** `DocumentPublished` and `DocumentUnpublished`
  on the library stream of the repository's resident, whoever acted; the
  rows `Oneiroi.Seshat.Library.Publications` reads, which every read of
  what is published goes through; and, readable in the file itself, the
  latest publication in the published file's front matter (`published:`,
  markdown files only), written by a recorded write after the publish
  and removed by one after an unpublish. The front matter names a
  commit, never a flag. The checks read the aggregate, the stream's own
  record, never the read copy.

  **Who publishes and unpublishes.** The resident her own files, never
  `human/` and never `books/`; a witness his own, in his name-folder,
  `human/<name>/` (seshat#81).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.Aggregate
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Library.Publications
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.SimaQian

  @app Oneiroi.Commanded
  @drafts 200
  @key "published"
  @marked ~w(.md .markdown)

  @doc """
  Publishes `path` at `commit` (a full sha or a prefix of one; none, its
  latest draft) in the resident's repository, with `note`. Answers the
  draft published, `recorded_late: true` when its read copy was behind
  the dispatch's wait, and `marked:` what became of its front matter:
  `:written`, `:not_markdown` (the rows alone hold it) or `:not_written`
  (the publication stands; the file says nothing of it yet).
  """
  def publish(resident_id, path, commit, note, %Actor{} = actor) do
    with {:ok, %{path: path, commit: sha} = draft} <- check(resident_id, path, commit, actor),
         at = Clock.now(),
         note = note(note),
         {:ok, late} <-
           recorded(dispatch_publish(resident_id, path, draft.held_at, sha, note, at, actor)) do
      {:ok,
       %{
         path: path,
         commit: sha,
         recorded_late: late,
         marked: mark(resident_id, path, publication(sha, at, actor, note), actor)
       }}
    end
  end

  @doc """
  Unpublishes the document `path` names: every commit of it published,
  at any path it has had, stops being her housemates' to read, and the
  file's `published:` front matter is removed. A path the document moved
  from names it too, as a citation of it does (seshat#145): the unpublish
  follows the lineage to where it is now. Answers `%{path, commit}`, the
  path it holds now and the commit that was public last, with
  `recorded_late` and `marked` as a publish's.
  """
  def unpublish(resident_id, path, note, %Actor{} = actor) do
    with {:ok, path} <- Kinds.normalize(resident_id, to_string(path)),
         :ok <- may_publish(resident_id, path, actor),
         {:ok, %{commit: sha}, lineage} <- current(resident_id, path),
         now = Publications.now(resident_id, lineage) || path,
         :ok <- may_publish(resident_id, now, actor),
         {:ok, late} <-
           recorded(dispatch_unpublish(resident_id, now, lineage, unpublish_note(note), actor)) do
      {:ok,
       %{path: now, commit: sha, recorded_late: late, marked: unmark(resident_id, now, actor)}}
    end
  end

  # The document's publication, on the stream's own record: the lineage
  # holding the path, or the one that last held it.
  defp current(resident_id, path) do
    lineage = Publications.lineage_for(resident_id, path)

    case Aggregate.publication(state(resident_id), path, lineage) do
      %{commit: _} = p ->
        {:ok, p, lineage}

      nil ->
        {:error,
         Error.new(:seshat_unpublish_not_published, :seshat_unpublish_none_current, path: path)}
    end
  end

  @doc """
  Every check `publish/5` makes, and nothing it writes: `{:ok, %{path,
  commit}}`, the draft a publish would publish, or the refusal it would
  give. The one statement of who may publish what (seshat/library#20),
  read by the publish and by the household reach read
  (seshat/household#8).
  """
  def check(resident_id, path, commit, %Actor{} = actor) do
    repo = {:resident, resident_id}

    with {:ok, path} <- Kinds.normalize(resident_id, to_string(path)),
         :ok <- may_publish(resident_id, path, actor),
         {:ok, history} <- history(resident_id, path),
         {:ok, i} <- named(history, commit, path),
         {:ok, d} <- draft_index(repo, history, i),
         :ok <- after_public(repo, history, d, public_commit(resident_id, path), path) do
      draft = Enum.at(history, d)
      {:ok, %{path: path, commit: draft.commit, held_at: Map.get(draft, :path, path)}}
    end
  end

  @doc "Every public commit in the resident's repository, oldest first: `%{path, commit, at, by, note}`, from the rows."
  def all(resident_id), do: Publications.public(resident_id)

  @doc "The commit public last of the document `path` names (its lineage's, seshat#145), or nil, from the rows."
  def latest(resident_id, path), do: Publications.latest(resident_id, path)

  @doc "The publication public last of the document `path` names, `%{path, commit, now, ...}`, `path` where the commit holds it, or nil."
  def latest_row(resident_id, path), do: Publications.latest_row(resident_id, path)

  @doc "The public commits of the document `path` names, oldest first, as `all/1` gives them."
  def of(resident_id, path), do: Publications.of(resident_id, path)

  @doc "Her documents published now, newest first, one a document at the path it holds now, `limit` from `offset`, and how many there are."
  def list(resident_id, offset, limit), do: Publications.current(resident_id, offset, limit)

  @doc """
  The draft `commit` of `path` is (seshat/library#20): the commit itself,
  or, for a commit that changed only the platform's front matter, the
  draft before it; `commit` itself when the file's history does not hold
  it. With `commit` nil, her latest draft, or nil when the file has none.
  """
  @spec draft_of(String.t(), String.t(), String.t() | nil) :: String.t() | nil
  def draft_of(resident_id, path, commit) do
    repo = {:resident, resident_id}

    with {:ok, history} <- history(resident_id, path),
         i when is_integer(i) <- index_of(history, commit),
         {:ok, d} <- draft_index(repo, history, i) do
      Enum.at(history, d).commit
    else
      _none -> commit
    end
  end

  @doc """
  The commit in `history` (a path's, newest first, each with its blob)
  that last changed the file's words: the newest, walked back over every
  commit whose words, the platform's front matter stripped, are its
  parent's. The one walk a publication's draft (seshat/library#20) and a
  house unit's revision (seshat/workspace#3) are read by. `{:ok, nil}`
  for an empty history; an unreadable blob is its error, never a guess.
  """
  @spec content_commit(term(), [map()]) :: {:ok, String.t() | nil} | {:error, term()}
  def content_commit(_repo, []), do: {:ok, nil}

  def content_commit(repo, history) do
    with {:ok, d} <- draft_index(repo, history, 0), do: {:ok, Enum.at(history, d).commit}
  end

  @doc """
  Her file's draft at its head (seshat/library#20): the newest commit of
  `path` that changed its words, for a copy's or a citation's recorded
  source, which a housemate opens at the published draft and never at a
  publication's own front-matter commit. `{:error, _}` for a file with no
  history or a blob that can't be read.
  """
  @spec head_draft(String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def head_draft(resident_id, path) do
    repo = {:resident, resident_id}

    with {:ok, history} <- history(resident_id, path),
         {:ok, sha} when is_binary(sha) <- content_commit(repo, history),
         do: {:ok, sha}
  end

  defp index_of(history, nil), do: if(history == [], do: nil, else: 0)
  # A commit named in full or by a prefix of seven or more, as a log
  # names it.
  defp index_of(history, sha) when byte_size(sha) >= 7 do
    sha = String.downcase(sha)
    Enum.find_index(history, &String.starts_with?(&1.commit, sha))
  end

  defp index_of(_history, _sha), do: nil

  # ---- who ----

  defp may_publish(resident_id, path, %Actor{kind: :resident, id: resident_id}) do
    cond do
      Kinds.kind_of(resident_id, path).kind == "human" ->
        {:error,
         Error.new(:seshat_publish_not_yours, :seshat_publish_not_yours_human, path: path)}

      # A book and her reading of it stay hers (seshat#98); the folder by
      # name, as Books would say it, without a call back into the library.
      String.starts_with?(path, "books/") ->
        {:error, Error.new(:seshat_book_private, :seshat_publish_book_private, path: path)}

      true ->
        :ok
    end
  end

  defp may_publish(resident_id, path, %Actor{kind: :witness, id: id}) do
    folder = Gaia.witness_folder(id)

    if resident_id in Gaia.witnessed_residents(id) and is_binary(folder) and
         String.starts_with?(path, "human/#{folder}/"),
       do: :ok,
       else:
         {:error,
          Error.new(:seshat_publish_not_yours, :seshat_publish_not_yours_witness, path: path)}
  end

  defp may_publish(_resident_id, path, _actor),
    do:
      {:error, Error.new(:seshat_publish_not_yours, :seshat_publish_not_yours_other, path: path)}

  # ---- which draft ----

  # The commits that changed the file, newest first, each with its blob,
  # across the document's moves (seshat#144): where a move brought it to
  # `path`, its history goes on at the path it came from, before the move
  # (the bytes travelled unchanged, seshat#39), so a draft published
  # there is the draft here and only a later one is after it.
  defp history(resident_id, path) do
    repo = {:resident, resident_id}

    case SimaQian.repo_history(repo, path, @drafts) do
      {:ok, [_ | _] = history} ->
        {:ok, moved_history(resident_id, repo, path, history)}

      _none ->
        {:error, Error.new(:seshat_no_such_document, :seshat_publish_no_drafts, path: path)}
    end
  end

  defp moved_history(resident_id, repo, path, history) do
    case Publications.moves_in(resident_id, Publications.lineage_for(resident_id, path), path) do
      [] -> history
      moves -> held(history) ++ came_from(repo, moves, oldest(held(history)))
    end
  end

  # Each earlier path, newest move first: its commits from before the
  # move (the move's own commit, at the old path, the file's removal),
  # as far back as its lineage held it there.
  defp came_from(_repo, [], _arrived), do: []
  defp came_from(_repo, _moves, nil), do: []

  defp came_from(repo, [from | rest], arrived) do
    case SimaQian.repo_history(repo, from, @drafts) do
      {:ok, there} ->
        before =
          there
          |> Enum.drop_while(&(&1.commit != arrived))
          |> Enum.drop(1)
          |> held()
          |> Enum.map(&Map.put(&1, :path, from))

        before ++ came_from(repo, rest, oldest(before))

      _unread ->
        []
    end
  end

  # The newest run of commits holding the file, up to one that removed it.
  defp held(history), do: Enum.take_while(history, &is_binary(&1[:blob]))

  defp oldest([]), do: nil
  defp oldest(history), do: List.last(history).commit

  defp named(history, commit, path) when is_binary(commit) and byte_size(commit) >= 7 do
    prefix = String.downcase(commit)

    case Enum.filter(Enum.with_index(history), fn {h, _i} ->
           String.starts_with?(h.commit, prefix)
         end) do
      [{_h, i}] ->
        {:ok, i}

      _none ->
        {:error,
         Error.new(:seshat_publish_no_such_draft, :seshat_publish_draft_absent,
           path: path,
           commit: commit
         )}
    end
  end

  defp named(_history, nil, _path), do: {:ok, 0}

  defp named(_history, commit, path),
    do:
      {:error,
       Error.new(:seshat_publish_no_such_draft, :seshat_publish_draft_short,
         path: path,
         commit: to_string(commit)
       )}

  # The draft a commit is: walked back over every commit whose words,
  # the platform's front matter stripped, are its parent's. A blob the
  # repository can't read is its fault, never a guess at the draft.
  defp draft_index(repo, history, i) do
    case Enum.at(history, i + 1) do
      nil ->
        {:ok, i}

      older ->
        with {:ok, here} <- words(repo, Enum.at(history, i)),
             {:ok, there} <- words(repo, older),
             do: walked(repo, history, i, here != nil and here == there)
    end
  end

  defp walked(repo, history, i, true), do: draft_index(repo, history, i + 1)
  defp walked(_repo, _history, i, false), do: {:ok, i}

  defp words(repo, %{blob: blob}) when is_binary(blob) do
    with {:ok, bytes} <- SimaQian.repo_blob(repo, blob), do: {:ok, PlatformMatter.strip(bytes)}
  end

  # A commit that removed the file holds no words.
  defp words(_repo, _entry), do: {:ok, nil}

  # While a file is published, only a draft after the one public (the
  # witness: "publish this draft" on a later one, "already published"
  # on that one or an earlier).
  defp after_public(_repo, _history, _d, nil, _path), do: :ok

  defp after_public(repo, history, d, public, path) do
    p =
      case index_of(history, public) do
        nil -> {:ok, length(history)}
        i -> draft_index(repo, history, i)
      end

    with {:ok, p} <- p, do: if(d < p, do: :ok, else: already(public, path))
  end

  defp already(public, path),
    do:
      {:error,
       Error.new(:seshat_publish_already, :seshat_publish_not_after,
         path: path,
         published: String.slice(public, 0, 12)
       )}

  defp public_commit(resident_id, path) do
    case Aggregate.publication(state(resident_id), path) do
      %{commit: sha} -> sha
      nil -> nil
    end
  end

  defp state(resident_id),
    do: Commanded.aggregate_state(@app, Aggregate, Router.__stream_prefix__() <> resident_id)

  defp note(note) do
    case note |> to_string() |> String.trim() do
      "" -> "published"
      words -> words
    end
  end

  defp unpublish_note(note) do
    case note |> to_string() |> String.trim() do
      "" -> "unpublished"
      words -> words
    end
  end

  # ---- the record ----

  defp dispatch_publish(resident_id, path, held_at, sha, note, at, actor),
    do:
      Router.dispatch_sited(%Commands.PublishDocument{
        actor: actor,
        at: at,
        id: resident_id,
        path: path,
        commit: sha,
        commit_path: if(held_at != path, do: held_at),
        note: note
      })

  defp dispatch_unpublish(resident_id, path, lineage, note, actor),
    do:
      Router.dispatch_sited(%Commands.UnpublishDocument{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        path: path,
        lineage: lineage,
        note: note
      })

  # Recorded with its read copy late is recorded (seshat/library#24 as
  # seshat/library#24 has it): the caller goes on, told so.
  defp recorded({:error, %{cause: :consistency_timeout}}), do: {:ok, true}
  defp recorded({:ok, _events}), do: {:ok, false}
  defp recorded(other), do: other

  # ---- the front matter ----

  @doc "The front matter's value for a publication: its commit, when, by whom, and its note when one was given."
  def publication(sha, at, actor, note) do
    %{"commit" => sha, "at" => instant(at), "by" => who(actor)}
    |> then(&if(note in [nil, "", "published"], do: &1, else: Map.put(&1, "note", note)))
  end

  @doc "Whether a file carries its publication in its front matter: markdown only."
  def marked?(path), do: Path.extname(path) in @marked

  defp mark(resident_id, path, value, actor) do
    matter(
      resident_id,
      path,
      actor,
      &PlatformMatter.put(&1, @key, value),
      "Published: #{path} @ #{String.slice(value["commit"], 0, 12)}"
    )
  end

  defp unmark(resident_id, path, actor),
    do: matter(resident_id, path, actor, &PlatformMatter.delete(&1, @key), "Unpublished: #{path}")

  defp matter(resident_id, path, actor, fun, message) do
    if marked?(path) do
      case Documents.write_matter(resident_id, [{path, fun}], actor, message) do
        {:ok, _} ->
          :written

        {:error, error} ->
          Logger.error(
            "seshat: a publication's front matter was not written; the rows hold it",
            [component: "seshat"] ++ Oneiroi.Error.metadata(error)
          )

          :not_written
      end
    else
      :not_markdown
    end
  end

  defp instant(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp instant(at), do: to_string(at)

  defp who(by) when is_binary(by), do: by
  defp who(%{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp who(%{"kind" => kind, "id" => id}), do: "#{kind}:#{id}"
end
