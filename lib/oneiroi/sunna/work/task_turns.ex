defmodule Oneiroi.Sunna.Work.TaskTurns do
  @moduledoc """
  One conversation turn of a resident's task session (sunna/work#3,
  sunna/wakes#6): a round's turn or a mention's, one assignment a wake,
  never a step's run and never carrying on with a step's work.

  - **Where.** Her task session for the task, opened now when she is on
    the task (its owner, or the holder of any step in any layer, her
    coder's step counting as hers) and has none (`open_for/3`).
  - **When.** Held as work is held (sunna/work#5): the witness's stop
    resting her line, her quiet hours, her free time and her work line
    spent each keep the job waiting, nothing lost; a turn running or
    waiting in the session is waited for (sunna#193). Paid from the work
    line, and counted against no step's runs (sunna#101): it claims no
    run.
  - **What it reads.** The task's brief (`Brief`, sunna/work#4) at its
    head, then the assignment, then the authority rule
    (sunna/questions#4). Its recall is the assignment's own words and the
    task's, its own memory lookup.
  - **A post to her question's answerer** (sunna/wakes#7): a task-thread
    post that wakes a resident whose only part in the task is an open
    question of it (`"post"`), and a mention naming her, are turns of her
    task session too, opened for it if she has none, held and waited for
    as a mention's are.
  - **The house queue's word on a question** (sunna/questions#6): a
    question asked of her, or what comes back to the asking step's
    holder, is a turn of her task session too, opened for it if she has
    none (`queue_session/3`, `queue_turn/6`), run by the question's own
    job rather than enqueued here.
  - **Its end.** A round's turn, answered, passed, failed or expired,
    tells the round (`Oneiroi.Sunna.Wakes.TaskRounds.turn_ended/4`,
    named by atom, a no-op while no such module exists) whether she
    posted in the turn's thread during it.
  """

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work.Brief
  alias Oneiroi.Sunna.Work.Loop

  @kinds ["round", "mention", "post"]

  # ---- the enqueue ----

  @doc """
  Enqueues one turn (one assignment) in her task session: `attrs` with
  `household_id`, `task`, `resident_id`, `kind` (`"round"`, `"mention"`
  or `"post"`, sunna/wakes#7), `thread`, `reply`, `by` (the writer's member string),
  `round_id` (a round's, else nil), `chain` (an integer, 0 unless
  traded between sessions) and `note` (the assignment's words). Once a
  turn: the same assignment enqueued twice is one job.
  """
  @spec enqueue(map()) :: :ok | {:error, Oneiroi.Error.t()}
  def enqueue(attrs) do
    a = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    cond do
      a["kind"] not in @kinds ->
        {:error,
         Error.new(:sunna_task_turn_kind, :sunna_task_turn_kind,
           named: "kind is round, mention or post, got #{inspect(a["kind"])}"
         )}

      not (is_binary(a["household_id"]) and is_integer(a["task"]) and is_binary(a["resident_id"])) ->
        {:error,
         Error.new(:sunna_task_turn_target, :sunna_task_turn_target,
           named: "household_id, task and resident_id name whose turn it is"
         )}

      a["kind"] == "round" and not is_binary(a["round_id"]) ->
        {:error,
         Error.new(:sunna_task_turn_round, :sunna_task_turn_round,
           named: "a round's turn names its round_id"
         )}

      true ->
        args =
          Map.merge(
            %{
              "thread" => nil,
              "reply" => nil,
              "by" => nil,
              "round_id" => nil,
              "chain" => 0,
              "note" => ""
            },
            Map.take(
              a,
              ~w(household_id task resident_id kind thread reply by round_id chain note)
            )
          )

        _ =
          Jobs.enqueue(worker(), args,
            unique: [
              period: :infinity,
              keys: [
                :household_id,
                :task,
                :resident_id,
                :kind,
                :thread,
                :reply,
                :round_id,
                :chain
              ],
              states: [:available, :scheduled, :executing, :retryable, :completed]
            ]
          )

        :ok
    end
  end

  # ---- the turn ----

  @doc """
  Runs one enqueued turn (the worker's job, and the seam a test drives
  with the in-memory provider): `:ok` when it ended, `{:snooze, seconds}`
  while it is held or the session is busy.
  """
  @spec run(map()) :: :ok | {:snooze, pos_integer()}
  def run(%{"household_id" => h, "task" => task, "resident_id" => id} = a) do
    with true <- out_now?(a) || :moved_on,
         {:ok, page} <- open_task(h, task),
         true <- reached?(a, page) || :not_on_task,
         nil <- Loop.conversation_hold(id),
         {:ok, key} <- session_of(h, task, id, page),
         nil <- Loop.session_busy(id, key) do
      turn(a, page, key)
    else
      wait when is_integer(wait) ->
        {:snooze, wait}

      other ->
        Logger.info("task ##{task}'s #{a["kind"]} turn for #{id} not run: #{inspect(other)}")
        ended(a, false)
    end
  end

  defp turn(a, page, key) do
    id = a["resident_id"]
    started = Clock.now()
    session = Scope.resident(id, fn -> Store.work_session_by_key(key) end)

    brief =
      Brief.brief(a["household_id"], a["task"], id, session.last_turn_ended_at, session.pins_seen)

    note = note(a, page, brief)

    # A wake that outlasts the wait is still her turn, running on in her
    # session (brain#97): its end is told when its answer comes (brain#166),
    # never now, so the round does not move on or end quiet under her.
    late = fn _answer -> ended(a, posted?(a, id, started)) end

    result =
      Wake.wake(id, key, note, :work,
        surface_kind: :work_run,
        wake_refs: %{task: a["task"], space: a["household_id"], kind: a["kind"]},
        recall: recall(a, page),
        late: late
      )

    case result do
      {:ok, _} ->
        ended(a, posted?(a, id, started))

      {:error, %{kind: :brain_wake_outlasted}} ->
        Logger.info(
          "task ##{a["task"]}'s #{a["kind"]} turn for #{id} outlasted the wait: it runs on, and ends when it answers"
        )

        :ok

      failed ->
        Logger.warning(
          "task ##{a["task"]}'s #{a["kind"]} turn for #{id} failed: #{inspect(failed)}"
        )

        ended(a, posted?(a, id, started))
    end
  end

  @doc "The note a conversation turn opens with: the brief, the assignment, the authority rule."
  def note(a, page, brief) do
    turn =
      Nisaba.render_prompt!("queue_task_turn", %{
        task: a["task"],
        title: page.task.title,
        name: name(a["resident_id"]),
        why: why(a, page),
        assignment: assignment(a),
        thread: a["thread"] || "its thread",
        authority: authority()
      })

    brief <> "\n\n" <> turn
  end

  @doc """
  What heads her witness's message's turn in her task session
  (sunna/work#5): the brief, the direct-talk frame and the authority
  rule. Nil for any conversation that is no open task session of hers.
  """
  @spec direct_notice(String.t(), String.t()) :: String.t() | nil
  def direct_notice(resident_id, key) do
    with %{space: h, task: task, released_at: nil} <-
           Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end),
         brief when is_binary(brief) <- Brief.of_session(resident_id, key) do
      title =
        case Queue.task(h, task) do
          %{task: %{title: title}} -> title
          nil -> ""
        end

      Nisaba.render_prompt!("queue_task_direct", %{
        brief: brief,
        task: task,
        title: title,
        authority: authority()
      })
    else
      _none -> nil
    end
  end

  @doc "See `Brief.authority/0`."
  defdelegate authority, to: Brief

  defp why(%{"kind" => "round"} = a, page),
    do: "#{writer(a, page)} started a round in #{where(a)}, and this is your turn in it."

  defp why(%{"kind" => "mention"} = a, page),
    do: "#{writer(a, page)} named you in #{where(a)}."

  defp why(%{"kind" => "post"} = a, page),
    do:
      "#{writer(a, page)} posted in #{where(a)}, and an open question on this task is yours to answer."

  defp where(%{"thread" => "threads/work-task-" <> _}), do: "the task's thread"
  defp where(%{"thread" => thread}) when is_binary(thread), do: "`#{thread}`"
  defp where(_a), do: "the task's thread"

  defp assignment(a) do
    at = if a["reply"], do: " (reply #{a["reply"]})", else: ""
    words = if a["note"] in [nil, ""], do: "", else: "\n\n" <> a["note"]
    "The post is in `#{a["thread"]}`#{at}.#{words}"
  end

  defp writer(%{"by" => by, "household_id" => h}, _page) when is_binary(by) do
    case Enum.find(Queue.reads_members(h), &(&1.assignee == by)) do
      %{name: name} -> name
      nil -> "A member"
    end
  end

  defp writer(_a, _page), do: "A member"

  # Its own memory lookup: the assignment's words and the task's.
  defp recall(a, page) do
    [a["note"], page.task.title <> "\n\n" <> (page.task.outcome || "")]
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  @doc "A turn that raised: its round told it ended, unposted."
  def failed(a), do: ended(a, false)

  # A round's turn runs only while it is the turn out now in its thread's
  # round: a job the round moved past (recovered after a restart,
  # stopped, ended, or a new round there) wakes nobody, so no turn runs
  # twice. A mention's turn, or a thread with no round row, always runs.
  defp out_now?(%{"kind" => "round", "round_id" => round} = a) when is_binary(round) do
    rounds = rounds()

    if Code.ensure_loaded?(rounds) and function_exported?(rounds, :turn_out_now?, 4),
      do:
        Function.capture(rounds, :turn_out_now?, 4).(
          a["household_id"],
          a["thread"],
          round,
          a["resident_id"]
        ),
      else: true
  end

  defp out_now?(_a), do: true

  @doc """
  Whether a round's turn (`round`, `<id>/<pass>`) for her is still live
  (seshat/turns#2: a restart loses none): `:live` while its job waits,
  snoozes or runs, or a turn runs or waits in her task session (one
  that outlasted the wake's wait, brain#97); else `{:gone, since}`, with
  when its job last started (nil when there is no job at all): discarded
  by Lifeline, its node stopped mid-run, or never inserted. A job still
  marked executing past `@executing_for` with nothing running in her
  session is gone: its node stopped under it.
  """
  @spec round_turn_state(String.t(), pos_integer(), String.t(), String.t()) ::
          :live | {:gone, DateTime.t() | nil}
  def round_turn_state(household_id, task, resident_id, round) do
    jobs =
      Scope.platform(fn ->
        Jobs.attempts(worker(), %{
          "household_id" => household_id,
          "task" => task,
          "resident_id" => resident_id,
          "kind" => "round",
          "round_id" => round
        })
      end)

    cond do
      Enum.any?(jobs, &live_job?/1) -> :live
      session_working?(household_id, task, resident_id) -> :live
      true -> {:gone, jobs |> Enum.map(&elem(&1, 1)) |> Enum.reject(&is_nil/1) |> Enum.at(0)}
    end
  end

  # A job's node can stop with it executing, which Lifeline only rescues
  # after `APSU_LIFELINE_RESCUE_AFTER_MINUTES` (hours). A turn's job runs
  # its wake, and the wake leaves after the brain's turn wait (five
  # minutes) at most; past three times that, with nothing in her session,
  # nothing is running it.
  @executing_for 15 * 60

  defp live_job?({state, _at}) when state in ["available", "scheduled", "retryable"], do: true
  defp live_job?({"executing", nil}), do: true

  defp live_job?({"executing", %DateTime{} = at}),
    do: DateTime.diff(Clock.now(), at) < @executing_for

  defp live_job?(_finished), do: false

  defp session_working?(household_id, task, resident_id) do
    case Loop.open_session(resident_id, household_id, task) do
      %{session_key: key} -> Loop.session_busy(resident_id, key) != nil
      nil -> false
    end
  end

  @doc "Whether she posted in `thread` since `since`, as the wake port reads the house; false when it cannot."
  @spec posted_since?(String.t(), String.t(), String.t(), DateTime.t()) :: boolean()
  def posted_since?(household_id, thread, resident_id, since),
    do: posted?(%{"thread" => thread, "household_id" => household_id}, resident_id, since)

  defp ended(%{"kind" => "round", "round_id" => round} = a, posted?) when is_binary(round) do
    rounds = rounds()

    if Code.ensure_loaded?(rounds) and function_exported?(rounds, :turn_ended, 4),
      do:
        Function.capture(rounds, :turn_ended, 4).(
          a["household_id"],
          round,
          a["resident_id"],
          posted?
        )

    :ok
  end

  defp ended(_a, _posted?), do: :ok

  # Whether she posted in the turn's thread during the turn, as the wake
  # port reads the house (`task_posted_since?/4`); false when it cannot.
  defp posted?(%{"thread" => thread, "household_id" => h}, id, since) when is_binary(thread) do
    port = Config.fetch!(:sunna, :wake)

    Code.ensure_loaded?(port) and function_exported?(port, :task_posted_since?, 4) and
      port.task_posted_since?(h, thread, "resident:" <> id, since) == true
  end

  defp posted?(_a, _id, _since), do: false

  # ---- the house queue's word on a question (sunna/questions#6) ----

  @doc """
  Her task session for the house queue's word on a question of the task
  (sunna/questions#6): a question asked of her, or its answer, its
  withdrawal or a notice reaching the asking step's holder. Her open
  session for the task, or one opened now, whether she holds a step there
  or only answers its question: `{:ok, key}`; `{:snooze, seconds}` while
  a turn runs or waits there (sunna#193); `:closed` when the task is not
  open, whose sessions are read and never written to.
  """
  @spec queue_session(String.t(), pos_integer(), String.t()) ::
          {:ok, String.t()} | {:snooze, pos_integer()} | :closed | {:error, term()}
  def queue_session(household_id, task, resident_id) do
    with {:ok, page} <- open_task(household_id, task),
         {:ok, key} <- session_of(household_id, task, resident_id, page),
         nil <- Loop.session_busy(resident_id, key) do
      {:ok, key}
    else
      wait when is_integer(wait) ->
        {:snooze, wait}

      {:error, %{kind: kind}}
      when kind in [:sunna_task_turn_no_task, :sunna_task_turn_task_closed] ->
        :closed

      {:error, _} = failed ->
        failed
    end
  end

  defp session_of(household_id, task, resident_id, page) do
    case Loop.open_session(resident_id, household_id, task) do
      %{session_key: key} -> {:ok, key}
      nil -> Loop.task_session_for(resident_id, household_id, task, page.task.title)
    end
  end

  @doc """
  The turn of her task session at `key` that carries the house queue's
  `note` on a question (sunna/questions#6): the task's brief at its head
  (sunna/work#4), then the note; `recall` its own memory lookup. Answers
  the wake's result.
  """
  @spec queue_turn(String.t(), pos_integer(), String.t(), String.t(), String.t(), term()) ::
          {:ok, term()} | {:error, term()}
  def queue_turn(household_id, task, resident_id, key, note, recall) do
    session = Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end)

    brief =
      Brief.brief(household_id, task, resident_id, session.last_turn_ended_at, session.pins_seen)

    Wake.wake(resident_id, key, brief <> "\n\n" <> note, :work,
      surface_kind: :work_run,
      wake_refs: %{task: task, space: household_id, kind: "question"},
      recall: recall
    )
  end

  # ---- the session ----

  @doc """
  Her task session for the task, opened now if she is on it and has
  none (sunna/work#3): `{:ok, session_key}`; refused when the task is
  not open or she is not on it.
  """
  @spec open_for(String.t(), pos_integer(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def open_for(household_id, task, resident_id) do
    with {:ok, page} <- open_task(household_id, task),
         true <- on_task?(page, resident_id) || {:error, not_on_task(task)} do
      case Loop.open_session(resident_id, household_id, task) do
        %{session_key: key} -> {:ok, key}
        nil -> Loop.task_session_for(resident_id, household_id, task, page.task.title)
      end
    end
  end

  # Who a turn may reach: a round's, the residents on the task; a
  # mention's or a post's, them and the answerers of its open questions
  # (sunna/wakes#7).
  defp reached?(%{"kind" => kind, "resident_id" => id} = a, page)
       when kind in ["mention", "post"],
       do: on_task?(page, id) or answers?(a["household_id"], a["task"], id)

  defp reached?(%{"resident_id" => id}, page), do: on_task?(page, id)

  @doc "Whether she answers an open question of the task (sunna#197): her part in it, where she holds no step (sunna/wakes#7)."
  @spec answers?(String.t(), pos_integer(), String.t()) :: boolean()
  def answers?(household_id, task, resident_id) do
    household_id
    |> Queue.questions(%{task: task, status: ["open"]})
    |> Enum.any?(&(&1.answerer == "resident:" <> resident_id))
  end

  @doc "Whether she is on the task: its owner, or a step's holder in any layer, her coder's counting as hers."
  @spec on_task?(map(), String.t()) :: boolean()
  def on_task?(page, resident_id) do
    hers = ["resident:" <> resident_id, "coder:" <> resident_id]

    page.task.owner in hers or
      Enum.any?(List.flatten(page.layers), &(&1.assignee in hers))
  end

  defp open_task(h, task) do
    case Queue.task(h, task) do
      %{task: %{status: "open"}} = page ->
        {:ok, page}

      nil ->
        {:error,
         Error.new(:sunna_task_turn_no_task, :sunna_task_turn_no_task,
           named: "there is no task ##{task}"
         )}

      _closed ->
        {:error,
         Error.new(:sunna_task_turn_task_closed, :sunna_task_turn_task_closed,
           named: "task ##{task} is closed: its sessions are read, not written to"
         )}
    end
  end

  defp not_on_task(task),
    do:
      Error.new(:sunna_task_turn_not_on_task, :sunna_task_turn_not_on_task,
        named: "she is not on task ##{task}: neither its owner nor any step's holder"
      )

  defp name(resident_id) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> row.name
      :error -> "you"
    end
  end

  # Named at the call, by atom: part C's round module, above this one
  # (seshat/turns#2), would close a cycle, and may not exist yet.
  defp rounds, do: :"Elixir.Oneiroi.Sunna.Wakes.TaskRounds"

  # Named at the call: the worker runs this module.
  defp worker, do: :"Elixir.Oneiroi.Sunna.Work.TaskTurnWorker"
end
