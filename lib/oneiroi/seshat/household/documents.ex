defmodule Oneiroi.Seshat.Household.Documents do
  @moduledoc """
  Document posts (seshat#83) and sharing modes (seshat#82): a thread
  opened on a household document, a document posted from the resident's
  own folder, the draft-changed reply, and the trunk's and the ballot's
  frontmatter that plain posts share.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Sunna

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  # The closing job by name, as an atom: it calls back into this module,
  # and an alias here would be the cycle the gate refuses.
  @ballot_worker :"Elixir.Oneiroi.Seshat.Household.HouseholdBallotWorker"
  @trunk "trunk.md"

  # ---- document posts (seshat#83) ----

  @doc false
  # A document post: a thread whose trunk is a citation of a household
  # document, flagged `doc:`, pinned at its latest commit, which reads as
  # the document itself; feedback on it is its replies. With `task` (a
  # number the caller checked) it is that task's work document thread
  # (seshat#129), its kind and task in its trunk, written once.
  def post_doc_thread(actor, %Space{} = w, view, attrs, ref \\ nil) do
    text = to_string(attrs["content"] || "")
    task = attrs["task"]

    with {:ok, path} <- Workspace.files_household_path(attrs["doc"]),
         false <- Kinds.container?(Kinds.kind_of(path)),
         doc when is_binary(doc) <- Workspace.files_file(view, path) || absent(path),
         {meta, _body} = Workspace.files_frontmatter(doc),
         title =
           Workspace.files_one_line(attrs["title"]) ||
             "On #{meta["title"] || Path.basename(path, ".md")}",
         :ok <- Workspace.files_titled(title) do
      Workspace.files_locked(w, &write_doc_thread(actor, w, &1, {path, title, text, task}, ref))
    else
      true -> {:error, Error.new(:seshat_household_invalid, :seshat_household_doc_post_thread)}
      other -> other
    end
  end

  defp write_doc_thread(actor, w, view, {path, title, text, task}, ref) do
    thread = "threads/" <> Workspace.files_fresh_id(view, title)
    by = Workspace.core_author(w, actor)
    commit = Workspace.files_doc_commit(view, path)

    # A task's threads take no turn's writes (seshat#132, #153): no turn, no quota.
    sheet = %{kind: "new_thread", words: %{title: title, content: text}, ref: ref}

    with :ok <- if(task, do: :ok, else: Turns.gate_gate(actor, w, view, thread, :post, sheet)),
         meta =
           thread_meta(title, by, actor) ++
             work_meta(task) ++
             Workspace.files_optional("written_in", ref) ++
             [{"doc", path}] ++ Workspace.files_optional("doc_commit", commit),
         body =
           "A document post on #{path}#{Workspace.files_draft_at(commit)}." <>
             if(String.trim(text) == "", do: "", else: "\n\n" <> text),
         changes = [
           {:create, Path.join(thread, @trunk), Workspace.files_render(meta, body)}
           | Workspace.core_descriptor(view, Kinds.named("thread"))
         ],
         {:ok, _} <- Workspace.files_commit(view, changes, "Post: #{title}", by) do
      {:ok,
       %{
         path: thread,
         title: title,
         doc: path,
         doc_commit: commit,
         ballot: nil,
         thread_kind: if(task, do: "work_doc", else: "house"),
         task: task
       }}
    end
  end

  defp work_meta(nil), do: []
  defp work_meta(task), do: [{"thread_kind", "work_doc"}, {"task", Integer.to_string(task)}]

  @doc false
  # A household document's one thread in the house (seshat#109): the
  # oldest house document thread posted on it, or nil; a task's work
  # document thread on it is the task's (seshat#129), never this one.
  def doc_thread(view, doc), do: doc_thread(view, doc, nil)

  @doc false
  # The thread on a document of one kind: the house's (`task` nil), or
  # task `task`'s work document thread on it.
  def doc_thread(view, doc, task) do
    case Workspace.files_household_path(doc) do
      {:ok, path} ->
        view
        |> Workspace.files_thread_ids()
        |> Enum.flat_map(&on_doc(view, "threads/" <> &1, path, task))
        |> Enum.min_by(&{&1.posted_at, &1.path}, fn -> nil end)
        |> then(&(&1 && Map.delete(&1, :posted_at)))

      _not_a_path ->
        nil
    end
  end

  defp on_doc(view, thread, path, task) do
    case Workspace.files_trunk_meta(view, thread) do
      %{"doc" => ^path} = meta ->
        if Workspace.files_thread_task(meta) == task and
             (task != nil or Workspace.files_thread_kind(meta) == "house"),
           do: [
             %{path: thread, title: meta["title"], doc: path, posted_at: meta["posted_at"] || ""}
           ],
           else: []

      _other ->
        []
    end
  end

  @doc false
  # The platform's line in a household document's one thread (seshat#110,
  # a review's decision), opening the thread under the platform's name
  # when it has none: never gated, never a member's quota.
  def platform_note(workspace, path, text) do
    Workspace.files_locked(Workspace.core_house(workspace), fn view ->
      commit = Workspace.files_doc_commit(view, path)

      case doc_thread(view, path) do
        nil -> platform_thread(view, path, commit, text)
        %{path: thread} -> platform_reply(view, {thread, path}, commit, text)
      end
    end)
  end

  defp platform_thread(view, path, commit, text) do
    thread = "threads/" <> Workspace.files_fresh_id(view, "on-" <> Path.basename(path, ".md"))

    meta =
      [
        {"title", "On #{Path.basename(path, ".md")}"},
        {"by", @platform.name},
        {"by_kind", "platform"},
        {"posted_at", Workspace.files_iso(Clock.now())},
        {"doc", path}
      ] ++ Workspace.files_optional("doc_commit", commit)

    body = "A document post on #{path}#{Workspace.files_draft_at(commit)}.\n\n" <> text

    changes = [
      {:create, Path.join(thread, @trunk), Workspace.files_render(meta, body)}
      | Workspace.core_descriptor(view, Kinds.named("thread"))
    ]

    with {:ok, _} <- Workspace.files_commit(view, changes, "Post: on #{path}", @platform),
         do: {:ok, %{path: thread}}
  end

  defp platform_reply(view, {thread, path}, commit, text) do
    number = Workspace.files_next_reply(view, thread)

    meta =
      [
        {"by", @platform.name},
        {"by_kind", "platform"},
        {"at", Workspace.files_iso(Clock.now())},
        {"reply", Integer.to_string(number)}
      ] ++ Workspace.files_optional("doc_commit", commit)

    change =
      {:create, Workspace.files_reply_path(thread, number, "oneiroi"),
       Workspace.files_render(meta, text)}

    with {:ok, _} <-
           Workspace.files_commit(view, [change], "Reply ##{number} on #{path}", @platform),
         do: {:ok, %{path: thread, reply: number}}
  end

  @doc false
  # After an edit, the line saying its draft changed. In the house it goes
  # in the thread of each task with a ready or active step on the
  # document, and nowhere when there is none (seshat#131): never in a
  # document thread, whose replies still carry the draft they answer.
  # A succession's workspace has no task threads, and keeps the line in
  # every thread on the document (seshat#83).
  def draft_changed(%Space{kind: :household} = w, path, from, to) do
    text =
      "Draft changed on #{path}: #{Workspace.files_short(from || "")} → #{Workspace.files_short(to)}."

    # Its undecided reviews are told too, once each (sunna#190).
    for n <- TaskThreads.working_on(w, path) do
      _ = TaskThreads.line(w.id, n, "draft:#{path}@#{to}", text)
      Sunna.task_draft_changed(w.id, n, w.cite_prefix <> "doc/" <> path, to)
    end

    :ok
  end

  # A succession's lines are written under the house's lock (seshat#162),
  # so its commit and its events keep the space's order; called from
  # inside an edit's or a promotion's step, it runs on in theirs.
  def draft_changed(%Space{} = w, path, from, to) do
    _ = Workspace.files_locked(w, &draft_lines(&1, path, from, to))
    :ok
  end

  defp draft_lines(view, path, from, to) do
    changes =
      for thread <- doc_threads(view, path) do
        number = Workspace.files_next_reply(view, thread)

        meta = [
          {"by", @platform.name},
          {"by_kind", "platform"},
          {"at", Workspace.files_iso(Clock.now())},
          {"reply", Integer.to_string(number)},
          {"draft", "changed"},
          {"doc_commit", to}
        ]

        {:create, Workspace.files_reply_path(thread, number, "oneiroi"),
         Workspace.files_render(
           meta,
           "Draft changed: #{Workspace.files_short(from || "")} → #{Workspace.files_short(to)}."
         )}
      end

    Workspace.files_commit(view, changes, "Draft changed: #{path}", @platform)
  end

  # The threads on a document (seshat#83): an imported space's from its
  # rows (seshat#162), one query; else every thread read for its trunk.
  defp doc_threads(%{model: w}, path), do: Enum.map(Workspace.model_discussed(w, path), & &1.path)

  defp doc_threads(view, path) do
    for id <- Workspace.files_thread_ids(view),
        thread = "threads/" <> id,
        {:ok, t} <- [Workspace.files_load_thread(view, thread)],
        t.trunk.meta["doc"] == path,
        do: thread
  end

  @doc false
  def thread_meta(title, by, actor),
    do: [
      {"title", title},
      {"by", by.name},
      {"by_kind", Atom.to_string(actor.kind)},
      {"by_id", actor.id},
      {"posted_at", Workspace.files_iso(Clock.now())}
    ]

  @doc false
  def open_ballot(_household_id, _thread, nil, _actor), do: {:ok, nil}

  def open_ballot(household_id, thread, ballot, actor) when is_map(ballot) do
    b = Map.new(ballot, fn {k, v} -> {to_string(k), v} end)

    with {:ok, opened} <-
           Gaia.open_household_ballot(
             household_id,
             thread,
             b["bundle"],
             b["term_days"],
             to_string(b["note"] || "a ballot opened in the household"),
             actor
           ),
         {:ok, _job} <-
           Jobs.enqueue(
             @ballot_worker,
             %{"household_id" => household_id, "ballot" => opened.ballot},
             scheduled_at: opened.closes_at
           ) do
      {:ok, Map.put(opened, :term_days, b["term_days"])}
    end
  end

  def open_ballot(_household_id, _thread, _other, _actor),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_ballot_shape)}

  @doc false
  def ballot_meta(nil), do: []

  def ballot_meta(o),
    do: [
      {"ballot", Integer.to_string(o.ballot)},
      {"term_days", Integer.to_string(o.term_days)},
      {"closes_at", Workspace.files_iso(o.closes_at)}
    ]

  @doc false
  def bundle_text(nil), do: ""

  def bundle_text(o) do
    items =
      o.bundle
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn
        {%{"rule" => r}, i} ->
          "#{i}. Rule: #{r}"

        {%{"setting" => k, "value" => v}, i} ->
          "#{i}. Setting: #{k} = #{Workspace.core_inspect_value(v)}"
      end)

    """


    ## Ballot ##{o.ballot}: the bundle, voted on as a unit

    #{items}

    Fixed when the ballot opened; nothing is added, changed or removed while it runs. Each eligible member may reply once with a vote of yes or no until #{Workspace.files_iso(o.closes_at)}. The whole bundle carries if more than half the members eligible at the close vote yes. Residents always count. Witnesses count while witnesses_vote is in effect.
    """
  end

  # A kind the platform renders (a task's index document, seshat#104) is
  # never written by a post: the queue is where it changes.
  defp not_rendered(path) do
    if Kinds.kind_of(path).access == :core,
      do: {:error, Error.new(:seshat_household_invalid, :seshat_household_document_rendered)},
      else: :ok
  end

  @doc false
  def post_document(actor, %Space{} = w, _view, attrs, ref \\ nil) do
    title = Workspace.files_one_line(attrs["title"])

    with :ok <- path_given(attrs["path"]),
         {:ok, path} <- Workspace.files_household_path(attrs["path"]),
         false <- Kinds.container?(Kinds.kind_of(path)),
         :ok <- not_rendered(path),
         :ok <- own_folder(actor, path),
         {:ok, sharing} <- sharing(attrs, actor),
         {:ok, text, source} <- words_from(actor, attrs),
         text = text || "",
         :ok <- Workspace.files_worded(text, false) do
      Workspace.files_locked(w, fn view ->
        write_document(actor, w, view, {path, title, text, sharing ++ source}, ref)
      end)
    else
      true ->
        {:error, Error.new(:seshat_household_invalid, :seshat_household_document_in_threads)}

      other ->
        other
    end
  end

  defp write_document(actor, w, view, {path, title, text, sharing}, ref) do
    by = Workspace.core_author(w, actor)

    meta =
      thread_meta(title || Path.basename(path, ".md"), by, actor) ++
        sharing ++
        Workspace.files_optional("written_in", ref)

    with false <- Workspace.files_has?(view, path),
         :ok <-
           Turns.gate_document_gate(actor, w, view, path, %{
             kind: "new_doc",
             words: %{title: title, content: text},
             ref: ref
           }),
         changes = [
           {:create, path, Workspace.files_render(meta, text)}
           | Workspace.core_descriptor(view, Kinds.kind_of(path))
         ],
         {:ok, _} <- Workspace.files_commit(view, changes, "Post: #{path}", by) do
      {:ok, %{path: path, title: title}}
    else
      true ->
        {:error,
         Error.new(:seshat_household_written, :seshat_household_document_exists, path: path)}

      other ->
        other
    end
  end

  # ---- sharing modes and the owner (seshat#82) ----

  # A document's sharing, as its front matter says it: `owner` mode (the
  # default), its owner the poster, who alone edits it while the others'
  # edits are feedback; `open`, everyone edits. Posted with `owner: false`
  # it has no owner and is open, for the flows a resident automates.
  defp sharing(attrs, %Actor{id: id}) do
    case {attrs["mode"] || "owner", attrs["owner"]} do
      {_mode, false} -> {:ok, [{"mode", "open"}]}
      {mode, _} when mode in ["owner", "open"] -> {:ok, [{"owner_id", id}, {"mode", mode}]}
      _other -> {:error, Error.new(:seshat_household_invalid, :seshat_household_mode_unknown)}
    end
  end

  # ---- the source-and-revision link (seshat#84) ----

  @doc false
  # A document's words, given (`content`) or copied from a file of the
  # resident's own (`from`, a path in her repository), which the copy
  # names as its source at the commit it was copied at, `<slug>:<path>@
  # <commit>`, so her local draft never becomes a quiet competing
  # edition; her own front matter stays behind.
  # A book and her reading of it stay hers (seshat#98).
  # Every citation form seshat#177 opens is resolved before the house is
  # reached, by the one resolver (`Oneiroi.Seshat.Citations.CopySource`, at the boundary), and
  # comes here as `copied`: its words and its provenance lines.
  def words_from(_actor, %{"copied" => %{text: text, front: front}}), do: {:ok, text, front}

  # Never reached through the boundary, which resolves every `from`;
  # refused rather than read past the resolver.
  def words_from(%Actor{}, %{"from" => from}) when is_binary(from),
    do:
      {:error,
       Error.new(:seshat_copy_refused, :seshat_household_source_unresolved,
         named: "from #{from}: not resolved; nothing was written"
       )}

  def words_from(_actor, attrs) do
    if is_binary(attrs["content"]), do: {:ok, attrs["content"], []}, else: {:ok, nil, []}
  end

  @doc false
  def absent(path),
    do:
      {:error,
       Error.new(:seshat_household_no_such_document, :seshat_household_edit_absent, path: path)}

  # A document posted with no path is told so first (2026-11-18, Lily's
  # letter #1175: the path's format, given alone, read as a format fault
  # through eight tries).
  defp path_given(path) do
    if is_binary(path) and String.trim(path) != "",
      do: :ok,
      else: {:error, Error.new(:seshat_household_no_path, :seshat_household_document_no_path)}
  end

  # Whose folder a household document goes in (seshat#81): a witness's
  # in human/<their name>/, made by its first file; a resident's in a
  # household kind's folder, never in human/.
  defp own_folder(%Actor{kind: :witness, id: id}, path) do
    case Gaia.witness_folder(id) do
      nil ->
        {:error, Error.new(:seshat_witness_unnamed, :seshat_household_witness_unnamed)}

      folder ->
        if String.starts_with?(path, "human/#{folder}/") and length(Path.split(path)) == 3,
          do: :ok,
          else:
            {:error,
             Error.new(:seshat_not_your_folder, :seshat_household_not_your_folder,
               path: path,
               folder: "human/#{folder}/"
             )}
    end
  end

  defp own_folder(%Actor{}, "human/" <> _ = path),
    do:
      {:error,
       Error.new(:seshat_household_invalid, :seshat_household_human_is_witnesses, path: path)}

  defp own_folder(%Actor{}, _path), do: :ok
end
