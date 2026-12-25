defmodule Oneiroi.Seshat.Turns.Mentions do
  @moduledoc """
  Mentions (seshat#86), mutes and the watch (gaia#32, seshat#62): who a
  text names, the wake or the banked note a mention brings, a member's
  mutes, and a resident's watch on a thread.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Turns.SheetTurns
  alias Oneiroi.Seshat.Turns.Wakes
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space

  @house_wake_worker :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"
  @task_note "A mention in a task's thread wakes nobody; ask with a queue question."

  # ---- mentions (seshat#86; design/workspaces.md §6) ----

  @doc false
  # A post or a reply naming a member, `@<name>` (a resident's name or
  # slug, a witness's name or name-folder) or `@all`, is a post and a
  # request to wake them: a resident's chat woken with a note saying
  # where, never the words (the house wakes' own job), or on the sign-up
  # sheet with the post inline and her index (seshat#156); a witness's
  # devices pushed, content-free. A member who muted the house or the
  # thread is not woken, and one kept from the house neither (gaia#74):
  # the mention waits in her next index. A wake is a request, never an
  # obligation, and never a turn.
  def mentioned({:ok, posted} = ok, workspace, %Actor{} = actor, attrs, reply) do
    w = Workspace.core_house(workspace)

    # A succession's workspace mentions nobody (seshat#114).
    if Workspace.runs?(w, :mentions), do: mention(ok, posted, w, actor, attrs, reply), else: ok
  end

  def mentioned(other, _household_id, _actor, _attrs, _reply), do: other

  # A mention in a task's thread or a work document thread is plain text
  # (seshat#133): it wakes nobody, and the caller is told a queue
  # question is the way to ask.
  defp mention(ok, %{thread_kind: kind}, _w, _actor, _attrs, _reply) when kind != "house",
    do: ok

  defp mention(ok, posted, w, actor, attrs, reply) do
    household_id = w.id
    text = "#{attrs["title"]}\n#{attrs["content"]}"
    by = Workspace.core_author(w, actor)

    turns = taking_turns(household_id, posted.path)

    for m <- named_in(household_id, text), m.id != actor.id do
      cond do
        Gaia.household_muted?(household_id, m.id, posted.path) ->
          bank_mention(household_id, m, posted, reply, by)

        # A `self` resident is never woken by the house's conversation on
        # the sheet (gaia#74): her mention banks.
        m.kind == "resident" and SheetTurns.on?(household_id) and
            Gaia.household_wake_profile(household_id, "resident", m.id) == "self" ->
          bank_mention(household_id, m, posted, reply, by)

        m.id in turns ->
          :her_turn_wakes_her

        true ->
          wake_mentioned(household_id, m, mention_note(by, posted, reply), {posted, reply, by})
      end
    end

    ok
  end

  # Where the thread's rounds run, a resident in them is woken by her turn,
  # which the mention moved first (gaia#59), never by the mention as well;
  # so is one opted out whose granted turn is live (gaia#60). One opted out
  # with no turn still hears the mention.
  defp taking_turns(household_id, thread) do
    with "round_robin" <- Gaia.household_shape(household_id).conversation,
         %{} = t <- Gaia.round_thread(household_id, thread),
         true <- HouseholdRounds.running?(t) do
      live = t.live_turn && Gaia.round_turn(household_id, t.live_turn)

      for %{kind: "resident", id: id} <- Gaia.household_members(household_id),
          id not in (t.optout || []) or (live && live.resident_id == id),
          do: id
    else
      _not_running -> []
    end
  end

  @doc """
  The note a post in a task's thread or a work document thread carries
  when its words name a member (seshat#133): the mention woke nobody,
  and a queue question is the way to ask. `posted` with `note` added,
  or as it was.
  """
  def task_note(posted, %Space{} = w, %Actor{} = actor, attrs) do
    text = "#{attrs["title"]}\n#{attrs["content"]}"

    if Enum.any?(named_in(w.id, text), &(&1.id != actor.id)),
      do: Map.put(posted, :note, @task_note),
      else: posted
  end

  @doc false
  # The residents a post's words @mention, in the order it names them,
  # for the first turns of a round it starts (gaia#59): not its writer,
  # not one who muted the thread, and none for @all.
  def first_in(household_id, text, %Actor{} = actor, thread) do
    if Regex.match?(~r/(?<![\w@])@all(?![\w-])/iu, text) do
      []
    else
      for %{kind: "resident", id: id} = m <- Gaia.household_members(household_id),
          id != actor.id,
          not Gaia.household_muted?(household_id, id, thread),
          at = first_at(text, m),
          at != nil do
        {at, id}
      end
      |> Enum.sort()
      |> Enum.map(&elem(&1, 1))
    end
  end

  defp first_at(text, m) do
    m
    |> handles()
    |> Enum.flat_map(fn h ->
      case Regex.run(~r/(?<![\w@])@#{Regex.escape(h)}(?![\w-])/iu, text, return: :index) do
        [{at, _len}] -> [at]
        nil -> []
      end
    end)
    |> Enum.min(fn -> nil end)
  end

  defp wake_mentioned(household_id, %{kind: "resident", id: id}, note, {posted, reply, by}) do
    if not AgathosDaimon.held?(id) do
      wake_id = Wakes.manifest(id, "mention", [mention_cause(posted, reply, by)], household_id)

      # On the sign-up sheet (seshat#156) the wake carries the post's
      # words and her index; it is no turn.
      if SheetTurns.on?(household_id),
        do:
          Jobs.enqueue(@house_wake_worker, %{
            "household_id" => household_id,
            "sheet_mention" => id,
            "thread" => posted.path,
            "reply" => reply,
            "wake_id" => wake_id
          }),
        else:
          Jobs.enqueue(@house_wake_worker, %{
            "household_id" => household_id,
            "house_wake" => id,
            "note" => note,
            "reply" => reply,
            "thread" => posted.path,
            "wake_id" => wake_id
          })
    end
  end

  defp wake_mentioned(household_id, %{kind: "witness", id: id}, _note, _posted),
    do: if(Workspace.core_deliver?(household_id, id), do: Gaia.notify(id))

  # A muted mention wakes nobody and is banked (seshat#86): its manifest
  # says so, delivered false, so the log shows a choice, not an absence.
  defp bank_mention(household_id, %{kind: "resident", id: id}, posted, reply, by),
    do:
      Wakes.manifest(id, "mention", [mention_cause(posted, reply, by)], household_id,
        delivered: false
      )

  defp bank_mention(_household_id, _witness, _posted, _reply, _by), do: nil

  defp mention_cause(posted, reply, by),
    do: %{kind: "mention", thread: posted.path, reply: reply, by: by.name}

  @doc false
  def mention_note(by, posted, reply) do
    where = if reply, do: ", reply ##{reply}", else: ""

    "#{by.name} mentioned you in the household thread #{posted.path} (\"#{posted.title}\")#{where}. " <>
      "household (action: \"read\") with that path reads it. A mention asks for you; it does not oblige an answer, " <>
      "and household (action: \"mute\", muted: true) quiets the house, or one thread if you name it. " <>
      Workspace.core_post_line()
  end

  @doc false
  def mute(%Actor{} = actor, thread_name, muted) when is_boolean(muted) do
    with {:ok, household_id} <- Workspace.core_member_household(actor),
         {:ok, thread} <- mute_target(thread_name),
         :ok <- Gaia.set_household_mentions(household_id, thread, muted, actor) do
      {:ok, mutes(household_id, actor)}
    end
  end

  def mute(%Actor{}, _thread, _muted),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_mute_shape)}

  @doc false
  def mutes(%Actor{} = actor) do
    Scope.batch(fn ->
      with {:ok, household_id} <- Workspace.core_member_household(actor),
           do: {:ok, mutes(household_id, actor)}
    end)
  end

  defp mutes(household_id, actor) do
    rows = Gaia.household_mutes(household_id, actor.id)
    %{house: Map.get(rows, "", false), threads: Map.delete(rows, "")}
  end

  defp mute_target(nil), do: {:ok, nil}

  defp mute_target(""), do: {:ok, nil}

  defp mute_target(name) do
    case Workspace.files_thread_path(name) do
      nil -> Workspace.files_no_thread(name)
      thread -> {:ok, thread}
    end
  end

  # ---- who a text names ----

  @doc false
  def named_in(household_id, text) do
    members = Gaia.household_members(household_id)

    if Regex.match?(~r/(?<![\w@])@all(?![\w-])/iu, text),
      do: members,
      else: Enum.filter(members, fn m -> Enum.any?(handles(m), &handle?(text, &1)) end)
  end

  defp handles(%{kind: "resident", id: id, name: name}) do
    slug =
      case AgathosDaimon.fetch(id) do
        {:ok, r} -> r.slug
        _gone -> nil
      end

    Enum.reject([name, slug], &is_nil/1)
  end

  defp handles(%{kind: "witness", id: id, name: name}),
    do: Enum.reject([name, Gaia.witness_folder(id)], &is_nil/1)

  defp handle?(text, handle),
    do: Regex.match?(~r/(?<![\w@])@#{Regex.escape(handle)}(?![\w-])/iu, text)

  @doc false
  # An imported space's posts are read from its rows (seshat#162), and
  # only in the threads with a post since `since`; an unimported one's
  # from its files.
  def mentions_of(household_id, member_id, since) do
    w = Workspace.core_house(household_id)

    with %{} = member <- Enum.find(Gaia.household_members(household_id), &(&1.id == member_id)),
         true <- member.kind != "witness" or Workspace.core_deliver?(household_id, member_id),
         {:ok, threads} <- house_threads(w, since) do
      for t <- threads,
          {post, at} <- [
            {t.trunk, t.trunk.meta["posted_at"]} | Enum.map(t.replies, &{&1, &1.meta["at"]})
          ],
          post.meta["by_id"] != member_id,
          later?(at, since),
          Enum.any?(handles(member), &handle?(post.body, &1)) or
            Regex.match?(~r/(?<![\w@])@all(?![\w-])/iu, post.body),
          do: %{path: t.path, title: t.trunk.meta["title"], by: post.meta["by"], at: at}
    else
      _none -> []
    end
  end

  # The house's threads whole, each with its path, by path. From the
  # rows, a thread whose last post (its last reply, else its trunk) is
  # before `since` holds no post since, so is not read.
  defp house_threads(w, since) do
    if Workspace.files_imported?(w), do: {:ok, row_threads(w, since)}, else: file_threads(w)
  end

  defp row_threads(w, since) do
    for row <- w |> Workspace.model_threads(:house) |> Enum.sort_by(& &1.path),
        later?(row.last_reply_at || row.posted_at, since),
        {:ok, t} <- [Workspace.model_thread(w, row.path)],
        do: Map.put(t, :path, row.path)
  end

  defp file_threads(w) do
    with {:ok, view} <- Workspace.files_view(w), do: {:ok, view_threads(view)}
  end

  defp view_threads(view) do
    for id <- view |> Workspace.files_house_thread_ids() |> Enum.sort(),
        thread = "threads/" <> id,
        {:ok, t} <- [Workspace.files_load_thread(view, thread)],
        do: Map.put(t, :path, thread)
  end

  defp later?(nil, _since), do: false

  defp later?(at, since) do
    case DateTime.from_iso8601(at) do
      {:ok, t, _} -> DateTime.compare(t, since) != :lt
      _bad -> false
    end
  end

  # ---- the watch (gaia#32, seshat#62) ----

  @doc false
  def watch(%Actor{} = actor, thread_name, hours) do
    with {:ok, w} <- Workspace.core_participate(actor),
         household_id = w.id,
         {:ok, view} <- Workspace.core_read_view(w),
         thread when is_binary(thread) <-
           Workspace.files_thread_path(thread_name) || Workspace.files_no_thread(thread_name),
         {:ok, _t} <- thread_of(w, view, thread),
         {:ok, until} <- Gaia.watch_household_thread(household_id, thread, hours, actor) do
      {:ok, %{thread: thread, until: until}}
    end
  end

  # The thread watched, from an imported space's rows, else its files.
  defp thread_of(w, view, thread) do
    if Workspace.files_imported?(w),
      do: Workspace.model_thread(w, thread),
      else: Workspace.files_load_thread(view, thread)
  end
end
