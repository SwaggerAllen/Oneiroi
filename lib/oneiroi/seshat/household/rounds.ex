defmodule Oneiroi.Seshat.Household.Rounds do
  @moduledoc """
  Round-robin threads (seshat#89) and a witness's notices from the
  house: a thread's round settings, the pushes, the unread count and
  the read mark.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Replies
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace

  @none %{count: 0, threads: %{}, seen: %{}}

  @doc false
  # `space:` as a reply's (seshat#114): a succession workspace's threads
  # run the house's rounds too (seshat#122), her pass there the house's
  # skip.
  def rounds(actor, thread_name, what, opts \\ [])

  def rounds(%Actor{kind: :resident} = actor, thread_name, what, opts)
      when what in [:skip, :out, :in] do
    with {:ok, %{id: household_id}} <-
           Workspace.core_participate(actor, Keyword.get(opts, :space, :house)),
         :ok <- rounds_on(household_id),
         thread when is_binary(thread) <-
           Workspace.files_thread_path(thread_name) || Workspace.files_no_thread(thread_name),
         {:ok, r} <- rounds_step(actor, household_id, thread, what) do
      {:ok, %{thread: thread, rounds: r}}
    end
  end

  def rounds(%Actor{}, _thread_name, _what, _opts),
    do: {:error, Error.new(:seshat_household_rounds, :seshat_household_rounds_resident)}

  @doc false
  # Whom a message in the thread may be sent to (seshat#124): a member's
  # read; [] where the space runs no single turns, or it is no member's.
  def recipients(%Actor{} = actor, thread_name, opts \\ []) do
    with {:ok, w} <- Workspace.core_participate(actor, Keyword.get(opts, :space, :house)),
         thread when is_binary(thread) <- Workspace.files_thread_path(thread_name) do
      Turns.household_rounds_recipients(w, thread)
    else
      _none -> []
    end
  end

  @doc false
  # Her answer kept from a turn the window closed, posted by her
  # (brain#149): never automatically, always as a reply of hers.
  # `attrs`, the rest of her call: words or a vote beside `kept` would be
  # a second answer, refused by name; `in_reply_to` rides along.
  def post_kept(actor, thread_name, turn_id, attrs \\ %{})

  def post_kept(%Actor{kind: :resident} = actor, thread_name, turn_id, attrs) do
    with :ok <- kept_alone(attrs),
         {:ok, household_id} <- Workspace.core_member_household(actor),
         :ok <- rounds_on(household_id),
         thread when is_binary(thread) <-
           Workspace.files_thread_path(thread_name) || Workspace.files_no_thread(thread_name) do
      reply = fn actor, thread, words ->
        Replies.reply(actor, thread, Map.put(words, "in_reply_to", attrs["in_reply_to"]),
          turn_ref: attrs["written_in"]
        )
      end

      Turns.household_rounds_post_kept(actor, household_id, thread, to_string(turn_id), reply)
    end
  end

  def post_kept(%Actor{}, _thread_name, _turn_id, _attrs),
    do: {:error, Error.new(:seshat_household_rounds, :seshat_household_kept_resident)}

  defp rounds_step(actor, household_id, thread, :skip),
    do: Turns.household_rounds_skip(actor, household_id, thread)

  defp rounds_step(actor, household_id, thread, what),
    do: Turns.household_rounds_opt(actor, household_id, thread, what == :out)

  defp kept_alone(attrs) do
    if Enum.any?(["content", "vote"], &(Workspace.files_blank(attrs[&1]) != nil)),
      do:
        {:error, Error.new(:seshat_household_kept_with_words, :seshat_household_kept_with_words)},
      else: :ok
  end

  defp rounds_on(household_id) do
    if Turns.household_rounds_on?(household_id),
      do: :ok,
      else: {:error, Error.new(:seshat_household_rounds, :seshat_household_rounds_off)}
  end

  @doc false
  def pushes(%Actor{kind: :witness} = actor) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         do: {:ok, Gaia.household_pushes(household_id, actor.id)}
  end

  def pushes(%Actor{}),
    do: {:error, Error.new(:seshat_household_residents_write, :seshat_household_pushes_witness)}

  @doc false
  def set_push(%Actor{kind: :witness} = actor, kind, on) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         :ok <- Gaia.set_household_push(household_id, to_string(kind || ""), on, actor),
         do: {:ok, Gaia.household_pushes(household_id, actor.id)}
  end

  def set_push(%Actor{}, _kind, _on),
    do: {:error, Error.new(:seshat_household_residents_write, :seshat_household_set_push_witness)}

  @doc false
  def clear_suspension(%Actor{kind: :witness} = actor, resident_id) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         do: Turns.household_rounds_clear(actor, household_id, to_string(resident_id || ""))
  end

  def clear_suspension(%Actor{}, _resident_id),
    do: {:error, Error.new(:seshat_rounds_not_her_witness, :seshat_rounds_clear_resident)}

  @doc false
  def unread(%Actor{kind: :witness} = actor) do
    Workspace.core_reading(actor, :house, fn ws ->
      with {:ok, view} <- Workspace.core_read_view(ws),
           do: {:ok, counted(actor, "house:" <> ws.id, Turns.gate_writes(view))}
    end)
  end

  def unread(%Actor{}), do: {:ok, @none}

  @doc false
  # Work's unread (seshat#128): the members' posts in the task's threads
  # and work document threads after the witness's mark, under a subject
  # of its own, `work:<household>`, so the house's and Work's are read
  # apart. The platform's lines and link lines are never unread.
  def work_unread(%Actor{kind: :witness} = actor) do
    Workspace.core_reading(actor, :house, fn ws ->
      with {:ok, view} <- Workspace.core_read_view(ws), do: {:ok, work_counted(actor, ws, view)}
    end)
  end

  def work_unread(%Actor{}), do: {:ok, @none}

  @doc false
  # Work's unread over a view the caller already holds (Work's list,
  # seshat#128), so its threads and its unread are one read of the house.
  def work_counted(%Actor{kind: :witness} = actor, ws, view),
    do: counted(actor, "work:" <> ws.id, Turns.gate_work_writes(view))

  def work_counted(%Actor{}, _ws, _view), do: @none

  @doc false
  # The house's unread and Work's together (seshat#96, #128), from one
  # read of the house's tree: the unread count reads both on every load.
  def unreads(%Actor{kind: :witness} = actor) do
    Workspace.core_reading(actor, :house, fn ws ->
      with {:ok, view} <- Workspace.core_read_view(ws) do
        # Both read once: the posts of both, then the marks of both.
        {writes, work} = Turns.gate_writes_and_work(view)
        {house_subject, work_subject} = {"house:" <> ws.id, "work:" <> ws.id}
        marks = Gaia.seen_of(actor.id, [house_subject, work_subject])

        {:ok,
         %{
           house: counted(actor, house_subject, writes, marks[house_subject]),
           work: counted(actor, work_subject, work, marks[work_subject])
         }}
      end
    end)
  end

  def unreads(%Actor{}), do: {:ok, %{house: @none, work: @none}}

  # `marks`: the subject's, when the caller read them already.
  defp counted(actor, subject, writes, marks \\ nil) do
    marks = marks || Gaia.seen(actor.id, subject)
    baseline = Map.get(marks, "*") || set_baseline(actor, subject)

    mark = &later(Map.get(marks, &1), baseline)

    threads =
      for w <- writes,
          w.kind in ["thread", "reply"],
          w.by_id != actor.id,
          DateTime.compare(w.at, mark.(w.target)) == :gt,
          reduce: %{},
          do: (acc -> Map.update(acc, w.target, 1, &(&1 + 1)))

    # Where each thread with unread was read up to: a thread opens at
    # the first post after it (seshat#97).
    seen = Map.new(threads, fn {path, _n} -> {path, mark.(path)} end)

    %{count: threads |> Map.values() |> Enum.sum(), threads: threads, seen: seen}
  end

  # A first look: everything before now counts as seen.
  # Written once the read's transaction ends (`Core.after_reading/1`).
  defp set_baseline(actor, subject) do
    now = Clock.now()

    :ok =
      Workspace.core_after_reading(fn ->
        _ = Gaia.mark_seen(actor.id, subject, "*", now, actor)
      end)

    now
  end

  defp later(nil, b), do: b

  defp later(a, b), do: if(DateTime.compare(a, b) == :gt, do: a, else: b)

  @doc false
  # No thread: the whole house read up to `at` (the witness, 2026-11-20:
  # "a mark-all read button for each workspace"), its baseline moved on,
  # which every thread's unread counts from when it is later than the
  # thread's own mark.
  # `of`: `:house`, the default, or `:work`, Work's own mark (seshat#128).
  def mark_seen(actor, thread, at, of \\ :house)

  def mark_seen(%Actor{kind: :witness} = actor, nil, %DateTime{} = at, of) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         do: Gaia.mark_seen(actor.id, "#{of}:" <> household_id, "*", at, actor)
  end

  def mark_seen(%Actor{kind: :witness} = actor, thread, %DateTime{} = at, of) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         path when is_binary(path) <-
           Workspace.files_thread_path(thread) || Workspace.files_no_thread(thread),
         do: Gaia.mark_seen(actor.id, "#{of}:" <> household_id, path, at, actor)
  end

  def mark_seen(%Actor{}, _thread, _at, _of), do: :ok
end
