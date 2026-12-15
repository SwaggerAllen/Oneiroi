defmodule Oneiroi.Sunna.TaskWakes do
  @moduledoc """
  Who a task's posts and platform lines wake, and where (sunna#189,
  #190), and a task's close releasing its members' sessions (sunna#188).

  **Who.** A person's post in a task's thread or one of its work
  document threads wakes the task's actionable members alone, the first
  group of sunna#191 on that task: the holders of its ready or active
  steps in its open layer, a review only while it can be decided (not
  approved and awaiting its merge, not a release awaiting main), and the
  answerers of its open questions (sunna#197); a step her Claude Code holds counts as
  hers (sunna#188). A task waiting on another task has no actionable
  member. The poster is never woken by her own post, and each member is
  woken once for the post however many steps she holds. A platform line
  notifies only whom it concerns (`line/5`).

  **Where: one destination** (`deliver/1`, run by `TaskPostWorker`, one
  job a recipient and post or line). A resident with a live run on the
  task: a letter to its conversation, her task session, and nothing to
  her chat or her bell. A resident with no live run, or no session for
  the task yet: the letter goes into her task session, opened at her step
  if need be, and a run of it starts now (the witness's answer to 50.15),
  claimed as the check claims, so it counts against her N, her
  household's M, the day's runs and the step's, and waits on the holds the
  check waits on; held, the letter waits in her session for her next run
  of the task; so too when her line would not run her step now (its
  backlog entry closed, or her Claude Code's step handed off), the
  session opened at that step if need be. A resident whose only step on
  the task is an open question is told in her chat, where her questions
  are answered (sunna#157, #197). The
  witness: a pushed notice on his bell, never counted (50.18, brain#174).

  A resident's own post from her main chat reaches her task session as
  context, a letter to it that wakes nothing.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.LateAnswers
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.Queues
  alias Oneiroi.Sunna.QueueStore, as: S
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.TaskRouter
  alias Oneiroi.Sunna.WorkLoop
  alias Oneiroi.Sunna.WorkRouter

  import Ecto.Query, only: [from: 2]

  @actor Actor.platform()

  # Named at the call: the worker runs this module, so an alias here
  # would be a cycle `mix xref graph --format cycles` counts.
  defp worker, do: Module.concat([Oneiroi, Sunna, TaskPostWorker])

  # ---- who ----

  @doc """
  The task's actionable members now (sunna#189, #191's first group), each
  as `resident:<id>` or `witness:<account>`, once each, her Claude Code's
  step counted as hers.
  """
  @spec actionable(String.t(), pos_integer()) :: [String.t()]
  def actionable(household_id, task) do
    household_id
    |> reached(task)
    |> Enum.map(&member(&1.assignee))
    |> Kernel.++(Enum.map(answering(household_id, task), & &1.answerer))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  # The task's open questions (sunna#197): their answerers are in its
  # first group.
  defp answering(household_id, task),
    do: QueueReads.questions(household_id, %{task: task, status: ["open"]})

  @doc """
  The task's steps in sunna#191's first group: ready or active in its
  open layer, a review only while it can be decided, none of a task
  waiting on another. The answerers of its open questions are the
  group's too (`actionable/2`, sunna#197).
  """
  @spec first_group(String.t(), pos_integer()) :: [map()]
  def first_group(household_id, task) do
    household_id
    |> QueueReads.activities(%{views: ["ready", "active"]})
    |> Enum.filter(&(&1.task == task))
    |> first_group()
  end

  @doc "sunna#191's first group of these cards (`QueueReads.activities/2`'s)."
  @spec first_group([map()]) :: [map()]
  def first_group(cards), do: Enum.filter(cards, &QueueReads.now?/1)

  # The steps a post or a line reaches (sunna#189, #190): the first group,
  # and the steps resting on their own open questions (sunna#225), whose
  # holders a post or a line wakes as before, lifting the rest.
  defp reached(household_id, task) do
    household_id
    |> QueueReads.activities(%{views: ["ready", "active"], task: task})
    |> Enum.filter(&(QueueReads.now?(&1) or QueueReads.resting?(&1)))
  end

  @doc "A step's holder as a member (sunna#188): her Claude Code's is hers; nil for nobody yet."
  @spec member_of(String.t() | nil) :: String.t() | nil
  def member_of(assignee), do: member(assignee)

  defp member(assignee) do
    case Assignee.parse(assignee) do
      {:ok, %Assignee{kind: :resident, id: id}} -> "resident:" <> id
      {:ok, %Assignee{kind: :coder, id: id}} -> "resident:" <> id
      {:ok, %Assignee{kind: :witness, id: id}} -> "witness:" <> id
      _nobody -> nil
    end
  end

  # ---- a person's post ----

  @doc """
  A person's post in a task's thread or one of its work document threads
  (sunna#189): its actionable members woken, each once, the poster never;
  and a resident's post from her main chat carried to her own task
  session as context. `poster` is the post's actor, or its member string;
  `origin` where it was written: `chat` (her main chat), `session` (her
  task session) or `composer` (Work's composer). Returns the members it
  woke.
  """
  @spec post(String.t(), pos_integer(), map()) :: {:ok, [String.t()]}
  def post(household_id, task, %{poster: poster, thread: thread, reply: reply} = post)
      when is_binary(thread) do
    by = poster_member(poster)
    ref = "post:#{thread}##{reply}"
    about = %{"thread" => thread, "reply" => reply, "poster" => by}

    woken = for m <- actionable(household_id, task), m != by, do: m

    for m <- woken, do: enqueue(household_id, task, ref, m, "post", about)

    # A listening step's holder is not woken (sunna#216): the post waits in
    # her task session, waking nothing, for her next run there.
    for m <- listening(household_id, task),
        m != by,
        m not in woken,
        do: enqueue(household_id, task, ref, m, "listening", about)

    # Her own post from her main chat: context for her task session.
    if Map.get(post, :origin) == "chat" and match?("resident:" <> _, by),
      do: enqueue(household_id, task, ref, by, "context", about)

    {:ok, woken}
  end

  # The holders of the task's listening steps (sunna#216), as members.
  defp listening(household_id, task) do
    household_id
    |> QueueReads.activities(%{views: ["listening"], task: task})
    |> Enum.map(&member(&1.assignee))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp poster_member(%Actor{} = actor), do: Assignee.of_actor(actor)
  defp poster_member("coder:" <> id), do: "resident:" <> id
  defp poster_member("claude-code:" <> id), do: "resident:" <> id
  defp poster_member(member) when is_binary(member), do: member
  defp poster_member(_none), do: nil

  # ---- a platform line ----

  @doc """
  A platform line on a task notifies only whom it concerns (sunna#190),
  by the same one destination: `recipients` the members it concerns,
  `ref` the line's own name, once a member; `line` its words, `act` the
  step of theirs it concerns. Starts no round and wakes nobody else.
  """
  @spec line(String.t(), pos_integer(), String.t(), [{String.t(), String.t()}], String.t()) ::
          :ok
  def line(household_id, task, ref, recipients, words) do
    for {m, act} <- Enum.uniq_by(recipients, &elem(&1, 0)) do
      enqueue(household_id, task, ref, m, "platform", %{"line" => words, "act" => act})
    end

    :ok
  end

  @doc """
  A document's draft changed or its pin moved (sunna#190): the reviews of
  it ready or active now, undecided, are told, naming the new pin. A
  review that has returned changes, or that waits in a later layer, is
  not: it learns of the revision when its own step reopens.
  """
  @spec draft_changed(String.t(), pos_integer(), String.t(), String.t() | nil) :: :ok
  def draft_changed(household_id, task, doc, pin) do
    reviews =
      for c <- reached(household_id, task),
          c.type == "review",
          same_doc?(c.artifact, doc),
          m = member(c.assignee),
          is_binary(m),
          do: {m, c.act}

    words =
      "the document under your review, #{doc}, changed: its pin is now #{pin || "its latest"}"

    line(household_id, task, "draft:#{doc}@#{pin}", reviews, words)
  end

  # ---- an arrival, and an answer nobody listens for (sunna#216) ----

  @doc """
  A listen's arrival delivered to its holder by the one destination
  (sunna#216): her step is active again, and the wake is a post's, a run
  of her task session now or the letter waiting there. `about` names the
  step (`act`), what arrived (`what`) and its letter (`letter`); `ref`
  the listen, once a listen and cause.
  """
  @spec arrival(String.t(), pos_integer(), String.t(), String.t(), map()) :: :ok
  def arrival(household_id, task, resident_id, listen_id, about),
    do:
      enqueue(
        household_id,
        task,
        "listen:#{listen_id}",
        "resident:" <> resident_id,
        "arrival",
        about
      )

  @doc """
  An answer of the four kinds no listen names, landing at her task's open
  session with no live run, delivered to her actionable step there by the
  one destination with no notice (sunna#216): once an answer.
  """
  @spec answer(String.t(), pos_integer(), String.t(), map()) :: :ok
  def answer(household_id, task, resident_id, %{number: n, answer: answer}) do
    about = %{
      "letter" => n,
      "what" => "#{LateAnswers.kind_name(answer["kind"])} ##{answer["number"]}"
    }

    enqueue(household_id, task, "answer:#{n}", "resident:" <> resident_id, "answer", about)
  end

  defp same_doc?(artifact, doc) when is_binary(artifact) and is_binary(doc),
    do: strip(artifact) == strip(doc)

  defp same_doc?(_artifact, _doc), do: false

  defp strip(citation), do: citation |> String.split("@") |> List.first()

  defp enqueue(household_id, task, ref, recipient, kind, about) do
    _ =
      Jobs.enqueue(
        worker(),
        %{
          "household_id" => household_id,
          "task" => task,
          "ref" => ref,
          "recipient" => recipient,
          "kind" => kind,
          "about" => about
        },
        unique: [
          period: :infinity,
          keys: [:household_id, :task, :ref, :recipient, :kind],
          states: [:available, :scheduled, :executing, :retryable, :completed]
        ]
      )

    :ok
  end

  # ---- where: one destination ----

  @doc "Delivers one wake to one member (sunna#189's one destination): `{:ok, where}`."
  @spec deliver(map()) :: {:ok, term()} | {:error, term()}
  def deliver(%{"recipient" => "witness:" <> account} = w) do
    command = %C.NoticeWitness{
      actor: @actor,
      at: Clock.now(),
      id: w["household_id"],
      task: w["task"],
      account: account,
      ref: w["ref"],
      kind: w["kind"],
      about: w["about"]
    }

    # His wake is his bell's notice, pushed by the bell's push and never
    # counted (brain#174); a context letter has no witness to reach.
    if w["kind"] in ["post", "platform"] do
      with {:ok, _} <- TaskRouter.dispatch_sited(command), do: {:ok, :bell}
    else
      {:ok, :nobody}
    end
  end

  # A post to a listening step's holder (sunna#216): into her open task
  # session, waking nothing.
  def deliver(%{"recipient" => "resident:" <> id, "kind" => "listening"} = w) do
    case WorkLoop.open_session(id, w["household_id"], w["task"]) do
      %{session_key: key} ->
        letter(id, key, text(%{w | "kind" => "post"})) |> where(:session_listening)

      nil ->
        {:ok, :no_session}
    end
  end

  def deliver(%{"recipient" => "resident:" <> id, "kind" => "context"} = w) do
    case WorkLoop.open_session(id, w["household_id"], w["task"]) do
      %{session_key: key} -> letter(id, key, text(w)) |> where(:session_context)
      nil -> {:ok, :no_session}
    end
  end

  def deliver(%{"recipient" => "resident:" <> id} = w) do
    h = w["household_id"]
    task = w["task"]
    _ = lift_rests(id, h, task, w["kind"])

    case WorkLoop.task_run(id, h, task) do
      %{key: key} -> id |> letter(key, text(w)) |> where(:session)
      nil -> wake_session(id, h, task, w)
    end
  end

  def deliver(_w), do: {:ok, :nobody}

  # What arrives for her on the task lifts the rest of her steps there
  # resting on their own open questions, her coder's included (sunna#225),
  # before the one destination is read, so the run it starts takes them.
  defp lift_rests(id, h, task, kind) do
    holders = QueueReads.holders("resident:" <> id)

    case for(
           c <- QueueReads.activities(h, %{who: holders, views: ["ready", "active"], task: task}),
           QueueReads.resting?(c),
           do: c.act
         ) do
      [] -> {:ok, []}
      acts -> Queues.lift_rest(h, task, acts, cause_of(kind))
    end
  end

  defp cause_of("platform"), do: "line"
  defp cause_of(kind) when kind in ["arrival", "answer"], do: kind
  defp cause_of(_post), do: "post"

  # No live run on the task: into her task session, a run of it started
  # now (50.15); her question alone, her chat (sunna#157); a step of hers
  # her line does not run (her Claude Code's, handed off), her session
  # holds it for her next run.
  defp wake_session(id, h, task, w) do
    case WorkLoop.task_card(id, task) do
      %{household: ^h} = card ->
        with {:ok, row} <- resident(id),
             {:ok, key} <- WorkLoop.task_session(id, row, card),
             {:ok, _} <- letter(id, key, text(w)) do
          id |> WorkLoop.start_for_task(h, task) |> started()
        end

      _none ->
        case held_step(id, h, task) do
          %{} = card -> waiting(id, card, w)
          nil -> question_or_nobody(id, h, task, w)
        end
    end
  end

  defp started({:started, _}), do: {:ok, :started}
  defp started({:held, why}), do: {:ok, {:held, why}}
  defp started(other), do: {:ok, {:held, other}}

  # Her step on the task her line does not run now (its backlog entry
  # closed, or her Claude Code's, handed off): the letter waits in her
  # task session, opened at that step if need be, for her next run.
  defp waiting(id, card, w) do
    with {:ok, row} <- resident(id),
         {:ok, key} <- WorkLoop.task_session(id, row, card) do
      id |> letter(key, text(w)) |> where(:session_waiting)
    end
  end

  defp question_or_nobody(id, h, task, w) do
    if answers_question?(id, h, task),
      do: id |> chat_letter(text(w)) |> where(:chat),
      else: {:ok, :nobody}
  end

  defp held_step(id, h, task) do
    h
    |> first_group(task)
    |> Enum.find(&(member(&1.assignee) == "resident:" <> id))
    |> case do
      nil -> nil
      card -> Map.put(card, :household, h)
    end
  end

  defp answers_question?(id, h, task),
    do: Enum.any?(answering(h, task), &(&1.answerer == "resident:" <> id))

  defp where({:ok, _}, how), do: {:ok, how}
  defp where(other, _how), do: other

  defp letter(resident_id, key, text),
    do: Kumbukumbu.letter_to_session(resident_id, key, text, @actor)

  defp chat_letter(resident_id, text),
    do: Kumbukumbu.send_letter(resident_id, nil, %{to: "Oneiroi chat", text: text}, @actor)

  defp resident(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, Error.new(:sunna_no_such_resident, :sunna_task_wake_resident_absent)}
    end
  end

  defp text(%{"kind" => "platform", "about" => about} = w),
    do:
      Prompt.render!("queue_task_line", %{
        task: w["task"],
        title: title(w),
        line: about["line"],
        act: about["act"] || "on it"
      })

  defp text(%{"kind" => kind, "about" => about} = w) when kind in ["arrival", "answer"],
    do:
      Prompt.render!("queue_task_arrival", %{
        task: w["task"],
        title: title(w),
        what: arrival_words(kind, about),
        letter: about["letter"]
      })

  defp text(%{"kind" => "context", "about" => about} = w),
    do:
      Prompt.render!("queue_task_context", %{
        task: w["task"],
        title: title(w),
        thread: about["thread"],
        reply: about["reply"]
      })

  defp text(%{"about" => about} = w),
    do:
      Prompt.render!("queue_task_post", %{
        poster: name(w["household_id"], about["poster"]),
        task: w["task"],
        title: title(w),
        thread: about["thread"],
        reply: about["reply"]
      })

  defp arrival_words("arrival", about),
    do: "your step #{about["act"]} stopped listening: #{about["what"]} arrived"

  defp arrival_words("answer", about),
    do: "an answer came to your task session with no run live: #{about["what"]}"

  defp title(w) do
    case QueueReads.task(w["household_id"], w["task"]) do
      %{task: %{title: title}} -> title
      _none -> ""
    end
  end

  defp name(household_id, member) do
    case Enum.find(QueueReads.members(household_id), &(&1.assignee == member)) do
      %{name: name} -> name
      nil -> "A member"
    end
  end

  # ---- the witness's notices (brain#174) ----

  @doc """
  The witness's notices on a household's tasks (sunna#189, #190), newest
  first: one a task, its newest, and only while he can still act on that
  task now (#191's first group holds a step of his there). Never counted.
  """
  @spec witness_notices(String.t(), String.t()) :: [S.Notice.t()]
  def witness_notices(household_id, account_id) do
    mine =
      for c <- first_group(QueueReads.activities(household_id, %{views: ["ready", "active"]})),
          member(c.assignee) == "witness:" <> account_id,
          into: MapSet.new(),
          do: c.task

    if MapSet.size(mine) == 0 do
      []
    else
      tasks = MapSet.to_list(mine)

      Scope.platform(fn ->
        Repo.all(
          from(n in S.Notice,
            where:
              n.household_id == ^household_id and n.account_id == ^account_id and
                n.task in ^tasks,
            order_by: [desc: n.at]
          )
        )
      end)
      |> Enum.uniq_by(& &1.task)
    end
  end

  # ---- a task's close (sunna#188) ----

  @doc """
  A task's close releases every work session open on it (sunna#188), each
  once, with how it closed; each release is its session's late answers'
  one trigger (sunna#183).
  """
  @spec release(String.t(), pos_integer(), String.t()) :: :ok
  def release(household_id, task, reason) do
    for s <- Scope.platform(fn -> Store.open_work_sessions(household_id, task) end) do
      case WorkRouter.dispatch_sited(%Commands.ReleaseWorkSession{
             actor: @actor,
             at: Clock.now(),
             id: s.resident_id,
             session_key: s.session_key,
             space: household_id,
             task: task,
             reason: reason
           }) do
        {:ok, _} ->
          :ok

        failed ->
          Logger.warning("task ##{task}'s session not released: #{inspect(failed)}")
      end
    end

    :ok
  end
end
