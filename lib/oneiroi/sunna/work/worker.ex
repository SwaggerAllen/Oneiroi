defmodule Oneiroi.Sunna.Work.Worker do
  @moduledoc """
  The work line's jobs (sunna#33, #86), on the `sunna_work` queue, one
  turn a job so a long run never holds the minute tick: the check that
  starts the next activity, each turn of a run, and the run's closing
  turn. A run's next turn or closing turn is its held step while a hold
  applies (sunna#175): the same job snoozed, never a second one. Held by
  her quiet hours (her work in quiet hours held, sunna#173) it is put off
  to their end, read afresh from her settings each time it runs; held
  by her free time alone, ten minutes at a time; it goes on only when
  neither holds. A change to her setting or her quiet hours moves a
  quiet-held job to now (sunna#177); the uniqueness on the run's id and
  turn, counting every job of the step ever enqueued, keeps it one job
  throughout. The one exception is a paused run's resume (sunna#165): it
  queues the step its hold recorded as a new job, unique against jobs
  still waiting alone, since the job that recorded the hold has completed
  or is finishing and carries nothing. A job names its run by `run_id`,
  never by its conversation, which a task session's runs share
  (sunna#188); a job from before names its run by `session_key`, the
  run's id then.
  """
  use Oneiroi.Worker, queue: :sunna_work, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Sunna.Ports
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.StepRuns

  # A scheduled task's one-turn step runs on this worker (sunna/checkins#5);
  # the subsystem above provides it. The argument keeps its first name so
  # a job queued before the rename still runs.
  def run(%{"checkin_step" => _} = args), do: Ports.impl!(:scheduled_steps).perform_step(args)

  # A plugin step's run, started by its holder (sunna/work#9, #10).
  def run(%{"step_run" => _} = args), do: StepRuns.perform(args)

  def run(%{"resident_id" => resident_id, "turn" => "check"}) do
    case Loop.check(resident_id) do
      {:error, _} = failed -> failed
      _checked -> :ok
    end
  end

  # A house queue activity's run (sunna#86). A turn that raises ends its
  # run then and there, the failure in its words (sunna#172), and raises
  # on so the job's failure is kept where the operator reads them.
  def run(%{"resident_id" => id, "act" => act, "turn" => "wrap"} = a) when is_map_key(a, "task"),
    do:
      guarded(id, run_id(a), act, fn ->
        Loop.activity_wrap(id, run_id(a), a["household"], a["task"], act)
      end)

  def run(%{"resident_id" => id, "act" => act, "turn" => n} = a) when is_map_key(a, "task"),
    do:
      guarded(id, run_id(a), act, fn ->
        Loop.activity_turn(id, run_id(a), a["household"], a["task"], act, n)
      end)

  # An old item run's job (retired, sunna#102): nothing to do.
  def run(%{"number" => _number}), do: :ok

  # The run a job names: its run id, or before task sessions its key.
  defp run_id(args), do: args["run_id"] || args["session_key"]

  defp guarded(id, key, act, turn) do
    turn.()
  rescue
    e ->
      _ = Loop.turn_crashed(id, key, act, Exception.message(e) |> String.slice(0, 300))
      reraise e, __STACKTRACE__
  end

  @doc "Asks for a queue check, at most one waiting a resident."
  def enqueue_check(resident_id),
    do:
      Jobs.enqueue(__MODULE__, %{"resident_id" => resident_id, "turn" => "check"},
        unique: [period: 60, keys: [:resident_id, :turn], states: [:available, :scheduled]]
      )

  @doc "Enqueues the queue check `seconds` from now: after a run that failed (sunna#52)."
  def enqueue_check(resident_id, seconds),
    do:
      Jobs.enqueue(__MODULE__, %{"resident_id" => resident_id, "turn" => "check"},
        schedule_in: seconds,
        unique: [period: 60, keys: [:resident_id, :turn], states: [:available, :scheduled]]
      )

  @doc "Enqueues turn `n` of a house queue activity's run (sunna#86)."
  def enqueue_activity(resident_id, run_id, %{household: h, task: task, act: act}, n),
    do: activity_job(resident_id, run_id, h, task, act, n)

  @doc "Enqueues an activity run's closing turn."
  def enqueue_activity_wrap(resident_id, run_id, h, task, act),
    do: activity_job(resident_id, run_id, h, task, act, "wrap")

  @doc """
  Enqueues a paused run's held step at its resume (sunna#165): turn `n`
  or `"wrap"`. The step's own job ran while the run was paused, recorded
  the hold and completed, or is still finishing, so only a job still
  waiting is the same step: a completed or executing hold never stands
  in for the turn it held.
  """
  def enqueue_held(resident_id, run_id, %{household: h, task: task, act: act}, turn),
    do: activity_job(resident_id, run_id, h, task, act, turn, states: [:available, :scheduled])

  defp activity_job(resident_id, run_id, h, task, act, turn, unique \\ []) do
    Jobs.enqueue(
      __MODULE__,
      %{
        "resident_id" => resident_id,
        "run_id" => run_id,
        # The conversation the turn goes to, read once here, for the
        # operator's reading of the job; the run is named by its id.
        "session_key" => Loop.conversation_of(resident_id, run_id),
        "household" => h,
        "task" => task,
        "act" => act,
        "turn" => turn
      },
      unique: [period: :infinity, keys: [:run_id, :turn]] ++ unique
    )
  end
end
