defmodule Oneiroi.Sunna.WorkWorker do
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
  quiet-held job to now (sunna#177); the uniqueness on the run's
  conversation and turn keeps it one job throughout.
  """
  use Oneiroi.Worker, queue: :sunna_work, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Sunna.WorkLoop

  def run(%{"resident_id" => resident_id, "turn" => "check"}) do
    case WorkLoop.check(resident_id) do
      {:error, _} = failed -> failed
      _checked -> :ok
    end
  end

  # A house queue activity's run (sunna#86). A turn that raises ends its
  # run then and there, the failure in its words (sunna#172), and raises
  # on so the job's failure is kept where the operator reads them.
  def run(%{"resident_id" => id, "session_key" => key, "act" => act, "turn" => "wrap"} = a),
    do:
      guarded(id, key, act, fn ->
        WorkLoop.activity_wrap(id, key, a["household"], a["task"], act)
      end)

  def run(%{"resident_id" => id, "session_key" => key, "act" => act, "turn" => n} = a),
    do:
      guarded(id, key, act, fn ->
        WorkLoop.activity_turn(id, key, a["household"], a["task"], act, n)
      end)

  # An old item run's job (retired, sunna#102): nothing to do.
  def run(%{"number" => _number}), do: :ok

  defp guarded(id, key, act, turn) do
    turn.()
  rescue
    e ->
      _ = WorkLoop.turn_crashed(id, key, act, Exception.message(e) |> String.slice(0, 300))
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
  def enqueue_activity(resident_id, key, %{household: h, task: task, act: act}, n),
    do: activity_job(resident_id, key, h, task, act, n)

  @doc "Enqueues an activity run's closing turn."
  def enqueue_activity_wrap(resident_id, key, h, task, act),
    do: activity_job(resident_id, key, h, task, act, "wrap")

  @doc """
  Enqueues a paused run's held step at its resume (sunna#165): turn `n`
  or `"wrap"`. The step's own job ran while the run was paused, recorded
  the hold and completed, so only a job still waiting is the same step:
  a completed hold never stands in for the turn it held.
  """
  def enqueue_held(resident_id, key, %{household: h, task: task, act: act}, turn),
    do: activity_job(resident_id, key, h, task, act, turn, states: [:available, :scheduled])

  defp activity_job(resident_id, key, h, task, act, turn, unique \\ []) do
    Jobs.enqueue(
      __MODULE__,
      %{
        "resident_id" => resident_id,
        "session_key" => key,
        "household" => h,
        "task" => task,
        "act" => act,
        "turn" => turn
      },
      unique: [period: :infinity, keys: [:session_key, :turn]] ++ unique
    )
  end
end
