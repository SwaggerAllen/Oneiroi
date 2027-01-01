defmodule Oneiroi.Seshat.Workspace.Model do
  @moduledoc """
  The house's read model (seshat#162): a house's or a succession
  workspace's files as rows, so a read answers from Postgres and never
  from Gitea. The rows are `Projectors.HouseModel`'s, folded from the
  space's file events: each commit's (`HouseFileWritten`,
  `HouseFileRemoved`, `HouseCommitRecorded`) and its one-time import's
  (`HouseImported`, seshat#163). This module only reads them.

  Every function takes the workspace (`Oneiroi.Seshat.Workspace`); its
  space is its repository's key. The reads run under `Scope.platform/1`
  by name: the membership check in `Household.Core.workspace/2` is the
  gate, as it is for the repository.

  The read functions' shapes are frozen for the slices that call them
  (task #162's build plan, C0): each matches the `Household.Files` or
  `Household.Writes` function it stands in for, so a caller changes only
  the call. It calls no `Household` module but the `Words` leaf,
  since `Files` reads through it.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseReactsRev
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Store.HouseThread
  alias Oneiroi.Seshat.Store.HouseUnit
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Space

  @trunk "trunk.md"
  @reacts "reacts.md"
  @contract "CONTRACT.md"
  @sheet "SHEET.md"
  @workspace_md "WORKSPACE.md"
  # File rows that are no shelf document: the root renders, the kinds'
  # descriptors and a thread's reacts.
  @not_documents ["house", "descriptor", "reacts"]
  @work_kinds ["task", "work_doc"]

  @typedoc "A space's key: `{kind, id}`, the kind `household` or `workspace`, from the workspace's repository key."
  @type space :: {String.t(), String.t()}

  @typedoc "A post or a file as `Files.load_thread/2` gives it."
  @type post :: %{path: String.t(), meta: map(), body: String.t()}

  @typedoc "A thread as a listing shows it (`threads/2`)."
  @type thread_row :: %{
          kind: String.t(),
          path: String.t(),
          title: String.t() | nil,
          by: String.t() | nil,
          by_id: String.t() | nil,
          posted_at: String.t() | nil,
          replies: non_neg_integer(),
          last_reply_at: String.t() | nil,
          last_reply_number: non_neg_integer() | nil,
          thread_kind: String.t(),
          task: pos_integer() | nil,
          doc: String.t() | nil,
          posters: [String.t()]
        }

  @typedoc "A write as `Writes.writes/1` gives it."
  @type write :: %{
          required(:kind) => String.t(),
          required(:target) => String.t(),
          required(:path) => String.t(),
          required(:title) => String.t() | nil,
          required(:by) => String.t() | nil,
          required(:by_id) => String.t() | nil,
          required(:at) => DateTime.t(),
          required(:vote) => String.t() | nil,
          optional(:number) => String.t() | nil
        }

  @typedoc "What search reads (`search_rows/2`)."
  @type search_row :: %{
          type: String.t(),
          path: String.t(),
          title: String.t() | nil,
          at: String.t() | nil,
          text: String.t(),
          by_ids: [String.t()]
        }

  # ---- the space ----

  @doc "The space a workspace's rows are keyed by: the house's by its household, a succession's by its workspace (seshat#114), each as its repository is."
  @spec space(Space.t()) :: space()
  def space(%Space{kind: :household, id: id}), do: {"household", id}
  def space(%Space{kind: :succession, id: id}), do: {"workspace", id}

  # ---- the reads (frozen, C0) ----

  # Whether the space is imported, whether any classification act is
  # recorded in it (seshat/household#25), and its head, in one statement:
  # a unit row carrying its file's classification, or a legacy acts file
  # not yet migrated. A list holds the head for its transaction.
  def read_state(w, mode) do
    query = state_query(w)

    # Hold the head for the list's transaction. Concurrent readers can
    # share it, but a projection cannot advance it between list queries.
    query = if mode == :list, do: from(s in query, lock: "FOR SHARE"), else: query
    platform(fn -> Repo.one(query) || {false, nil, nil} end)
  end

  defp state_query(w) do
    {kind, id} = space(w)

    acts =
      from(f in HouseFile,
        where: f.space_kind == ^kind and f.space_id == ^id and f.path == "CLASSIFICATIONS.json",
        select: 1
      )

    classified =
      from(u in HouseUnit,
        where:
          u.space_kind == ^kind and u.space_id == ^id and
            fragment("jsonb_typeof(?->'classification') = 'object'", u.fields),
        select: 1
      )

    from(s in HouseSpace,
      where: s.space_kind == ^kind and s.space_id == ^id and not is_nil(s.imported_at),
      select: {true, exists(acts) or exists(classified), s.head_sha}
    )
  end

  @doc "The houses whose rows still hold a legacy `CLASSIFICATIONS.json`, its migration owed (seshat/household#25)."
  @spec legacy_acts_houses() :: [String.t()]
  def legacy_acts_houses do
    platform(fn ->
      Repo.all(
        from(f in HouseFile,
          where: f.space_kind == "household" and f.path == "CLASSIFICATIONS.json",
          select: f.space_id
        )
      )
    end)
  end

  @doc "Whether the space's import has folded (seshat#163); until then it is read the old way."
  @spec imported?(Space.t()) :: boolean()
  def imported?(w) do
    {kind, id} = space(w)

    platform(fn ->
      Repo.exists?(
        from(s in HouseSpace,
          where: s.space_kind == ^kind and s.space_id == ^id and not is_nil(s.imported_at)
        )
      )
    end)
  end

  @doc "The space's head as the model has it: `{:ok, %{sha, seq}}`, or `{:ok, nil}` when it holds none."
  @spec head(Space.t()) :: {:ok, %{sha: String.t(), seq: non_neg_integer()} | nil}
  def head(w) do
    {kind, id} = space(w)

    row =
      platform(fn ->
        Repo.one(
          from(s in HouseSpace,
            where: s.space_kind == ^kind and s.space_id == ^id and not is_nil(s.head_sha),
            select: %{sha: s.head_sha, seq: s.head_seq}
          )
        )
      end)

    {:ok, row}
  end

  @doc """
  A commit's `seq` in the space, by its full sha or a short one (7 to 40
  lower-case hex characters, sima-qian#89): `{:ok, seq}` when exactly one
  commit the model knows matches, else `:unknown` (none, more than one, or
  not a sha); the caller then reads Gitea (seshat#164).
  """
  @spec commit_seq(Space.t(), String.t()) :: {:ok, non_neg_integer()} | :unknown
  def commit_seq(w, sha) when is_binary(sha) do
    if Regex.match?(~r/\A[0-9a-f]{7,40}\z/, sha), do: seq_of(w, sha), else: :unknown
  end

  def commit_seq(_w, _sha), do: :unknown

  defp seq_of(w, sha) do
    {kind, id} = space(w)
    pattern = sha <> "%"

    seqs =
      platform(fn ->
        Repo.all(
          from(c in HouseCommit,
            where: c.space_kind == ^kind and c.space_id == ^id and like(c.sha, ^pattern),
            select: c.seq,
            limit: 2
          )
        )
      end)

    case seqs do
      [seq] -> {:ok, seq}
      _none_or_many -> :unknown
    end
  end

  @doc """
  The threads as a listing shows them: `which` is `:house` (house threads
  and house document threads, seshat#128), `:work` (a task's threads and
  work document threads) or `:all`. Last updated first (seshat#97), then
  by path. Each is `Files.thread_summary/3`'s map without the ballot (the
  caller's, from Gaia) and with `posters`, every poster's id.
  """
  @spec threads(Space.t(), :house | :work | :all) :: [thread_row()]
  def threads(w, which) when which in [:house, :work, :all] do
    {kind, id} = space(w)
    query = from(t in HouseThread, where: t.space_kind == ^kind and t.space_id == ^id)

    query =
      case which do
        :house -> from(t in query, where: t.thread_kind == "house")
        :work -> from(t in query, where: t.thread_kind in ^@work_kinds)
        :all -> query
      end

    platform(fn ->
      Repo.all(from(t in query, order_by: [desc_nulls_last: t.sort_at, asc: t.path]))
    end)
    |> Enum.map(&thread_row/1)
  end

  defp thread_row(%HouseThread{} = t),
    do: %{
      kind: "thread",
      path: t.path,
      title: t.title,
      by: t.by,
      by_id: t.by_id,
      posted_at: t.posted_at,
      replies: t.replies,
      last_reply_at: t.last_reply_at,
      last_reply_number: t.last_reply_number,
      thread_kind: t.thread_kind,
      task: t.task,
      doc: t.doc,
      posters: t.posters
    }

  @doc """
  A thread whole, `threads/<id>`: `{:ok, %{trunk: post, replies:
  [post]}}`, `Files.load_thread/2`'s shape, the replies in path order.
  `at_seq: n` reads it as it stood at the commit numbered `n` (seshat#164):
  the posts written at or before it, since a thread only grows. A thread
  with no trunk (then) is `Words.no_thread/1`'s refusal.
  """
  @spec thread(Space.t(), String.t(), keyword()) ::
          {:ok, %{trunk: post(), replies: [post()]}} | {:error, Error.t()}
  def thread(w, thread, opts \\ []) do
    {kind, id} = space(w)
    at_seq = Keyword.get(opts, :at_seq)

    query =
      from(p in HousePost,
        where: p.space_kind == ^kind and p.space_id == ^id and p.thread == ^thread,
        order_by: [asc: p.number, asc: p.path],
        select: %{path: p.path, number: p.number, text: p.text}
      )

    query = if at_seq, do: from(p in query, where: p.seq <= ^at_seq), else: query
    trunk_path = Path.join(thread, @trunk)

    case Enum.split_with(platform(fn -> Repo.all(query) end), &(&1.path == trunk_path)) do
      {[trunk], replies} ->
        {:ok,
         %{
           trunk: parsed(trunk),
           replies: replies |> Enum.sort_by(& &1.path) |> Enum.map(&parsed/1)
         }}

      _no_trunk ->
        {:error,
         Error.new(:seshat_household_no_such_thread, :seshat_house_model_thread_absent,
           path: to_string(thread)
         )}
    end
  end

  defp parsed(%{path: path, text: text}) do
    {meta, body} = Words.front_matter(text)
    %{path: path, meta: meta, body: body}
  end

  @doc """
  A thread's `reacts.md` text (seshat#161): at the head when `at_seq` is
  nil, else as it stood at that commit (the revision with the greatest
  `seq` at or before it). Nil when there was none.
  """
  @spec reacts_text(Space.t(), String.t(), non_neg_integer() | nil) :: String.t() | nil
  def reacts_text(w, thread, nil), do: file(w, Path.join(thread, @reacts))

  def reacts_text(w, thread, at_seq) when is_integer(at_seq) do
    {kind, id} = space(w)

    platform(fn ->
      Repo.one(
        from(r in HouseReactsRev,
          where:
            r.space_kind == ^kind and r.space_id == ^id and r.thread == ^thread and
              r.seq <= ^at_seq,
          order_by: [desc: r.seq],
          limit: 1,
          select: r.text
        )
      )
    end)
  end

  @doc """
  The documents on the shelf, in the shelf's order (the household kinds'
  order, then path), each `Files.document/2`'s row: `kind, path, title,
  by, by_id, posted_at, edited_by, edited_by_id, edited_at, source, mode,
  terms, unpromoted_at`, read off its front matter. No bodies.
  """
  @spec documents(Space.t()) :: [map()]
  def documents(w) do
    {kind, id} = space(w)
    order = Kinds.household() |> Enum.map(& &1.kind) |> Enum.with_index() |> Map.new()

    platform(fn ->
      Repo.all(
        from(f in HouseFile,
          where: f.space_kind == ^kind and f.space_id == ^id and f.kind not in ^@not_documents,
          select: %{kind: f.kind, path: f.path, meta: f.meta}
        )
      )
    end)
    |> Enum.sort_by(&{Map.get(order, &1.kind, map_size(order)), &1.path})
    |> Enum.map(&document/1)
  end

  defp document(%{kind: kind, path: path, meta: meta}),
    do: %{
      kind: kind,
      path: path,
      title: meta["title"] || Path.basename(path),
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

  @doc "A file's whole text at the head, a post's or any other's; nil when the head has no such file."
  @spec file(Space.t(), String.t()) :: String.t() | nil
  def file(w, path) do
    {kind, id} = space(w)

    platform(fn ->
      Repo.one(
        from(f in HouseFile,
          where: f.space_kind == ^kind and f.space_id == ^id and f.path == ^path,
          select: f.text
        )
      ) ||
        Repo.one(
          from(p in HousePost,
            where: p.space_kind == ^kind and p.space_id == ^id and p.path == ^path,
            select: p.text
          )
        )
    end)
  end

  @doc """
  Whether a file is other at the head than at the commit numbered `seq`:
  written by a later commit, or gone. A pinned read of a file so changed
  reads Gitea for that one file (seshat#164).
  """
  @spec file_changed_since?(Space.t(), String.t(), non_neg_integer()) :: boolean()
  def file_changed_since?(w, path, seq) when is_integer(seq) do
    {kind, id} = space(w)

    written =
      platform(fn ->
        Repo.one(
          from(f in HouseFile,
            where: f.space_kind == ^kind and f.space_id == ^id and f.path == ^path,
            select: f.seq
          )
        ) ||
          Repo.one(
            from(p in HousePost,
              where: p.space_kind == ^kind and p.space_id == ^id and p.path == ^path,
              select: p.seq
            )
          )
      end)

    is_nil(written) or written > seq
  end

  @doc "The threads on a document (seshat#83), `Files.discussed/2`'s rows: `path, title, replies, thread_kind, task`, by path."
  @spec discussed(Space.t(), String.t()) :: [map()]
  def discussed(w, doc_path) do
    {kind, id} = space(w)

    platform(fn ->
      Repo.all(
        from(t in HouseThread,
          where: t.space_kind == ^kind and t.space_id == ^id and t.doc == ^doc_path,
          order_by: [asc: t.path],
          select: %{
            path: t.path,
            title: t.title,
            replies: t.replies,
            thread_kind: t.thread_kind,
            task: t.task
          }
        )
      )
    end)
  end

  @doc """
  Every member's write on the house's shelf, `Writes.writes/1`'s rows:
  each house thread's trunk and each reply by a member, each document's
  posting and its last edit, those with an instant. A task's threads are
  never among them (seshat#128). No bodies.
  """
  @spec writes(Space.t()) :: [write()]
  def writes(w) do
    {kind, id} = space(w)
    house_writes(kind, id, posts_in(kind, id, ["house"]))
  end

  @doc """
  `writes/1` and `work_writes/1` together, `{writes, work_writes}`: the
  posts of both read at once.
  """
  @spec writes_and_work(Space.t()) :: {[write()], [write()]}
  def writes_and_work(w) do
    {kind, id} = space(w)

    {house, work} =
      kind
      |> posts_in(id, ["house" | @work_kinds])
      |> Enum.split_with(&(&1.thread_kind == "house"))

    {house_writes(kind, id, house),
     for(p <- work, p.at != nil and p.by_id != nil, do: Map.delete(p, :thread_kind))}
  end

  # The house's posts as writes, with its documents'.
  defp house_writes(kind, id, posts) do
    posts = Enum.map(posts, &Map.delete(&1, :thread_kind))

    documents =
      platform(fn ->
        Repo.all(
          from(f in HouseFile,
            where: f.space_kind == ^kind and f.space_id == ^id and f.kind not in ^@not_documents,
            order_by: [asc: f.path],
            select: %{
              path: f.path,
              meta: f.meta,
              posted_at: f.posted_at,
              edited_at: f.edited_at
            }
          )
        )
      end)
      |> Enum.flat_map(&document_writes/1)

    Enum.filter(posts, & &1.at) ++ documents
  end

  @doc """
  The members' writes in a task's threads and work document threads
  (seshat#128), `Writes.work_writes/1`'s rows: each trunk and reply with a
  member and an instant. No bodies.
  """
  @spec work_writes(Space.t()) :: [write()]
  def work_writes(w) do
    {kind, id} = space(w)

    for p <- posts_in(kind, id, @work_kinds),
        p.at != nil and p.by_id != nil,
        do: Map.delete(p, :thread_kind)
  end

  # A trunk is its thread's write, a reply its own when a member wrote it
  # (`Writes.thread_writes/2`).
  defp posts_in(kind, id, thread_kinds) do
    platform(fn ->
      Repo.all(
        from(p in HousePost,
          join: t in HouseThread,
          on: t.space_kind == p.space_kind and t.space_id == p.space_id and t.path == p.thread,
          where:
            p.space_kind == ^kind and p.space_id == ^id and t.thread_kind in ^thread_kinds and
              (p.number == 0 or not is_nil(p.by_id)),
          order_by: [asc: p.thread, asc: p.number, asc: p.path],
          select: %{
            thread: p.thread,
            number: p.number,
            path: p.path,
            title: t.title,
            by: p.by,
            by_id: p.by_id,
            at: p.at,
            vote: p.vote,
            reply: fragment("?->>'reply'", p.meta),
            thread_kind: t.thread_kind
          }
        )
      )
    end)
    |> Enum.map(&Map.put(post_write(&1), :thread_kind, &1.thread_kind))
  end

  defp post_write(%{number: 0} = p),
    do: %{
      kind: "thread",
      target: p.thread,
      path: p.thread,
      title: p.title,
      by: p.by,
      by_id: p.by_id,
      at: p.at,
      vote: nil
    }

  defp post_write(p),
    do: %{
      kind: "reply",
      target: p.thread,
      path: p.path,
      title: p.title,
      by: p.by,
      by_id: p.by_id,
      at: p.at,
      vote: p.vote,
      number: p.reply
    }

  # A document's posting, and its last edit as its editor's write (seshat#82).
  defp document_writes(%{path: path, meta: meta} = d) do
    title = meta["title"] || Path.basename(path)

    posted =
      if d.posted_at,
        do: [document_write(path, title, meta["by"], meta["by_id"], d.posted_at)],
        else: []

    edited =
      if d.edited_at,
        do: [document_write(path, title, meta["edited_by"], meta["edited_by_id"], d.edited_at)],
        else: []

    posted ++ edited
  end

  defp document_write(path, title, by, by_id, at),
    do: %{
      kind: "document",
      target: path,
      path: path,
      title: title,
      by: by,
      by_id: by_id,
      at: at,
      vote: nil
    }

  @doc """
  What the house's search reads (seshat#80), as `Search` builds it today:
  for `scope` `"everything"` or `"threads"` each house thread (its trunk
  and replies' words, `at` its last reply's instant or its posting), for
  `"everything"` or `"records"` each document (its words without front
  matter, `at` its posting), and for `"everything"` or `"charter"` the
  charter (`CONTRACT.md` and `SHEET.md`, or a succession's
  `WORKSPACE.md`), whole. `by_ids` is who wrote it. A thread's
  `reacts.md` is never among them (seshat#161). Unscored and
  unfiltered: matching stays the caller's.
  """
  @spec search_rows(Space.t(), String.t()) :: [search_row()]
  def search_rows(w, scope) do
    in? = &(scope in ["everything", &1])

    if(in?.("threads"), do: thread_rows(w), else: []) ++
      if(in?.("records"), do: document_rows(w), else: []) ++
      if in?.("charter"), do: charter_rows(w), else: []
  end

  defp thread_rows(w) do
    {kind, id} = space(w)

    platform(fn ->
      Repo.all(
        from(p in HousePost,
          join: t in HouseThread,
          on: t.space_kind == p.space_kind and t.space_id == p.space_id and t.path == p.thread,
          where: p.space_kind == ^kind and p.space_id == ^id and t.thread_kind == "house",
          order_by: [asc: p.thread, asc: p.number, asc: p.path],
          select: %{thread: p.thread, title: t.title, posters: t.posters, text: p.text}
        )
      )
    end)
    |> Enum.chunk_by(& &1.thread)
    |> Enum.map(fn [first | _] = posts ->
      parsed = Enum.map(posts, &Words.front_matter(&1.text))
      {trunk_meta, _} = hd(parsed)
      {last_meta, _} = List.last(parsed)

      %{
        type: "thread",
        path: first.thread,
        title: first.title,
        at: last_meta["at"] || trunk_meta["posted_at"],
        text: Enum.map_join(parsed, "\n\n", &elem(&1, 1)),
        by_ids: first.posters
      }
    end)
  end

  defp document_rows(w) do
    {kind, id} = space(w)

    platform(fn ->
      Repo.all(
        from(f in HouseFile,
          where: f.space_kind == ^kind and f.space_id == ^id and f.kind not in ^@not_documents,
          order_by: [asc: f.path],
          select: %{path: f.path, meta: f.meta, text: f.text}
        )
      )
    end)
    |> Enum.map(fn f ->
      {_meta, body} = Words.front_matter(f.text)

      %{
        type: "document",
        path: f.path,
        title: f.meta["title"] || Path.basename(f.path),
        at: f.meta["posted_at"],
        text: body,
        by_ids: [f.meta["by_id"]]
      }
    end)
  end

  defp charter_rows(w) do
    for {path, title} <- charter(w),
        text = file(w, path),
        is_binary(text),
        do: %{type: "charter", path: path, title: title, at: nil, text: text, by_ids: []}
  end

  defp charter(%Space{kind: :succession}),
    do: [{@workspace_md, "The succession's workspace"}]

  defp charter(_house),
    do: [{@contract, "The household contract"}, {@sheet, "The house's sign-up sheet"}]

  defp platform(fun), do: Scope.platform(fun)
end
