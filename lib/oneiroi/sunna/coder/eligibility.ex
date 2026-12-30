defmodule Oneiroi.Sunna.Coder.Eligibility do
  @moduledoc """
  Every move that can make her coder's step eligible for her handoff
  asks her line's check at once (sunna#117, task #181). Eligibility is
  never a row's view: a step already ready is still withheld by its
  class's slot (sunna#215), its task's wait (sunna#144), its backlog
  entry's being closed (sunna#265) and a live run of hers on its task
  (sunna#163), so the trigger is the move and the check's own read is
  the fresh one; it decides as it always does, and a move that made
  nothing eligible costs one check that rests in sunna#94's words.

  The moves: a review decided, a waiver given or standing, a skip, a
  step done, a reopen, a task's wait released, steps returned, a task's
  layers edited or a step moved between them, a step assigned, blocked,
  failed or cancelled, a task reset or closed, and a step coming to wait
  on input or ceasing to (a rest or its lift, a finish held for triage or
  its end, sunna/coder#5), each of which frees or takes a slot. A backlog entry
  opened (sunna#264) is asked where it is arranged, of every resident of
  the house at once (`Oneiroi.Sunna.Queue.Service.arrange/3`), the backlog's
  one move.
  For a move on a task, every resident whose coder holds a step on that
  task is asked: the steps a move readies are that task's, and a slot
  it frees is the coder's whose step it moved, whatever task the step
  that gets the slot is on. A wait's clearing also asks every resident
  who holds a step on the task herself (sunna/queue#59): what the wait
  offered to no one is offered again, and the check's own read decides,
  a wait still standing included. A wait set asks no line: each line
  reads the task's waits as it claims (sunna/queue#56).

  Beside the task-session wake (`Oneiroi.Sunna.Wakes.TaskSessions`, sunna#189,
  #190), never in place of it, and never a second run: a check claims as
  sunna#163 claims, and a task with a live run of hers refuses the
  second. Asking is a check job, at most one waiting a resident
  (`Worker.enqueue_check/1`). It hands off nothing itself.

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
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Ports
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue, as: S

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
    E.TaskArchived,
    # A step waiting on input leaves its class's count, and counts again
    # once answered or released (sunna/coder#5): each frees or takes a slot.
    E.StepRested,
    E.RestLifted,
    E.CloseHeld,
    E.HeldCloseEnded
  ]

  @impl Commanded.Event.Handler
  def init(config) do
    Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%mod{id: household_id, task: task} = event, _metadata)
      when mod in @task_moves and is_binary(household_id) and is_integer(task) do
    (coders_on(household_id, task) ++ named(event) ++ holders_on(event))
    |> Enum.uniq()
    |> ask()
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
    |> coders()
    |> Enum.uniq()
  end

  # The coders the move itself names: an assignment's new holder, or the
  # steps of an edit's layers. The projection's rows may not have folded
  # the move yet when this handler reads them, and a step new to a coder
  # is found only there.
  defp named(%E.ActivityAssigned{assignee: assignee}), do: coders([assignee])

  defp named(%mod{layers: layers}) when mod in [E.LayersEdited, E.ActivityLayerMoved],
    do: layers |> List.wrap() |> List.flatten() |> Enum.map(&assignee/1) |> coders()

  defp named(_event), do: []

  # The residents holding a step of the task themselves, asked when its
  # wait clears (sunna/queue#59).
  defp holders_on(%E.TaskWaitCleared{id: household_id, task: task}) do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where:
            a.household_id == ^household_id and a.task == ^task and
              like(a.assignee, "resident:%") and a.status in ["pending", "active"],
          distinct: true,
          select: a.assignee
        )
      )
    end)
    |> Enum.flat_map(fn a ->
      case Rules.assignee_parse(a) do
        {:ok, %{kind: :resident, id: id}} -> [id]
        _other -> []
      end
    end)
  end

  defp holders_on(_event), do: []

  defp assignee(%{"assignee" => a}), do: a
  defp assignee(%{assignee: a}), do: a
  defp assignee(_activity), do: nil

  defp coders(assignees) do
    for a <- assignees,
        is_binary(a),
        {:ok, %{kind: :coder, id: id}} <- [Rules.assignee_parse(a)],
        do: id
  end

  defp ask(ids) do
    checker = Ports.impl!(:work_check)
    Enum.each(ids, &checker.enqueue_check/1)
    :ok
  end
end
