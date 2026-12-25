defmodule Oneiroi.Sunna.Queue.Task.Session do
  @moduledoc """
  A delegated session's task, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#264 to #268): its calls recorded as
  the tool boundary read them, each once by its call's key (brain#225,
  seshat#194); its turns counted against its ceiling, each once, the count
  starting again at a reopen (sunna#267); its terminal transitions, one
  `SessionEnded` written in the very command that made each (`ended/3`),
  so a replay of the log writes none twice (sunna#268); and each end's
  letter recorded once.

  Only a task opened with a session (`session` on its `TaskOpened`)
  takes these commands; any other refuses them.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Commands.Queue, as: C

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.RecordSessionCall, C.CountSessionTurn, C.RecordSessionLetter]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.SessionCallRecorded, E.SessionTurnCounted, E.SessionEnded, E.SessionLettered]

  # ---- execute ----

  def execute(s, %C.RecordSessionCall{} = c) do
    with {:ok, task} <- session_task(s, c.task) do
      if c.key in calls(task),
        do: [],
        else: %E.SessionCallRecorded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          key: c.key,
          entry: c.entry
        }
    end
  end

  def execute(s, %C.CountSessionTurn{} = c) do
    with {:ok, task} <- session_task(s, c.task) do
      cond do
        c.key in turn_keys(task) ->
          []

        turns(task) >= c.ceiling ->
          {:error,
           Error.new(:sunna_session_out_of_turns, :sunna_session_out_of_turns,
             named: "out of turns: #{turns(task)} of #{c.ceiling}"
           )}

        true ->
          %E.SessionTurnCounted{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            act: c.act,
            key: c.key,
            count: turns(task) + 1
          }
      end
    end
  end

  def execute(s, %C.RecordSessionLetter{} = c) do
    with {:ok, task} <- session_task(s, c.task) do
      if c.ended in lettered(task),
        do: [],
        else: %E.SessionLettered{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          ended: c.ended,
          letter: c.letter,
          to: c.to
        }
    end
  end

  # ---- apply ----

  def apply(s, %E.SessionCallRecorded{} = e),
    do: update(s, e.task, &Map.put(&1, :session_calls, [e.key | calls(&1)]))

  def apply(s, %E.SessionTurnCounted{} = e),
    do:
      update(
        s,
        e.task,
        &Map.merge(&1, %{session_turns: e.count, session_turn_keys: [e.key | turn_keys(&1)]})
      )

  def apply(s, %E.SessionEnded{}), do: s

  def apply(s, %E.SessionLettered{} = e),
    do: update(s, e.task, &Map.put(&1, :session_letters, [e.ended | lettered(&1)]))

  @doc """
  A task's state as it opens: marked a session's, its counters beside it,
  empty. The fire's own fields live on the task's row, never here: a
  snapshot reads every map key back as an atom (`QueueSnapshot`), so the
  state keeps only lists of the keys it has seen.
  """
  def opened(task, _session) do
    Map.merge(task, %{
      session: true,
      session_calls: [],
      session_turns: 0,
      session_turn_keys: [],
      session_letters: []
    })
  end

  defp calls(task), do: Map.get(task, :session_calls) || []
  defp turn_keys(task), do: Map.get(task, :session_turn_keys) || []
  defp lettered(task), do: Map.get(task, :session_letters) || []
  defp turns(task), do: Map.get(task, :session_turns) || 0

  @doc "After any event: a session step reopened counts its turns again (sunna#267)."
  def after_fold(s, %E.ActivityReopened{task: n}) do
    case s.tasks[n] do
      %{session: true} -> update(s, n, &Map.put(&1, :session_turns, 0))
      _ -> s
    end
  end

  def after_fold(s, _event), do: s

  # ---- the terminal transitions (sunna#268) ----

  @terminal ~w(done failed blocked)

  @doc """
  A command's events with a session's terminal transition added (sunna#268):
  its step entering done, failed or blocked, or its task closing (dropped,
  archived, or complete by a skip) while the step had not already ended.
  `fold` folds an event onto the state, to read where the step stands
  after. Anything else passes as it came.
  """
  def ended(result, s, c, fold) do
    with %{session: true} = task <- s.tasks[Map.get(c, :task)],
         events when events != [] <- List.wrap(result),
         true <- Enum.all?(events, &is_struct/1) do
      after_s = Enum.reduce(events, s, &fold.(&2, &1))
      events ++ transitions(task, s, after_s, events, c)
    else
      _ -> result
    end
  end

  defp transitions(task, before, after_s, events, c) do
    case List.flatten(task.layers) do
      [act | _] -> transitions(task, act, before.acts[act], after_s.acts[act], events, c)
      [] -> []
    end
  end

  defp transitions(_task, _act, nil, _now, _events, _c), do: []
  defp transitions(_task, _act, _was, nil, _events, _c), do: []

  defp transitions(task, act, %{status: was}, %{status: now}, events, c) do
    closing =
      Enum.find(events, &(&1.__struct__ in [E.TaskDropped, E.TaskArchived, E.TaskCompleted]))

    cond do
      now in @terminal and now != was ->
        note = note(events, act)
        [ended_event(c, task, act, how(now, note), note)]

      closing != nil and was not in @terminal and now not in @terminal ->
        [ended_event(c, task, act, closed_how(closing), Map.get(closing, :note))]

      true ->
        []
    end
  end

  # A stop or her safe word fails the step with the line's words
  # (sunna#109, #165): written stopped, with no person's name (sunna#268).
  defp how("done", _note), do: "finished"
  defp how("failed", "Stopped mid-run" <> _), do: "stopped"
  defp how(status, _note), do: status

  defp closed_how(%E.TaskDropped{}), do: "dropped"
  defp closed_how(%E.TaskArchived{}), do: "archived"
  defp closed_how(%E.TaskCompleted{}), do: "skipped"

  # The move's own words: a finish's note, a block's reason, a fail's what.
  defp note(events, act) do
    Enum.find_value(events, fn
      %E.ActivityDone{act: ^act} = e -> e.note || e.result
      %E.ActivityBlocked{act: ^act} = e -> e.reason
      %E.ActivityFailed{act: ^act} = e -> e.what
      _ -> nil
    end)
  end

  defp ended_event(c, task, act, how, note),
    do: %E.SessionEnded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: task.number,
      act: act,
      how: how,
      note: note
    }

  # ---- shared ----

  defp session_task(s, n) do
    case s.tasks[n] do
      %{session: true} = task ->
        {:ok, task}

      _other ->
        {:error,
         Error.new(:sunna_session_refused, :sunna_session_not_a_session,
           named: "task ##{n} is no delegated session"
         )}
    end
  end

  defp update(s, n, fun), do: %{s | tasks: Map.update!(s.tasks, n, fun)}
end
