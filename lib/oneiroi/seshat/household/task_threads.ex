defmodule Oneiroi.Seshat.Household.TaskThreads do
  @moduledoc """
  A house queue task's one thread (seshat#128): `threads/work-task-<n>`
  in the house's repository, opened with the task (on its opening, by
  `Oneiroi.Seshat.Household.Handlers.QueueIndex`) or by the first word or line
  that reaches it, whichever comes first, so a task opened before
  threads had kinds gets its thread the same way. Its trunk is the
  platform's and names its kind and its task, written once, so the kind
  is fixed for the thread's life.

  Written here: the platform's lines about the task (seshat#131), each
  under a key it is never written twice under, so a replayed handler or a
  retried job writes nothing twice; and the link line each person's post
  in one of the task's work document threads adds (seshat#130). Neither
  is a person's post: no `by_id`, so neither is ever unread, and neither
  starts a round or wakes anyone. What members say here is an ordinary
  reply (`Household.Replies`).

  A succession workspace's queue has none (seshat#119 to #126 keep its
  own threads): every function here answers `:none` there.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Sunna

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @trunk "trunk.md"
  @prefix "threads/work-task-"
  @first_words 80

  @doc "Task `n`'s thread's path."
  @spec path(pos_integer()) :: String.t()
  def path(n), do: @prefix <> Integer.to_string(n)

  @doc "The task a task thread's path names, or nil for any other path."
  @spec task_of(String.t()) :: pos_integer() | nil
  def task_of(@prefix <> n) do
    case Integer.parse(n) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  def task_of(_path), do: nil

  @doc """
  Task `n`'s thread, opened when it is not there yet: `{:ok, path}`;
  `:none` for a succession's queue or a task the house's queue has not.
  """
  @spec open(String.t(), pos_integer()) :: {:ok, String.t()} | :none | {:error, term()}
  def open(household_id, n) do
    with {:ok, w, task} <- house_task(household_id, n),
         {:ok, _view} <- Workspace.core_provision_for_write(w) do
      Workspace.files_locked(w, &opened(&1, n, task))
    end
  end

  defp opened(view, n, task) do
    thread = path(n)

    if Workspace.files_has?(view, Path.join(thread, @trunk)),
      do: {:ok, thread},
      else:
        committed(
          Workspace.files_commit(view, trunk(view, n, task), "#{thread} opened", @platform),
          thread
        )
  end

  defp trunk(view, n, task) do
    meta = [
      {"title", "Task ##{n}: #{task.title}"},
      {"by", @platform.name},
      {"by_kind", "platform"},
      {"thread_kind", "task"},
      {"task", Integer.to_string(n)},
      {"posted_at", Workspace.files_iso(Clock.now())}
    ]

    body =
      "Task ##{n}'s thread: the task's conversation, and the platform's lines about it. " <>
        "A mention here wakes nobody; ask with a queue question on the step."

    [
      {:create, Path.join(path(n), @trunk), Workspace.files_render(meta, body)}
      | Workspace.core_descriptor(view, Kinds.named("thread"))
    ]
  end

  @doc """
  One platform line in task `n`'s thread (seshat#131), the thread opened
  first: `key` names it, and a line already written under it is not
  written again (nil writes it whatever). `:ok`, `:none` where the task
  has no thread.
  """
  @spec line(String.t(), pos_integer(), String.t() | nil, String.t()) ::
          :ok | :none | {:error, term()}
  def line(household_id, n, key, text) do
    meta =
      [{"by", @platform.name}, {"by_kind", "platform"}] ++ Workspace.files_optional("line", key)

    append(household_id, n, key, meta, text)
  end

  @doc """
  The link line a person's post in a work document thread adds to its
  task's thread (seshat#130): its author, the document, its first words
  and a jump to the post (`thread`, `reply`, 0 for the thread's own
  trunk). Written once for each post.
  """
  @spec link(String.t(), pos_integer(), map()) :: :ok | :none | {:error, term()}
  def link(household_id, n, %{thread: thread, reply: reply, doc: doc, author: author} = l) do
    key = "link:#{thread}##{reply}"
    words = first_words(l.text)

    meta = [
      {"by", @platform.name},
      {"by_kind", "link"},
      {"line", key},
      {"link_thread", thread},
      {"link_reply", Integer.to_string(reply)},
      {"link_author", author},
      {"doc", doc}
    ]

    append(household_id, n, key, meta, "#{author} in #{doc}: #{words}")
  end

  @doc "A post's first words, as a link line quotes them."
  @spec first_words(String.t()) :: String.t()
  def first_words(text) do
    one = text |> to_string() |> String.replace(~r/\s+/u, " ") |> String.trim()

    if String.length(one) > @first_words,
      do: String.slice(one, 0, @first_words) <> "…",
      else: one
  end

  defp append(household_id, n, key, meta, text) do
    with {:ok, w, task} <- house_task(household_id, n),
         {:ok, _view} <- Workspace.core_provision_for_write(w) do
      Workspace.files_locked(w, &appended(&1, {n, task}, key, meta, text))
    end
  end

  defp appended(view, {n, task}, key, meta, text) do
    thread = path(n)

    opening =
      if Workspace.files_has?(view, Path.join(thread, @trunk)), do: [], else: trunk(view, n, task)

    if opening == [] and written?(view, thread, key),
      do: :ok,
      else: write_line(view, thread, opening, meta, text)
  end

  defp write_line(view, thread, opening, meta, text) do
    number = Workspace.files_next_reply(view, thread)

    meta =
      meta ++ [{"at", Workspace.files_iso(Clock.now())}, {"reply", Integer.to_string(number)}]

    change =
      {:create, Workspace.files_reply_path(thread, number, "oneiroi"),
       Workspace.files_render(meta, text)}

    case Workspace.files_commit(view, opening ++ [change], "#{thread} ##{number}", @platform) do
      {:ok, _} -> :ok
      failed -> failed
    end
  end

  defp written?(_view, _thread, nil), do: false

  defp written?(view, thread, key) do
    case Workspace.files_load_thread(view, thread) do
      {:ok, t} -> Enum.any?(t.replies, &(&1.meta["line"] == key))
      _none -> false
    end
  end

  @doc """
  Who a person's post in a task's thread or a work document thread
  wakes (sunna#189): Sunna's, handed the post. `origin` is where it was
  written: `:work` a resident's task session, any other resident's post
  her main chat, a person's the composer. `:none` for a thread no task
  owns.
  """
  @spec post_wakes(String.t(), pos_integer() | nil, map(), Oneiroi.Actor.t(), atom() | nil) ::
          :ok | :none
  def post_wakes(household_id, task, %{thread: thread, reply: reply}, actor, origin)
      when is_integer(task) do
    {:ok, _woken} =
      Sunna.task_post_wake(household_id, task, %{
        poster: actor,
        thread: thread,
        reply: reply,
        origin: origin_of(actor, origin)
      })

    :ok
  end

  def post_wakes(_household_id, _task, _post, _actor, _origin), do: :none

  defp origin_of(%{kind: :resident}, :work), do: "session"
  defp origin_of(%{kind: :resident}, _origin), do: "chat"
  defp origin_of(_actor, _origin), do: "composer"

  @doc """
  The tasks whose thread a line about a house document goes in
  (seshat#131): each with a ready or active step on it. [] for a
  succession's workspace and a house not yet named, whose documents no
  task can cite.
  """
  @spec working_on(Space.t(), String.t()) :: [pos_integer()]
  def working_on(%Space{kind: :household, cite_prefix: prefix} = w, doc)
      when is_binary(prefix),
      do:
        w.id
        |> Sunna.queue_tasks_working_on(prefix <> "doc/" <> doc)
        |> Enum.map(& &1.number)

  def working_on(%Space{}, _doc), do: []

  # The house's workspace and the task's row; `:none` for a succession's
  # queue, or a task its queue has not.
  defp house_task(household_id, n) when is_integer(n) do
    with %Space{kind: :household} = w <- Workspace.keyed(household_id),
         %{task: task} <- Sunna.queue_task(household_id, n) do
      {:ok, w, task}
    else
      _none -> :none
    end
  end

  defp house_task(_household_id, _n), do: :none

  defp committed({:ok, _}, thread), do: {:ok, thread}
  defp committed(failed, _thread), do: failed
end
