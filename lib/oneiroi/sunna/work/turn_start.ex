defmodule Oneiroi.Sunna.Work.TurnStart do
  @moduledoc """
  A work run's turn starts, and keeps going, only while its run is live
  (sunna/work#13). The session that runs the turn calls in here, never the
  loop:

  - `start/3`, as the turn begins and before anything is assembled or
    any model is called: the holder (the step still hers, as the loop
    decides it), then the step's lease, then the one start command on her
    work stream. Each refusal is named; nothing starts.
  - `refused/3`, the session's own work for a refused start, whether or
    not anyone still waits for the answer: a paused run's hold recorded
    for this turn, a step out of her hands ended as moved; nothing else.
  - `release/2` and `renew/2`, the lease's, by the turn's ref.
  - `check/3`, before each queue write a run's turn makes: the lease
    renewed and the run read from her work stream, the write refused,
    naming the run, when the turn is stale.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.TurnLease

  @actor Actor.new(:job, "sunna_work")

  @doc """
  Starts a run's turn (sunna/work#13), in order: the holder, the lease, the
  start. `{:ok, lease_seconds}` once the start is recorded, the lease
  held; else `{:error, e}`, `e` one of `sunna_work_turn_moved` (out of
  her hands), `sunna_work_turn_leased` (another turn holds the step),
  `sunna_work_run_ended`, `sunna_work_turn_paused`,
  `sunna_work_turn_started`, or a fault.
  """
  @spec start(String.t(), map(), String.t()) :: {:ok, pos_integer()} | {:error, Error.t()}
  def start(resident_id, refs, turn_ref) do
    %{run_id: run_id, turn: turn, household: h, task: task, act: act} = parts(refs)

    with :ok <- holder(resident_id, h, task, act),
         :ok <-
           TurnLease.take(resident_id, %{
             household: h,
             act: act,
             run_id: run_id,
             turn: turn,
             turn_ref: turn_ref
           }),
         :ok <- started(resident_id, run_id, turn, turn_ref) do
      # The "runs again" line, only for a turn that started.
      _ = Wake.log_run(resident_id, "work", [log_cause(task, act, turn)])
      {:ok, TurnLease.seconds()}
    end
  rescue
    # A read that raised (the queue's, the stream's): named, so the job
    # puts itself off and reads again, never a failed run.
    e ->
      {:error, Error.caught(:sunna_work_turn_start_fault, :sunna_work_turn_start_raised, e)}
  end

  @doc """
  The session's work for a refused start (sunna/work#13), the same whether
  or not a caller still waits: a paused run's hold recorded for this
  turn, so the resume carries it; a step out of her hands, the run ended
  as moved and the next check asked for; nothing for any other refusal.
  """
  @spec refused(String.t(), map(), term()) :: :ok | {:error, term()}
  def refused(resident_id, refs, {:error, %{kind: :sunna_work_turn_paused}}) do
    %{run_id: run_id, turn: turn} = parts(refs)

    case Commands.work_dispatch(%Commands.HoldActivityRun{
           actor: @actor,
           at: Clock.now(),
           id: resident_id,
           run_id: run_id,
           turn: turn
         }) do
      {:ok, _} ->
        :ok

      {:error, %{kind: kind}} when kind in [:sunna_work_run_ended, :sunna_work_turn_started] ->
        :ok

      failed ->
        failed
    end
  end

  def refused(resident_id, refs, {:error, %{kind: :sunna_work_turn_moved}}) do
    %{run_id: run_id, act: act} = parts(refs)
    Loop.end_moved(resident_id, run_id, act)
  end

  def refused(_resident_id, _refs, _error), do: :ok

  @doc "Releases a turn's lease by its ref (sunna/work#13)."
  @spec release(String.t(), String.t()) :: :ok | {:error, Error.t()}
  def release(resident_id, turn_ref), do: TurnLease.release(resident_id, turn_ref)

  @doc "Renews a turn's lease by its ref (sunna/work#13): `TurnLease.renew/1`."
  @spec renew(String.t(), String.t()) :: {:ok, :live | :stop_asked} | {:error, Error.t()}
  def renew(resident_id, turn_ref), do: TurnLease.renew(resident_id, turn_ref)

  @doc """
  Whether a queue write from a run's turn goes through (sunna/work#13): the
  lease renewed in one statement, then the run read from her work
  stream. `:ok`; or `{:error, e}` naming why: the turn no longer holds
  its step's lease, or the check asked it to stop
  (`sunna_work_turn_lease_lost`, `sunna_work_turn_stop_asked`), or its
  run was cut or stopped or a later run has the step
  (`sunna_work_turn_stale`, named).
  """
  @spec check(String.t(), map(), String.t()) :: :ok | {:error, Error.t()}
  def check(resident_id, refs, turn_ref) do
    %{run_id: run_id, act: act} = parts(refs)

    with {:ok, :live} <- lease(resident_id, turn_ref),
         {:ok, _} <-
           Commands.work_dispatch(%Commands.CheckActivityRunTurn{
             actor: @actor,
             at: Clock.now(),
             id: resident_id,
             run_id: run_id,
             act: act
           }) do
      :ok
    end
  end

  defp lease(resident_id, turn_ref) do
    case TurnLease.renew(resident_id, turn_ref) do
      {:ok, :stop_asked} ->
        {:error, Error.new(:sunna_work_turn_stop_asked, :sunna_work_check_stop_asked)}

      other ->
        other
    end
  end

  defp holder(resident_id, h, task, act) do
    if Loop.hers?(resident_id, h, task, act),
      do: :ok,
      else: {:error, Error.new(:sunna_work_turn_moved, :sunna_work_turn_moved, act: act)}
  end

  defp started(resident_id, run_id, turn, turn_ref) do
    case Commands.work_dispatch(%Commands.TurnActivityRun{
           actor: @actor,
           at: Clock.now(),
           id: resident_id,
           run_id: run_id,
           turn: turn,
           turn_ref: turn_ref
         }) do
      {:ok, _} -> :ok
      {:error, _} = refused -> refused
    end
  end

  defp log_cause(task, act, "wrap"), do: %{kind: "activity_wrap", act: act, task: task}
  defp log_cause(task, act, n), do: %{kind: "activity", act: act, task: task, turn: n}

  # The run a wake's refs name (`Loop`'s `work_*` refs), read by key or
  # by its string, so a runner's refs read back from JSON read the same.
  @doc false
  def parts(refs) do
    %{
      run_id: ref(refs, :work_run),
      turn: ref(refs, :work_turn),
      household: ref(refs, :work_household),
      task: ref(refs, :task),
      act: ref(refs, :act)
    }
  end

  defp ref(refs, key), do: Map.get(refs, key) || Map.get(refs, Atom.to_string(key))
end
