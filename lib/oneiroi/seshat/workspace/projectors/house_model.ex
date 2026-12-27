defmodule Oneiroi.Seshat.Workspace.Projectors.HouseModel do
  @moduledoc """
  Folds a house's or a succession workspace's file events (seshat#162,
  #163) into the read model's rows (`Store.HouseSpace`, `HouseCommit`,
  `HouseThread`, `HousePost`, `HouseFile`, `HouseReactsRev`), which
  `Household.Model` reads.

  - `HouseFileWritten`: a thread's trunk or reply is a post row, a
    thread's `reacts.md` a file row and a revision row at its `seq`,
    anything else a file row, its kind read off its path as the shelf
    reads it. A post's thread row is folded again from its post rows.
  - `HouseFileRemoved`: its row goes (a `reacts.md` leaves an empty
    revision), and its thread is folded again.
  - `HouseCommitRecorded`: the commit's row, and the space's head when
    the aggregate ruled it moves (`head: true`); a late record's
    (`head: false`) leaves the head where it is, so it never moves back.
  - `HouseImported`: every row of the space a lower `seq` wrote goes
    (the import wrote each file it found again, so what is left below it
    was gone before it, and the commits before it are no longer the
    model's: a pinned read at one reads Gitea, seshat#164); every thread
    is folded again; the import's commit is the head, and the space is
    imported.
  - `HouseSpaceRemoved`: every row of the space goes.
  - A house's units (`Store.HouseUnit`, seshat/household#5) follow the
    rows each commit, import or `HouseUnitsRefolded` leaves, in the same
    transaction: those of the documents and threads a commit touched,
    or every one.

  Every fold is the same rows for the same events, so a space folded
  commit by commit and the same files imported at once read the same.
  """
  # New to the log (conventions §16, apsu#39): eventual, from :current.
  # The streams are new with it; each space's files before it come in as
  # its one-time import's events (seshat#163), never by replaying the log.
  # A write waits on it by name (apsu#41). Its notices are off: the
  # commit's own thread notice is a page's signal.
  use Oneiroi.Projection,
    name: "seshat_house_model",
    consistency: :eventual,
    start_from: :current,
    notices: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseReactsRev
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Store.HouseThread
  alias Oneiroi.Seshat.Store.HouseUnit
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.HouseUnits

  @trunk "trunk.md"
  @reacts "reacts.md"

  fold(%Events.HouseFileWritten{} = e, _metadata, fn multi ->
    case place(e.path) do
      {:post, thread} ->
        multi
        |> Multi.insert(:post, post_row(e, thread), upsert(HousePost))
        |> refold([thread], e)

      {:reacts, thread} ->
        multi
        |> Multi.insert(:file, file_row(e, "reacts"), upsert(HouseFile))
        |> Multi.insert(:rev, rev_row(e, thread, e.text), upsert(HouseReactsRev))

      {:file, kind} ->
        Multi.insert(multi, :file, file_row(e, kind), upsert(HouseFile))
    end
  end)

  fold(%Events.HouseFileRemoved{} = e, _metadata, fn multi ->
    case place(e.path) do
      {:post, thread} ->
        multi
        |> Multi.delete_all(:post, at_path(HousePost, e))
        |> refold([thread], e)

      # Reacts as of a later commit are none (seshat#161).
      {:reacts, thread} ->
        multi
        |> Multi.delete_all(:file, at_path(HouseFile, e))
        |> Multi.insert(:rev, rev_row(e, thread, ""), upsert(HouseReactsRev))

      {:file, _kind} ->
        Multi.delete_all(multi, :file, at_path(HouseFile, e))
    end
  end)

  fold(%Events.HouseCommitRecorded{} = e, _metadata, fn multi ->
    multi = Multi.insert(multi, :commit, commit_row(e, e.paths || []), commit_upsert())

    multi =
      if e.head == true,
        do: Multi.insert(multi, :space, space_row(e, nil), head_upsert(e)),
        else: multi

    # The commit's files are folded: the units they touch follow them.
    units(multi, e, e.paths || :all)
  end)

  fold(%Events.HouseImported{} = e, _metadata, fn multi ->
    {kind, id} = key(e)

    below = fn schema ->
      # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
      from(r in schema,
        where: r.space_kind == ^kind and r.space_id == ^id and r.seq < ^e.seq
      )
    end

    multi =
      multi
      |> Multi.delete_all(:posts, below.(HousePost))
      |> Multi.delete_all(:files, below.(HouseFile))
      |> Multi.delete_all(:revs, below.(HouseReactsRev))
      |> Multi.delete_all(:commits, below.(HouseCommit))
      |> Multi.delete_all(:threads, space(HouseThread, e))
      |> Multi.run(:refold, fn repo, _changes ->
        threads =
          repo.all(
            # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
            from(p in HousePost,
              where: p.space_kind == ^kind and p.space_id == ^id,
              distinct: true,
              select: p.thread
            )
          )

        Enum.each(threads, &refold_thread(repo, e, &1))
        {:ok, length(threads)}
      end)

    # An empty repository has no head to name.
    multi =
      if is_binary(e.sha),
        do: Multi.insert(multi, :commit, commit_row(e, []), commit_upsert()),
        else: multi

    multi
    |> Multi.insert(:space, space_row(e, usec(e.at)),
      on_conflict: [
        set: [head_sha: e.sha, head_seq: e.seq, imported_at: usec(e.at), units_at: usec(e.at)]
      ],
      conflict_target: [:space_kind, :space_id]
    )
    |> units(e, :all)
  end)

  fold(%Events.HouseUnitsRefolded{} = e, _metadata, fn multi ->
    multi
    |> units(e, :all)
    |> Multi.insert(:space, %{space_row(e, nil) | units_at: usec(e.at)},
      on_conflict: [set: [units_at: usec(e.at)]],
      conflict_target: [:space_kind, :space_id]
    )
  end)

  # The repository is kept (seshat#162, sima-qian#77); its rows are not.
  fold(%Events.HouseSpaceRemoved{} = e, _metadata, fn multi ->
    multi
    |> Multi.delete_all(:posts, space(HousePost, e))
    |> Multi.delete_all(:files, space(HouseFile, e))
    |> Multi.delete_all(:revs, space(HouseReactsRev, e))
    |> Multi.delete_all(:threads, space(HouseThread, e))
    |> Multi.delete_all(:commits, space(HouseCommit, e))
    |> Multi.delete_all(:units, space(HouseUnit, e))
    |> Multi.delete_all(:space, space(HouseSpace, e))
  end)

  # A house's units, folded again from the rows this transaction wrote
  # (seshat/household#5): those of what `paths` touch, or all.
  defp units(multi, e, paths),
    do: Multi.run(multi, :units, fn repo, _changes -> HouseUnits.refold(repo, key(e), paths) end)

  # ---- where a file goes ----

  # A thread's trunk and its replies are posts; its `reacts.md` is the
  # reacts sidecar (seshat#161); every other file is a file row.
  defp place(path) do
    case String.split(path, "/") do
      ["threads", id, @trunk] -> {:post, "threads/" <> id}
      ["threads", id, "replies", _ | _] -> {:post, "threads/" <> id}
      ["threads", id, @reacts] -> {:reacts, "threads/" <> id}
      _other -> {:file, file_kind(path)}
    end
  end

  # A shelf document's kind as `Files.document_entries/1` lists it: a
  # household kind's folder, not a container's, at its kind's depth, never
  # a descriptor; else a descriptor, else the house's own (a root render,
  # anything else the repository holds).
  defp file_kind(path) do
    folder = path |> String.split("/") |> hd()
    kind = Enum.find(Kinds.household(), &(&1.folder == folder))

    cond do
      Path.basename(path) == Kinds.descriptor_name() -> "descriptor"
      shelved?(kind, path) -> kind.kind
      true -> "house"
    end
  end

  defp shelved?(nil, _path), do: false

  defp shelved?(kind, path), do: not Kinds.container?(kind) and in_folder?(kind, path)

  # As `Files`' own: a witness's in the folder named for them
  # (seshat#81), a promoted copy at her path under hers (seshat#99), a
  # task's index document under its project (seshat#104).
  defp in_folder?(%{kind: "human"}, path), do: length(Path.split(path)) == 3
  defp in_folder?(%{kind: "shared"}, path), do: length(Path.split(path)) >= 3
  defp in_folder?(%{kind: "task"}, path), do: length(Path.split(path)) == 3
  defp in_folder?(kind, path), do: Path.dirname(path) == kind.folder

  # ---- the rows ----

  defp post_row(e, thread) do
    {kind, id} = key(e)
    {meta, _body} = Words.front_matter(e.text)
    trunk? = e.path == Path.join(thread, @trunk)

    %HousePost{
      space_kind: kind,
      space_id: id,
      path: e.path,
      thread: thread,
      number: if(trunk?, do: 0, else: reply_number(e.path, meta)),
      blob_sha: e.blob_sha,
      meta: meta,
      text: e.text,
      by: meta["by"],
      by_id: meta["by_id"],
      by_kind: meta["by_kind"],
      at: instant(if trunk?, do: meta["posted_at"], else: meta["at"]),
      vote: meta["vote"],
      in_reply_to: meta["in_reply_to"],
      doc_commit: meta["doc_commit"],
      last_commit: e.last_commit || e.sha,
      seq: e.seq
    }
  end

  # A reply's number is its file's (`Words.reply_path/3`), else its front
  # matter's, and never 0, which is a trunk's.
  defp reply_number(path, meta) do
    prefix = path |> Path.basename() |> String.split("-", parts: 2) |> hd()

    case {positive(prefix), positive(meta["reply"])} do
      {n, _} when is_integer(n) -> n
      {nil, n} when is_integer(n) -> n
      {nil, nil} -> 1
    end
  end

  defp positive(text) do
    case Integer.parse(to_string(text || "")) do
      {n, ""} when n > 0 -> n
      _none -> nil
    end
  end

  defp file_row(e, kind) do
    {space_kind, id} = key(e)
    {meta, _body} = Words.front_matter(e.text)

    %HouseFile{
      space_kind: space_kind,
      space_id: id,
      path: e.path,
      kind: kind,
      blob_sha: e.blob_sha,
      meta: meta,
      text: e.text,
      title: meta["title"] || Path.basename(e.path),
      by_id: meta["by_id"],
      posted_at: instant(meta["posted_at"]),
      edited_at: instant(meta["edited_at"]),
      edited_by_id: meta["edited_by_id"],
      last_commit: e.last_commit || e.sha,
      seq: e.seq
    }
  end

  defp rev_row(e, thread, text) do
    {kind, id} = key(e)
    %HouseReactsRev{space_kind: kind, space_id: id, thread: thread, seq: e.seq, text: text}
  end

  defp commit_row(e, paths) do
    {kind, id} = key(e)

    %HouseCommit{
      space_kind: kind,
      space_id: id,
      seq: e.seq,
      sha: e.sha,
      at: usec(e.at),
      paths: paths
    }
  end

  defp space_row(e, imported_at) do
    {kind, id} = key(e)

    %HouseSpace{
      space_kind: kind,
      space_id: id,
      head_sha: Map.get(e, :sha),
      head_seq: Map.get(e, :seq, 0),
      imported_at: imported_at,
      units_at: imported_at
    }
  end

  # The space's head is the commit the aggregate last moved it to: a
  # late record's `seq` is the stream's order, not the repository's, so
  # the aggregate rules (`head`) and only a moving commit is upserted.
  defp head_upsert(_e),
    do: [
      on_conflict: {:replace, [:head_sha, :head_seq]},
      conflict_target: [:space_kind, :space_id]
    ]

  # A sha is one commit's row, at the latest `seq` that recorded it: an
  # import may sit at a sha a commit already recorded (seshat#163).
  defp commit_upsert,
    do: [
      on_conflict: {:replace, [:seq, :at, :paths]},
      conflict_target: [:space_kind, :space_id, :sha]
    ]

  # A file written again replaces its row whole.
  defp upsert(schema) do
    keys = schema.__schema__(:primary_key)
    [on_conflict: {:replace_all_except, keys}, conflict_target: keys]
  end

  # ---- a thread, from its posts ----

  defp refold(multi, threads, e) do
    Multi.run(multi, :thread, fn repo, _changes ->
      Enum.each(threads, &refold_thread(repo, e, &1))
      {:ok, threads}
    end)
  end

  # A thread as a listing shows it (`Files.thread_summary/3`), from its
  # post rows alone: its trunk's front matter, its replies counted, its
  # last reply's instant and number, every poster. No trunk, no thread
  # (`Files.thread_ids/1`).
  defp refold_thread(repo, e, thread) do
    {kind, id} = key(e)

    posts =
      repo.all(
        # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
        from(p in HousePost,
          where: p.space_kind == ^kind and p.space_id == ^id and p.thread == ^thread,
          order_by: [asc: p.path],
          select: %{path: p.path, meta: p.meta, seq: p.seq}
        )
      )

    trunk_path = Path.join(thread, @trunk)

    case Enum.split_with(posts, &(&1.path == trunk_path)) do
      {[trunk], replies} ->
        row = thread_row(kind, id, thread, trunk, replies, Enum.max(Enum.map(posts, & &1.seq)))
        repo.insert!(row, upsert(HouseThread))

      _no_trunk ->
        repo.delete_all(
          # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
          from(t in HouseThread,
            where: t.space_kind == ^kind and t.space_id == ^id and t.path == ^thread
          )
        )
    end
  end

  defp thread_row(kind, id, thread, trunk, replies, seq) do
    m = trunk.meta
    last = List.last(replies)
    last_at = last && last.meta["at"]

    %HouseThread{
      space_kind: kind,
      space_id: id,
      path: thread,
      title: m["title"],
      by: m["by"],
      by_id: m["by_id"],
      posted_at: m["posted_at"],
      thread_kind: thread_kind(m),
      task: thread_task(m),
      doc: m["doc"],
      replies: length(replies),
      last_reply_at: last_at,
      # `Words.last_reply/1`: the greatest reply number, 0 for none.
      last_reply_number: Enum.max([0 | Enum.map(replies, &(positive(&1.meta["reply"]) || 0))]),
      # `Words.poster_ids/1`: the trunk's poster first, then each reply's.
      posters: [m["by_id"] | Enum.map(replies, & &1.meta["by_id"])],
      sort_at: latest(instant(m["posted_at"]), instant(last_at)),
      seq: seq
    }
  end

  # As `Words.thread_kind/1` and `thread_task/1` read a trunk: the model
  # calls no `Household` module but the `Words` leaf.
  defp thread_kind(%{"thread_kind" => kind}) when kind in ["task", "work_doc"], do: kind
  defp thread_kind(_meta), do: "house"

  defp thread_task(meta) do
    with true <- thread_kind(meta) != "house",
         {n, ""} <- Integer.parse(to_string(meta["task"] || "")) do
      n
    else
      _house -> nil
    end
  end

  defp latest(nil, b), do: b
  defp latest(a, nil), do: a
  defp latest(a, b), do: if(DateTime.compare(a, b) == :lt, do: b, else: a)

  # ---- keys and instants ----

  defp key(e), do: {e.space_kind, e.space_id}

  defp space(schema, e) do
    {kind, id} = key(e)

    # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
    from(r in schema, where: r.space_kind == ^kind and r.space_id == ^id)
  end

  defp at_path(schema, e) do
    {kind, id} = key(e)

    # oneiroi:allow projector_scope: the space's id is unique across the store, and every row is within it
    from(r in schema, where: r.space_kind == ^kind and r.space_id == ^id and r.path == ^e.path)
  end

  # The front matter's instant, as `Writes` reads it; nil when it is none.
  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> usec(at)
      _other -> nil
    end
  end

  defp instant(_none), do: nil

  defp usec(%DateTime{microsecond: {us, _}} = at), do: %{at | microsecond: {us, 6}}
  defp usec(nil), do: nil
end
