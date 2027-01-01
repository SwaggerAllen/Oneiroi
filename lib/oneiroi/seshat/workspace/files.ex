defmodule Oneiroi.Seshat.Workspace.Files do
  @moduledoc """
  The household repository's files (seshat#59), the bottom layer: the
  repository at its head, a thread and its replies read from it, the
  documents on the shelf, the commit, and the lock that orders the
  household's writes; a file's words, paths and front matter are
  `Oneiroi.Seshat.Words`'s. It calls no other `Household` module but
  the read model (`Model`), which calls none, and `HouseCommits`,
  which records its commits as events (seshat#162).

  An imported space (seshat#162, #163) is read from the read model's
  rows: `view/1`, `file/2`, `warm/2`, `doc_commit/2`, `head/1` and
  `at_commit/2` answer from them with no Gitea read, but for a pinned
  read the rows cannot answer (seshat#164). A space not yet imported is
  read from the repository as before, until every space is.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.HouseCommits
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.SimaQian

  @trunk "trunk.md"
  # The texts an imported space's rows hold, by blob, for this process
  # (`warm/2`).
  @texts {__MODULE__, :texts}
  # A lazy read view's files, `{its ref, files}`, for this process
  # (`files/1`).
  @lazy {__MODULE__, :lazy}

  # ---- the repository at its head (sima-qian#57) ----

  @doc false
  # The household's repository at its head (sima-qian#57): one tree call,
  # the files read from it through the blob cache.
  # Its workspace's (seshat#113): the struct names the repository.
  # An imported space's (seshat#162) is its rows' `path => blob sha`, one
  # query and no text, the workspace kept as `model` so its files are
  # read from the rows too.
  def view(%Space{repo: repo} = w) do
    if modelled?(w) do
      Process.delete(@texts)
      {:ok, %{repo: repo, files: rows_files(w), model: w}}
    else
      with {:ok, files} <- SimaQian.repo_snapshot(repo), do: {:ok, %{repo: repo, files: files}}
    end
  end

  @doc false
  # Whether the space answers from its rows: as the request's read found
  # it when it asked (`Core.reading/3`), else asked. Only a house's or a
  # succession workspace's repository has a space.
  def imported?(%Space{imported: imported}) when is_boolean(imported), do: imported

  def imported?(%Space{repo: {kind, _id}} = w) when kind in [:household, :workspace],
    do: Model.imported?(w)

  def imported?(_w), do: false

  defp modelled?(w), do: imported?(w)

  @doc false
  # The space's files for a reader (seshat#166): an imported space's
  # without its `path => blob sha` map, which a read of its rows never
  # needs, read on the first `files/1` that asks; any other's `view/1`.
  def read_view(%Space{repo: repo} = w) do
    if modelled?(w) do
      Process.delete(@texts)
      {:ok, %{repo: repo, model: w, lazy: make_ref()}}
    else
      view(w)
    end
  end

  @doc false
  # The view's `path => blob sha`: a lazy read view's read once, the
  # first time it is asked for, and held for the process until another
  # lazy view's is.
  def files(%{files: files}), do: files

  def files(%{model: w, lazy: ref}) do
    case Process.get(@lazy) do
      {^ref, files} ->
        files

      _other ->
        files = rows_files(w)
        Process.put(@lazy, {ref, files})
        files
    end
  end

  # Every file at the space's head, a post's or any other's, by its blob.
  defp rows_files(w) do
    {kind, id} = Model.space(w)

    posts =
      from(p in HousePost,
        where: p.space_kind == ^kind and p.space_id == ^id,
        select: {p.path, p.blob_sha}
      )

    files =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id,
        select: {f.path, f.blob_sha},
        union_all: ^posts
      )

    Scope.platform(fn -> files |> Repo.all() |> Map.new() end)
  end

  @doc false
  # A file's text in the view: an imported space's from its rows by the
  # blob the view names (a blob's sha names its bytes, so a pinned view's
  # unchanged file is read from them too), the repository's only for a
  # blob no row holds; at a pin, a file changed since is read as it stood
  # (`at_commit/2`).
  def file(%{model: w} = view, path) do
    case Map.get(files(view), path) do
      nil -> nil
      :changed -> pinned_file(view, w, path)
      sha -> row_text(w, sha) || SimaQian.repo_at(view.repo, files(view), path)
    end
  end

  def file(view, path), do: SimaQian.repo_at(view.repo, files(view), path)

  @doc false
  def has?(view, path), do: Map.has_key?(files(view), path)

  @doc false
  # Which of `paths` the view holds: a lazy read view's asked of its rows
  # for those paths alone, never its whole map.
  def present(%{model: w, lazy: _ref} = view, paths) do
    case Process.get(@lazy) do
      {ref, files} when ref == view.lazy -> Enum.filter(paths, &Map.has_key?(files, &1))
      _other -> rows_present(w, paths)
    end
  end

  def present(view, paths), do: Enum.filter(paths, &has?(view, &1))

  defp rows_present(w, paths) do
    {kind, id} = Model.space(w)

    posts =
      from(p in HousePost,
        where: p.space_kind == ^kind and p.space_id == ^id and p.path in ^paths,
        select: p.path
      )

    held =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id and f.path in ^paths,
        select: f.path,
        union_all: ^posts
      )

    found = MapSet.new(Scope.platform(fn -> Repo.all(held) end))
    Enum.filter(paths, &MapSet.member?(found, &1))
  end

  @doc false
  # The files at `paths` read into the blob cache together
  # (sima-qian#90), so a listing that reads every thread and document
  # waits on a few batches of reads, not a round trip per file, when the
  # cache is cold. Its bytes are read through `file/2` as before.
  # An imported space's are read from its rows together, two queries
  # however many, and held for this process until its next `view/1`.
  def warm(%{model: w} = view, paths) do
    held = Process.get(@texts, %{})

    shas =
      for p <- paths,
          sha = Map.get(files(view), p),
          is_binary(sha),
          not Map.has_key?(held, sha),
          uniq: true,
          do: sha

    if shas != [], do: Process.put(@texts, Map.merge(held, rows_texts(w, shas)))
    :ok
  end

  def warm(view, paths) do
    _ =
      SimaQian.repo_blobs(
        view.repo,
        for(p <- paths, sha = Map.get(files(view), p), sha != nil, do: sha)
      )

    :ok
  end

  # The texts the rows hold by blob, read once and held for the process
  # (a blob's sha names its bytes, so a held text is never stale); reset
  # by every imported `view/1`, so a process holds one view's files at
  # most.
  defp row_text(w, sha) do
    held = Process.get(@texts, %{})

    case Map.fetch(held, sha) do
      {:ok, text} ->
        text

      :error ->
        text = rows_texts(w, [sha])[sha]
        if text, do: Process.put(@texts, Map.put(held, sha, text))
        text
    end
  end

  defp rows_texts(w, shas) do
    {kind, id} = Model.space(w)

    posts =
      from(p in HousePost,
        where: p.space_kind == ^kind and p.space_id == ^id and p.blob_sha in ^shas,
        select: {p.blob_sha, p.text}
      )

    files =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id and f.blob_sha in ^shas,
        select: {f.blob_sha, f.text},
        union_all: ^posts
      )

    Scope.platform(fn -> files |> Repo.all() |> Map.new() end)
  end

  # ---- the head and a pin (sima-qian#61, seshat#164) ----

  @doc false
  # The commit the view's space is at, nil before the first: an imported
  # space's as its rows have it, else the repository's.
  def head(%{model: w}) do
    case Model.head(w) do
      {:ok, %{sha: sha}} -> {:ok, sha}
      {:ok, nil} -> {:ok, nil}
    end
  end

  def head(view), do: SimaQian.repo_head(view.repo)

  @doc false
  # A list's transaction holds the head it read, even when empty.
  def at_head(%Space{read_head: {:held, head}} = w, read) do
    with {:ok, view} <- read_view(w), do: read.(view, head)
  end

  # Outside a list a projection can advance at READ COMMITTED. Retry
  # the read if it did. For a repository take the tree at the named SHA.
  def at_head(%Space{} = w, read) do
    if imported?(w) do
      projected_at_head(w, read, nil)
    else
      with {:ok, files, commit} <- SimaQian.repo_snapshot_with_head(w.repo),
           do: read.(%{repo: w.repo, files: files}, commit)
    end
  end

  defp projected_at_head(w, read, start) do
    with {:ok, view} <- read_view(w),
         {:ok, commit} <- if(start, do: {:ok, start}, else: head(view)),
         result = read.(view, commit),
         {:ok, after_read} <- head(view) do
      if commit == after_read, do: result, else: projected_at_head(w, read, after_read)
    end
  end

  @doc false
  # The view as the space stood at `commit`, full or short (sima-qian#61).
  # An imported space at a commit its rows know (seshat#164): its posts
  # and files written at or before it from the rows, a thread's reacts as
  # its revision then, and a document or root file changed since marked
  # `:changed`, read from the repository at the pin only if it is read.
  # At a commit the rows do not know (from before the import), the
  # repository's tree at it, one read, its blobs from the rows where they
  # hold them.
  def at_commit(%{model: w} = view, commit) do
    case Model.commit_seq(w, commit) do
      {:ok, seq} -> {:ok, Map.merge(view, %{files: rows_files_at(w, seq), pin: {commit, seq}})}
      :unknown -> snapshot_at(view, commit)
    end
  end

  def at_commit(view, commit), do: snapshot_at(view, commit)

  defp snapshot_at(view, commit) do
    with {:ok, files} <- SimaQian.repo_snapshot_at(view.repo, commit),
         do: {:ok, view |> Map.delete(:pin) |> Map.put(:files, files)}
  end

  # The files at the commit numbered `seq`: the posts then (a thread only
  # grows, and a post is written once), the other files no later commit
  # wrote, and every other path a later commit wrote or removed marked
  # `:changed`.
  defp rows_files_at(w, seq) do
    {kind, id} = Model.space(w)

    posts =
      from(p in HousePost,
        where: p.space_kind == ^kind and p.space_id == ^id and p.seq <= ^seq,
        select: {p.path, p.blob_sha}
      )

    files =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id and f.seq <= ^seq,
        select: {f.path, f.blob_sha},
        union_all: ^posts
      )

    later =
      from(c in HouseCommit,
        where: c.space_kind == ^kind and c.space_id == ^id and c.seq > ^seq,
        select: c.paths
      )

    {then, changed} = Scope.platform(fn -> {Repo.all(files), Repo.all(later)} end)

    marked =
      for paths <- changed,
          path <- paths,
          not Words.post_path?(path),
          into: %{},
          do: {path, :changed}

    Map.merge(Map.new(then), marked)
  end

  # A file changed since the pin: a thread's reacts as their revision then
  # (seshat#161), anything else one read of the repository at the pin.
  defp pinned_file(%{pin: {commit, seq}} = view, w, path) do
    case Regex.run(~r{\A(threads/[^/]+)/reacts\.md\z}, path) do
      [_, thread] -> Model.reacts_text(w, thread, seq)
      nil -> SimaQian.repo_text_at(view.repo, commit, path)
    end
  end

  # ---- a document's draft (seshat#83) ----

  @doc false
  # Read the bytes and their pins together. Existing posts projected before
  # last_commit was recorded retain their space commit as a usable pin.
  def revisions(%{model: w} = view) do
    {kind, id} = Model.space(w)

    posts =
      from(p in HousePost,
        left_join: c in HouseCommit,
        on: c.space_id == p.space_id and c.space_kind == p.space_kind and c.seq == p.seq,
        where: p.space_kind == ^kind and p.space_id == ^id,
        select: {p.path, p.blob_sha, p.text, coalesce(p.last_commit, c.sha)}
      )

    files =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id,
        select: {f.path, f.blob_sha, f.text, f.last_commit},
        union_all: ^posts
      )

    rows = Scope.platform(fn -> Repo.all(files) end)

    if Map.has_key?(view, :lazy) do
      Process.put(@lazy, {view.lazy, Map.new(rows, fn {path, sha, _, _} -> {path, sha} end)})
    end

    Process.put(@texts, Map.new(rows, fn {_, sha, text, _} -> {sha, text} end))
    paths = files(view)
    for {path, sha, _, rev} <- rows, paths[path] == sha, into: %{}, do: {path, rev}
  end

  def revisions(view) do
    :ok = warm(view, Map.keys(files(view)))
    documents = MapSet.new(document_entries(view), &elem(&1, 1))

    head =
      case head(view) do
        {:ok, sha} -> sha
        _ -> nil
      end

    paths =
      for path <- Map.keys(files(view)),
          Words.post_path?(path) or MapSet.member?(documents, path),
          do: path

    stored = stored_commits(view, paths)

    for path <- paths, into: %{} do
      # An empty history uses the import's fallback pin. An error, or a
      # walk that cannot see the words' last change, cannot establish
      # provenance and must leave the unit unresolved.
      revision =
        case Map.fetch(stored, path) do
          {:ok, sha} -> sha
          :error -> walked_commit(view.repo, path, head)
        end

      {path, revision}
    end
  end

  defp walked_commit(repo, path, head) do
    case content_commit(repo, path) do
      {:ok, sha} when is_binary(sha) -> sha
      {:ok, nil} -> head
      _unknown -> nil
    end
  end

  @doc false
  # The files' last commits the space's rows hold for the blobs the view
  # has (seshat/workspace#3): each recorded with its commit, a write
  # that only changed its platform front matter keeping the commit
  # before, so they are the authoritative revision for a space not yet
  # imported and for its import; a path whose row holds another blob, or
  # none, is not answered.
  def stored_commits(_view, []), do: %{}

  def stored_commits(%{repo: {kind, id}} = view, paths) when kind in [:household, :workspace] do
    space = row_space(kind)
    blobs = files(view)

    posts =
      from(p in HousePost,
        left_join: c in HouseCommit,
        on: c.space_id == p.space_id and c.space_kind == p.space_kind and c.seq == p.seq,
        where: p.space_kind == ^space and p.space_id == ^id and p.path in ^paths,
        select: {p.path, p.blob_sha, coalesce(p.last_commit, c.sha)}
      )

    rows =
      from(f in HouseFile,
        where: f.space_kind == ^space and f.space_id == ^id and f.path in ^paths,
        select: {f.path, f.blob_sha, f.last_commit},
        union_all: ^posts
      )

    rows
    |> then(&Scope.platform(fn -> Repo.all(&1) end))
    |> Enum.filter(fn {path, blob, rev} -> is_binary(rev) and blobs[path] == blob end)
    |> Map.new(fn {path, _blob, rev} -> {path, rev} end)
  end

  def stored_commits(_view, _paths), do: %{}

  defp row_space(:household), do: "household"
  defp row_space(:workspace), do: "workspace"

  # The commit that last changed a document: its draft. An imported
  # space's from its file's row.
  def doc_commit(%{model: w}, path) do
    {kind, id} = Model.space(w)

    Scope.platform(fn ->
      Repo.one(
        from(f in HouseFile,
          where: f.space_kind == ^kind and f.space_id == ^id and f.path == ^path,
          select: f.last_commit
        )
      )
    end)
  end

  def doc_commit(view, path) do
    case stored_commits(view, [path]) do
      %{^path => sha} -> sha
      _none -> walked_commit(view.repo, path, nil)
    end
  end

  # The subject of a commit that only classifies units, for a person
  # reading the history; nothing reads it to tell such a commit apart.
  @classification "Classify house unit"
  @unit_key "classification"

  @doc false
  def classification_subject, do: @classification

  # How far back a history read looks past commits that changed only a
  # file's platform front matter: a first read of 20, then one of 50,
  # Gitea's page of commits. A walk that reaches the end of a read that
  # may not be the whole history answers unknown, never the oldest commit
  # it saw, which could be newer than the words' last change.
  @lookbacks [20, 50]

  @doc false
  # The commit that last changed a file's words, read off its history:
  # the walk a publication's draft is read by, past every commit whose
  # words, the platform's front matter stripped, are its parent's
  # (seshat/workspace#3). `{:ok, nil}` for a file with no history,
  # an error when the walk cannot see the words' last change.
  def content_commit(repo, path), do: content_commit(repo, path, @lookbacks)

  defp content_commit(_repo, path, []),
    do:
      {:error,
       Error.new(:seshat_house_revision_unknown, :seshat_house_revision_unknown, path: path)}

  defp content_commit(repo, path, [limit | more]) do
    with {:ok, history} <- SimaQian.repo_history(repo, path, limit),
         {:ok, sha} <- Library.published_content_commit(repo, history) do
      # The walk stops at a change it saw, or at the read's oldest commit:
      # that one is the answer only when the read holds the whole history.
      if is_binary(sha) and length(history) >= limit and sha == List.last(history).commit,
        do: content_commit(repo, path, more),
        else: {:ok, sha}
    end
  end

  # ---- files ----

  @doc false
  def thread_ids(view) do
    for path <- Map.keys(files(view)),
        [_, id] <- [Regex.run(~r{\Athreads/([^/]+)/trunk\.md\z}, path)],
        do: id
  end

  @doc false
  # A thread's trunk's front matter alone, read from its file.
  def trunk_meta(view, thread) do
    case file(view, Path.join(thread, @trunk)) do
      text when is_binary(text) -> text |> Words.front_matter() |> elem(0)
      _absent -> %{}
    end
  end

  @doc false
  # The ids of the house's threads (seshat#128): its shelf, unread,
  # search, mentions, the sheet and the index read these, never a task's threads.
  def house_thread_ids(view),
    do:
      Enum.filter(
        trunked_ids(view),
        &(Words.thread_kind(trunk_meta(view, "threads/" <> &1)) == "house")
      )

  @doc false
  # The ids of the task threads and work document threads, which Work
  # lists (seshat#128).
  def work_thread_ids(view),
    do:
      Enum.reject(
        trunked_ids(view),
        &(Words.thread_kind(trunk_meta(view, "threads/" <> &1)) == "house")
      )

  # Every thread's id, its trunks read together first (`warm/2`): a
  # thread's kind is in its trunk.
  defp trunked_ids(view) do
    ids = thread_ids(view)
    :ok = warm(view, Enum.map(ids, &Path.join(["threads", &1, @trunk])))
    ids
  end

  @doc false
  # The threads' files, trunks and replies, read together (`warm/2`),
  # for a caller about to read them all.
  def warm_threads(view, ids),
    do: warm(view, Enum.flat_map(ids, &SimaQian.repo_under(files(view), "threads/" <> &1)))

  @doc false
  # The threads' listing summaries, their trunks and last replies read
  # together first.
  def summaries(view, ids, ballots) do
    :ok =
      warm(
        view,
        Enum.flat_map(ids, fn id ->
          thread = "threads/" <> id

          [
            Path.join(thread, @trunk)
            | Enum.take(SimaQian.repo_under(files(view), thread <> "/replies"), -1)
          ]
        end)
      )

    Enum.map(ids, &thread_summary(view, &1, ballots))
  end

  @doc false
  # A thread as a listing shows it, from its trunk and its last reply
  # alone, the replies counted off the tree: a shelf or a files list
  # never reads every reply.
  def thread_summary(view, id, ballots) do
    thread = "threads/" <> id
    replies = SimaQian.repo_under(files(view), Path.join(thread, "replies"))
    :ok = warm(view, [Path.join(thread, @trunk) | Enum.take(replies, -1)])
    meta = trunk_meta(view, thread)

    last =
      replies
      |> List.last()
      |> then(&(&1 && view |> file(&1) |> to_string() |> Words.front_matter() |> elem(0)))

    ballot = ballots[thread]

    %{
      kind: "thread",
      path: thread,
      title: meta["title"],
      by: meta["by"],
      posted_at: meta["posted_at"],
      replies: length(replies),
      last_reply_at: last && last["at"],
      ballot: ballot && Map.take(ballot, [:number, :closes_at, :closed_at, :passed]),
      thread_kind: Words.thread_kind(meta),
      task: Words.thread_task(meta),
      doc: meta["doc"]
    }
  end

  @doc false
  def documents(view) do
    entries = document_entries(view)
    :ok = warm(view, Enum.map(entries, &elem(&1, 1)))
    Enum.map(entries, &document(view, &1))
  end

  @doc false
  # The documents on the shelf as the tree lists them, `{kind, path,
  # name}`, in the shelf's order, none of them read.
  def document_entries(view) do
    for kind <- Kinds.household(),
        not Kinds.container?(kind),
        path <- SimaQian.repo_under(files(view), kind.folder),
        name = Path.basename(path),
        in_folder?(kind, path),
        name != Kinds.descriptor_name(),
        do: {kind, path, name}
  end

  @doc false
  # One document's listing row, from its front matter.
  def document(view, {kind, path, name}) do
    {meta, _} = view |> file(path) |> to_string() |> Words.front_matter()

    %{
      kind: kind.kind,
      path: path,
      title: meta["title"] || name,
      by: meta["by"],
      by_id: meta["by_id"],
      posted_at: meta["posted_at"],
      edited_by: meta["edited_by"],
      edited_by_id: meta["edited_by_id"],
      edited_at: meta["edited_at"],
      source: meta["source"],
      mode: meta["mode"],
      terms: meta["terms"],
      unpromoted_at: meta["unpromoted_at"]
    }
  end

  # A document sits in its kind's folder; a witness's, one deeper, in the
  # folder named for them (seshat#81).
  defp in_folder?(%{kind: "human"}, path), do: length(Path.split(path)) == 3

  # A promoted copy keeps her path under her folder (seshat#99).
  defp in_folder?(%{kind: "shared"}, path), do: length(Path.split(path)) >= 3

  # A task's index document is one deeper, under its project (seshat#104).
  defp in_folder?(%{kind: "task"}, path), do: length(Path.split(path)) == 3

  defp in_folder?(kind, path), do: Path.dirname(path) == kind.folder

  @doc false
  def load_thread(view, thread) do
    trunk = Path.join(thread, @trunk)

    if has?(view, trunk) do
      :ok = warm(view, SimaQian.repo_under(files(view), thread))
      replies = replies(view, thread)
      {meta, body} = view |> file(trunk) |> to_string() |> Words.front_matter()

      {:ok,
       %{trunk: %{path: Path.join(thread, @trunk), meta: meta, body: body}, replies: replies}}
    else
      Words.no_thread(thread)
    end
  end

  defp replies(view, thread) do
    for path <- SimaQian.repo_under(files(view), Path.join(thread, "replies")) do
      {meta, body} = view |> file(path) |> to_string() |> Words.front_matter()
      %{path: path, meta: meta, body: body}
    end
  end

  @doc false
  # The document a document post is on (seshat#83), as it stands now:
  # its path, its latest draft and its words; nil for any other thread.
  def posted_doc(view, %{trunk: %{meta: %{"doc" => path}}}) do
    Words.posted_document(path, doc_commit(view, path), file(view, path))
  end

  def posted_doc(_view, _t), do: nil

  @doc false
  # The document posts on a document (seshat#83): where its feedback is.
  def discussed(view, path) do
    for id <- thread_ids(view),
        thread = "threads/" <> id,
        {:ok, t} <- [load_thread(view, thread)],
        t.trunk.meta["doc"] == path,
        do: %{
          path: thread,
          title: t.trunk.meta["title"],
          replies: length(t.replies),
          thread_kind: Words.thread_kind(t),
          task: Words.thread_task(t)
        }
  end

  @doc false
  def next_reply(view, thread) do
    files(view)
    |> SimaQian.repo_under(Path.join(thread, "replies"))
    |> Enum.map(
      &(&1
        |> Path.basename()
        |> String.split("-", parts: 2)
        |> hd()
        |> Integer.parse())
    )
    |> Enum.map(fn
      {n, ""} -> n
      _ -> 0
    end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  @doc false
  def fresh_id(view, title) do
    base = "#{Date.to_iso8601(DateTime.to_date(Clock.now()))}-#{Words.slug(title)}"

    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(fn
      1 -> base
      n -> "#{base}-#{n}"
    end)
    |> Enum.find(&(SimaQian.repo_under(files(view), "threads/" <> &1) == []))
  end

  @doc false
  # One commit under the writer's name (sima-qian#52), every file created
  # where it was absent (seshat#59: written once, so two writers never
  # land on one file) or put where it was as read (sima-qian#57). A
  # house's or a workspace's commit is then recorded as events
  # (seshat#162), still under the house's lock, and only then announced:
  # the page that refetches on the notice reads the rows it made. A file
  # over the events' bound is refused before anything is written. The
  # head it is written on is read first, so a late record of it never
  # moves the space's head back. What it changed of identity (seshat#143,
  # #144) is recorded once it has landed: lineages, the path history,
  # copies and occurrences.
  #
  # `keep` names paths whose revision the commit does not move, each with
  # the revision it keeps: a write that only classifies a unit
  # (seshat/workspace#3).
  def commit(view, changes, message, by, keep \\ %{}) do
    changes = carry_classification(view, changes)

    with :ok <- unsealed(view.repo, changes),
         :ok <- HouseCommits.bounded(view.repo, changes),
         parent = HouseCommits.parent(view.repo),
         {:ok, sha} = written <- SimaQian.repo_write(view.repo, changes, message, by) do
      :ok = HouseCommits.record(view.repo, changes, sha, message, by, parent, keep)

      if is_binary(sha),
        do: Citations.house_identity_record(view.repo, view.files, changes, sha, by)

      announce(view.repo, changes)
      written
    end
  end

  # A unit's classification is kept by every write to its file
  # (seshat/household#25): a write that brings none carries the one its
  # base held, the blob the writer read and the write is put over, so a
  # rewrite never drops a restriction (seshat/household#2's inheritance)
  # and never takes up one made since it read: a base no longer current
  # is refused by the write itself, carrying what it read. Only a
  # house's or a succession workspace's files carry one.
  defp carry_classification(%{repo: {kind, _}} = view, changes)
       when kind in [:household, :workspace] do
    Enum.map(changes, fn
      {:put, path, text, base} = change when is_binary(base) ->
        text = IO.iodata_to_binary(text)

        with nil <- Library.platform_matter_get(text, @unit_key),
             "" <> before <- base_text(view, path, base),
             %{} = held <- Library.platform_matter_get(before, @unit_key) do
          {:put, path, Library.platform_matter_put(text, @unit_key, held), base}
        else
          _own_or_none -> change
        end

      change ->
        change
    end)
  end

  defp carry_classification(_view, changes), do: changes

  # The file's text at the blob a write names as its base: the rows' for
  # an imported space (a blob's sha names its bytes), else the
  # repository's.
  defp base_text(%{model: _w} = view, path, base),
    do: file(Map.put(view, :files, %{path => base}), path)

  defp base_text(view, _path, base) do
    case SimaQian.repo_blob(view.repo, base) do
      {:ok, bytes} -> bytes
      _gone -> nil
    end
  end

  # A succession's sealed records never enter its workspace's repository
  # (seshat#115): every member reads it whole, she among them, so the
  # packet, the room, runs, baselines, judgments, blind letters, applied
  # tags and the archive stay in the succession's own tables. A write to a
  # workspace takes only what the house's code writes there: its threads,
  # shared copies, household documents, kind descriptors and WORKSPACE.md.
  # The room (janus#16, #54) under any name a thread could take for it,
  # a step thread's among them (seshat#119); and the two steps that have
  # no thread, judging's and the encounter's, under a step thread's name
  # (seshat#126).
  @sealed ~w(succession packet packets room rooms run runs baseline baselines judgment judgments
             judging blind letters tags archive screening deliberation step-room
             step-deliberation step-judging step-encounter encounter)

  @doc false
  def unsealed({:workspace, _id}, changes) do
    case Enum.reject(changes, &open_path?(elem(&1, 1))) do
      [] ->
        :ok

      [change | _] ->
        {:error,
         Error.new(:seshat_workspace_sealed, :seshat_workspace_sealed_path, path: elem(change, 1))}
    end
  end

  def unsealed(_repo, _changes), do: :ok

  defp open_path?(path) when is_binary(path) do
    segments = String.split(path, "/", trim: true)

    cond do
      Enum.any?(segments, &(&1 in @sealed)) -> false
      path == "WORKSPACE.md" -> true
      hd(segments) in ["threads", "shared"] -> true
      List.last(segments) == Kinds.descriptor_name() -> true
      true -> match?({:ok, _}, Words.household_path(path))
    end
  end

  defp open_path?(_path), do: false

  # A thread written is announced to its owner's live channel (the house,
  # or the resident whose own threads they are, seshat#108): the thread's
  # path, never its words, so an open page reads it again and never polls.
  defp announce({kind, owner}, changes) do
    # A succession's workspace says a document or its WORKSPACE.md was
    # written too (seshat#114), its path and never its words: the
    # workspace channel's page has no other way to hear it.
    if kind == :workspace do
      for path <- Enum.map(changes, &elem(&1, 1)),
          is_binary(path),
          not String.starts_with?(path, "threads/") do
        notice = %{
          kind: "DocumentWritten",
          stream: "workspace",
          ref: path,
          position: Notices.head()
        }

        PubSub.broadcast(:apsu, :notices, {owner, notice})
      end
    end

    changes
    |> Enum.map(&elem(&1, 1))
    |> Enum.flat_map(fn path ->
      case is_binary(path) && Regex.run(~r{\Athreads/([^/]+)/}, path) do
        [_, id] -> ["threads/" <> id]
        _other -> []
      end
    end)
    |> Enum.uniq()
    |> Enum.each(fn thread ->
      notice = %{kind: "ThreadWritten", stream: "threads", ref: thread, position: Notices.head()}
      PubSub.broadcast(:apsu, :notices, {owner, notice})
    end)
  end

  @doc false
  # The gate and the write it allows are one step (seshat#67): two writes
  # cannot both pass on one count. The repository itself is ordered by
  # its server; this orders the household's rules. Each step reads the
  # house fresh, so a number or a name it picks is the next one. The
  # lock keeps the front's name it had before the split, as an atom: an
  # alias here would be a runtime edge up to the front, the cycle the
  # gate refuses.
  #
  # Held already by this process (a draft-changed line written from inside
  # an edit's step, provisioning from inside a write's), the step runs on
  # in it: `:global.trans/2` taken again by its holder releases the lock
  # when the inner step ends, while the outer one still runs.
  def locked(%Space{} = w, fun) do
    held = {__MODULE__, :locked, w.id}

    if Process.get(held) do
      with {:ok, view} <- view(w), do: fun.(view)
    else
      :global.trans({{:"Elixir.Oneiroi.Seshat.Household", w.id}, self()}, fn ->
        Process.put(held, true)

        try do
          with {:ok, view} <- view(w), do: fun.(view)
        after
          Process.delete(held)
        end
      end)
    end
  end
end
