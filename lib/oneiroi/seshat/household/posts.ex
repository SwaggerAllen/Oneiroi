defmodule Oneiroi.Seshat.Household.Posts do
  @moduledoc """
  A post (seshat#59, #60): a thread, a thread on a document, or a
  household document, through the gate (seshat#153), with its mentions and
  the round after.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Documents
  alias Oneiroi.Seshat.Household.Replies
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Sunna

  @trunk "trunk.md"

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`. `origin: :work` says a resident posts from a
  # work session, whose post starts no round in a house thread
  # (seshat#132). `task` with `doc` posts in that task's work document
  # thread on the document (seshat#129), opening it the first time.
  def post(%Actor{} = actor, attrs, opts \\ []) when is_map(attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    with {:ok, w} <- Workspace.core_participate(actor, Keyword.get(opts, :space, :house)),
         :ok <- Workspace.core_may_post(actor, w),
         :ok <- no_ballot(w, attrs["ballot"]),
         {:ok, view} <- Workspace.core_provision_for_write(w) do
      case {attrs["kind"] || "thread", attrs["doc"]} do
        # A document has one thread in the house (seshat#109): a post on
        # one that has it is a reply there, or, with no words, the thread.
        {"thread", doc} when is_binary(doc) ->
          on_doc(actor, w, view, {doc, attrs}, opts)

        {"thread", _none} ->
          post_thread(actor, w, view, attrs, Keyword.get(opts, :turn_ref))
          |> Replies.rounds_after(w, actor, attrs, opts)
          |> Turns.mentions_mentioned(w, actor, attrs, nil)

        _document ->
          Documents.post_document(actor, w, view, attrs, Keyword.get(opts, :turn_ref))
      end
    end
  end

  # The thread on a document a post answers or opens: the task's work
  # document thread when `task` names one (seshat#129), else the house's.
  defp on_doc(actor, w, view, {doc, attrs}, opts) do
    with {:ok, task} <- task_context(w, attrs["task"]) do
      attrs = Map.put(attrs, "task", task)
      doc_post(actor, w, view, attrs, Documents.doc_thread(view, doc, task), opts)
    end
  end

  # A house document thread: the house's rounds and mentions. A work
  # document thread: none of either (seshat#132, #133), a link line in
  # its task's thread for the words posted (seshat#130), and who it wakes
  # is sunna#189's.
  defp doc_post(actor, w, view, %{"task" => nil} = attrs, nil, opts) do
    Documents.post_doc_thread(actor, w, view, attrs, Keyword.get(opts, :turn_ref))
    |> Replies.rounds_after(w, actor, attrs, opts)
    |> Turns.mentions_mentioned(w, actor, attrs, nil)
  end

  defp doc_post(actor, w, view, %{"task" => task} = attrs, nil, opts) do
    with {:ok, posted} <- Documents.post_doc_thread(actor, w, view, attrs) do
      text = to_string(attrs["content"] || "")

      _ =
        if String.trim(text) != "",
          do:
            TaskThreads.link(w.id, task, %{
              thread: posted.path,
              reply: 0,
              doc: posted.doc,
              author: Workspace.core_author(w, actor).name,
              text: text
            })

      _ =
        TaskThreads.post_wakes(
          w.id,
          task,
          %{thread: posted.path, reply: 0},
          actor,
          Keyword.get(opts, :origin)
        )

      {:ok, Turns.mentions_task_note(posted, w, actor, attrs)}
    end
  end

  defp doc_post(actor, w, _view, attrs, t, opts), do: on_existing(actor, w, t, attrs, opts)

  # The task a document post is for (seshat#129): one of the house's
  # queue, named by its number. A succession's workspace has no task
  # threads.
  defp task_context(_w, nil), do: {:ok, nil}

  defp task_context(%Space{kind: :household} = w, task) do
    with n when is_integer(n) <- Workspace.files_integer(task) || parsed(task),
         %{} <- Sunna.queue_task(w.id, n) do
      {:ok, n}
    else
      _unknown ->
        {:error, Error.new(:seshat_household_invalid, :seshat_household_post_task_unknown)}
    end
  end

  defp task_context(_w, _task),
    do: {:error, Error.new(:seshat_workspace_off, :seshat_workspace_no_task_threads)}

  defp parsed(task) do
    case Integer.parse(to_string(task)) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  # A ballot is the house's (seshat#63); a succession's workspace runs
  # none (seshat#114).
  defp no_ballot(_w, nil), do: :ok

  defp no_ballot(w, _ballot) do
    if Workspace.runs?(w, :ballots),
      do: :ok,
      else: {:error, Error.new(:seshat_workspace_off, :seshat_workspace_no_ballots)}
  end

  defp on_existing(actor, w, t, attrs, opts) do
    text = to_string(attrs["content"] || "")

    if String.trim(text) == "" do
      {:ok, Map.merge(t, %{existing: true, ballot: nil})}
    else
      with {:ok, r} <-
             Replies.reply(actor, t.path, %{"content" => text},
               space: Workspace.space(w),
               origin: Keyword.get(opts, :origin),
               turn_ref: Keyword.get(opts, :turn_ref)
             ),
           do:
             {:ok,
              Map.merge(t, Map.take(r, [:note]))
              |> Map.merge(%{existing: true, reply: r.number, ballot: nil})}
    end
  end

  defp post_thread(actor, w, _view, attrs, ref) do
    title = Workspace.files_one_line(attrs["title"])
    text = to_string(attrs["content"] || "")
    ballot = attrs["ballot"]

    with :ok <- Workspace.files_titled(title),
         :ok <- Workspace.files_worded(text, ballot != nil) do
      Workspace.files_locked(w, fn view ->
        write_thread(actor, w, view, {title, text, ballot}, ref)
      end)
    end
  end

  defp write_thread(actor, w, view, {title, text, ballot}, ref) do
    thread = "threads/" <> Workspace.files_fresh_id(view, title)
    by = Workspace.core_author(w, actor)

    with :ok <-
           Turns.gate_gate(actor, w, view, thread, :post, %{
             kind: "new_thread",
             words: %{title: title, content: text},
             ref: ref
           }),
         {:ok, opened} <- Documents.open_ballot(w.id, thread, ballot, actor),
         meta =
           Documents.thread_meta(title, by, actor) ++
             Documents.ballot_meta(opened) ++
             Workspace.files_optional("written_in", ref),
         path = Path.join(thread, @trunk),
         changes = [
           {:create, path, Workspace.files_render(meta, text <> Documents.bundle_text(opened))}
           | Workspace.core_descriptor(view, Kinds.named("thread"))
         ],
         {:ok, _} <- Workspace.files_commit(view, changes, "Post: #{title}", by) do
      {:ok,
       %{path: thread, title: title, ballot: opened && Map.take(opened, [:ballot, :closes_at])}}
    end
  end
end
