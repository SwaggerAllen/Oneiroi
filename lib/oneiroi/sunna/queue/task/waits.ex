defmodule Oneiroi.Sunna.Queue.Task.Waits do
  @moduledoc """
  A task waiting on whole tasks (sunna#144), a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136): the wait set by the task's
  owner or a witness, with a reason, checked against the house's waits as
  the caller read them (sunna#127); and cleared, by a person, or by the
  release manager when the task waited on completes or is dropped
  (`QueueRelease`, sunna#125).

  The wait refuses no move a person makes (sunna/queue#55). What it holds
  the other parts read through `Acts.waits/1`: the completing pass adds
  nothing while one stands (`Acts.completing/4`, sunna/queue#57), a
  person's close that would end the task is held (`Triage`), a step
  that can't go on rests (`Rests`), and the last wait's clearing
  reconciles what was held, once (sunna/queue#59).

  Writes the task's `waits_on`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [me: 1, open_task: 2]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  # How each command a task's stream takes stands against a wait
  # (sunna/queue#60), read by a test against the router's dispatch list.
  @classified %{
    not_applicable: ~w(OpenTask),
    close_held:
      ~w(FinishActivity SkipActivity DecideReview StandWaiver EditLayers ChangeGate AnswerQuestion WithdrawQuestion TakeHeldClose LapseApprovals),
    by_hand:
      ~w(TakeActivity HandOffActivity ListenActivity EndListen BlockActivity FailActivity ReopenActivity MoveToOwnLayer AssignActivity WithdrawWaiver AddQuestion RouteQuestion AttachPr FillSlot AttachDocument DetachDocument RespellArtifacts NoteTask NoticeWitness ChangeMark DropTask ResetTask ArchiveTask RestoreTask SetTaskWait ClearTaskWait HoldStep ReleaseHold UnattachFiling WithdrawHeldClose SortTask DecideTriage FoldIn),
    platform_waits: ~w(SkipNothingToDo),
    fact: ~w(SettleMerge SettleAutoMerge SettleRelease),
    unchanged:
      ~w(SettleBinding EndBinding ResumeBinding MoveBinding BlockForLimit RestStep LiftRest RecordSessionCall CountSessionTurn RecordSessionLetter HoldAutoMerge ReturnPr HoldMergePass RecordRerun)
  }

  @doc """
  How each command a task's stream takes stands against a standing wait
  (sunna/queue#60), by its name: `:by_hand` (the wait refuses none of
  it; a take by the work line, `line: true`, is the line's claim, which
  waits), `:close_held` (a close that would end the task is recorded and
  held), `:platform_waits` (the platform's own act, doing nothing while
  the wait stands), `:fact` (recorded, what follows it waiting),
  `:unchanged` (bookkeeping) or `:not_applicable`; nil for a command
  left unclassified.
  """
  @spec classification(String.t()) :: atom() | nil
  def classification(name) do
    Enum.find_value(@classified, fn {class, names} -> if name in names, do: class end)
  end

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.SetTaskWait, C.ClearTaskWait]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.TaskWaitSet, E.TaskWaitCleared]

  # ---- execute ----

  def execute(%{} = s, %C.SetTaskWait{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- setter(task, c),
         :ok <- reason_ok(c.reason),
         :ok <- verdict(task, c.on, c.waits),
         :ok <- on_triage(task, c) do
      # Already waiting: the same wait, unless its kind is now a spin-off
      # wait it was not (sunna/queue#11, #14).
      if c.on in waits_of(task) and
           (c.spin_off != true or c.on in List.wrap(Map.get(task, :spin_waits))) do
        []
      else
        reason = String.trim(c.reason)

        %E.TaskWaitSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          on: c.on,
          reason: reason,
          spin_off: c.spin_off == true,
          note: reason
        }
      end
    end
  end

  # The release manager's clearing (sunna#144): nothing unless the task
  # still waits on that task, whatever has become of the task since, so
  # a clearing asked twice, or for a task closed meanwhile, writes
  # nothing rather than failing.
  def execute(%{} = s, %C.ClearTaskWait{how: how} = c)
      when how in ["done", "dropped", "release", "folded"] do
    case s.tasks[c.task] do
      %{} = task ->
        if c.on in waits_of(task),
          do: cleared(c, c.note || Rules.graph_wait_cleared_words(c.on, c.task, how)),
          else: []

      _none ->
        []
    end
  end

  def execute(%{} = s, %C.ClearTaskWait{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- owner_or_witness(task, c.actor),
         :ok <- waiting_on(task, c.on) do
      cleared(%{c | how: "removed"}, needed_words(task, c.on) <> (c.note || ""))
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.TaskWaitSet{} = e) do
    s = put_waits(s, e.task, &Enum.uniq(&1 ++ [e.on]))

    # A source's wait on its own spin-off (sunna/queue#11).
    if e.spin_off == true,
      do:
        put_task(
          s,
          e.task,
          &Map.put(&1, :spin_waits, Enum.uniq(List.wrap(Map.get(&1, :spin_waits)) ++ [e.on]))
        ),
      else: s
  end

  # One wait, so its removal ends it for the owed work that needed it too
  # (sunna/queue#10).
  def apply(%{} = s, %E.TaskWaitCleared{} = e) do
    s
    |> put_waits(e.task, &List.delete(&1, e.on))
    |> put_task(e.task, fn t ->
      t
      |> Map.put(:spin_waits, List.delete(List.wrap(Map.get(t, :spin_waits)), e.on))
      |> Map.put(:needs, Map.delete(Map.get(t, :needs) || %{}, e.on))
    end)
  end

  defp put_task(s, n, fun), do: %{s | tasks: Map.update!(s.tasks, n, fun)}

  # A removal first names the owed work that needed the wait (sunna/queue#10).
  defp needed_words(task, on) do
    case Map.get(Map.get(task, :needs) || %{}, on, []) do
      [] -> ""
      filings -> "Folded work for #{Enum.map_join(filings, ", ", &"##{&1}")} needed this wait. "
    end
  end

  # A task in triage is waited on only by a sibling (attached to the same
  # step) or by its own source (sunna/queue#8, #11); a wait the platform
  # moves by a fold is checked there.
  defp on_triage(_task, %{by: by}) when by in ["filer", "platform"], do: :ok

  defp on_triage(task, %{on: on, waits: %{triage: triage}}) when is_map_key(triage, on) do
    {source, act} = attached_to(triage[on])
    mine = Map.get(Map.get(task, :triage) || %{}, :attached)

    cond do
      source == task.number ->
        :ok

      sibling?(mine, act) ->
        :ok

      true ->
        {:error,
         Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_on_triage,
           named:
             "task ##{on} is in triage: only its siblings or its source wait on it there; wait on it once it is accepted"
         )}
    end
  end

  defp on_triage(_task, _c), do: :ok

  defp attached_to(%{} = a), do: {a["task"] || a[:task], a["act"] || a[:act]}
  defp attached_to(_none), do: {nil, nil}

  defp sibling?(%{act: mine}, act) when is_binary(act), do: mine == act
  defp sibling?(_mine, _act), do: false

  # The task's owner or a witness sets a wait; the filer of an attached
  # filing may set its source waiting on it as she files, whether or not
  # she owns the source (sunna/queue#11), and a fold moves the waits on
  # its filing (sunna/queue#8), each checked by its caller. Permission is
  # never the wait's kind.
  defp setter(_task, %{by: by}) when by in ["filer", "platform"], do: :ok
  defp setter(task, c), do: owner_or_witness(task, c.actor)

  # ---- the checks ----

  defp cleared(c, note),
    do: %E.TaskWaitCleared{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      on: c.on,
      how: c.how,
      note: note
    }

  defp put_waits(s, n, fun),
    do: %{s | tasks: Map.update!(s.tasks, n, &Map.put(&1, :waits_on, fun.(waits_of(&1))))}

  defp waits_of(task), do: List.wrap(Map.get(task, :waits_on))

  # The same classes that drop a task (sunna#144).
  defp owner_or_witness(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_wait_not_yours,
           shown: %{task: task.number}
         )}
  end

  defp reason_ok(text) do
    case Rules.words_fault(text, 500) do
      nil ->
        :ok

      :blank ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_wait_reason_invalid)}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_queue_wait_reason_long,
           named: Rules.too_long_words("the wait's reason", n, 500)
         )}
    end
  end

  defp waiting_on(task, on) do
    if on in waits_of(task),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_waiting, :sunna_queue_wait_absent,
           shown: %{task: task.number, on: on}
         )}
  end

  # Read against the house's waits as the caller read them (sunna#127):
  # `waits` is `%{known: [n], waits: %{n => [m]}}`.
  defp verdict(task, on, %{known: known, waits: waits}) when is_integer(on) do
    shown = [shown: %{task: task.number, on: on}]

    case Rules.graph_block_verdict(known, waits, task.number, on) do
      :ok ->
        :ok

      :self ->
        {:error, Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_self, shown)}

      :cycle ->
        {:error, Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_cycle, shown)}

      :no_such_task ->
        {:error, Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_missing, shown)}
    end
  end

  defp verdict(task, on, _waits),
    do:
      {:error,
       Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_not_a_task,
         shown: %{task: task.number, on: on}
       )}
end
