defmodule Oneiroi.Sunna.CoderEligibility do
  @moduledoc """
  Every move that can make her coder's step eligible for her handoff
  asks her line's check at once (sunna#117, task #181). Eligibility is
  never a row's view: a step already ready is still withheld by its
  class's slot (sunna#215), its task's wait (sunna#144), its backlog
  entry's being closed (sunna#143) and a live run of hers on its task
  (sunna#163), so the trigger is the move and the check's own read is
  the fresh one; it decides as it always does, and a move that made
  nothing eligible costs one check that rests in sunna#94's words.

  The moves: a review decided, a waiver given or standing, a skip, a
  step done, a reopen, a task's wait released, steps returned, a task's
  layers edited or a step moved between them, a step assigned, blocked,
  failed or cancelled, and a task reset or closed. A backlog entry
  opened (sunna#103) is asked where it is arranged, of every resident of
  the house at once (`Oneiroi.Sunna.Queues.arrange/3`), the backlog's
  one move.
  For a move on a task, every resident whose coder holds a step on that
  task is asked: the steps a move readies are that task's, and a slot
  it frees is the coder's whose step it moved, whatever task the step
  that gets the slot is on.

  Beside the task-session wake (`Oneiroi.Sunna.TaskSessions`, sunna#189,
  #190), never in place of it, and never a second run: a check claims as
  sunna#163 claims, and a task with a live run of hers refuses the
  second. Asking is a check job, at most one waiting a resident
  (`WorkWorker.enqueue_check/1`). It hands off nothing itself.

  Eventual, from the log's current end (conventions §16, apsu#39): new
  to a long-lived log, it holds no dispatch and replays nothing.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_coder_eligibility",
    consistency: :eventual,
    start_from: :current

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueStore, as: S
  alias Oneiroi.Sunna.WorkWorker

  # The moves on a task that can make a coder step of it eligible, or
  # free a slot of the coder whose step they move (sunna#117, #215).
  @task_moves [
    E.ReviewDecided,
    E.ReviewWaived,
    E.WaiverStood,
    E.ActivitySkipped,
    E.ActivityDone,
    E.ActivityReopened,
    E.ActivitiesReturned,
    E.LayersEdited,
    E.ActivityLayerMoved,
    E.ActivityAssigned,
    E.ActivityBlocked,
    E.ActivityFailed,
    E.StepCancelled,
    E.TaskReset,
    E.TaskWaitCleared,
    E.TaskCompleted,
    E.TaskDropped,
    E.TaskArchived
  ]

  @impl Commanded.Event.Handler
  def init(config) do
    Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%mod{id: household_id, task: task}, _metadata)
      when mod in @task_moves and is_binary(household_id) and is_integer(task) do
    household_id |> coders_on(task) |> ask()
  end

  def handle(_event, _metadata), do: :ok

  @doc "The residents whose coder holds a step on the task, by id."
  @spec coders_on(String.t(), integer()) :: [String.t()]
  def coders_on(household_id, task) do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where:
            a.household_id == ^household_id and a.task == ^task and
              (like(a.assignee, "coder:%") or like(a.assignee, "claude-code:%")),
          distinct: true,
          select: a.assignee
        )
      )
    end)
    |> Enum.flat_map(fn assignee ->
      case Assignee.parse(assignee) do
        {:ok, %{kind: :coder, id: id}} -> [id]
        _other -> []
      end
    end)
    |> Enum.uniq()
  end

  defp ask(ids) do
    Enum.each(ids, &WorkWorker.enqueue_check/1)
    :ok
  end
end
