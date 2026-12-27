defmodule Oneiroi.Sunna.Coder.Workers do
  @moduledoc """
  A task's worker under her coder (sunna/coder#3), read off the task's
  row (`Oneiroi.Sunna.Queue.Task.Workers` decides it on the task's
  stream): which conversation of her primary coder holds the task's
  coding steps, whether it is still open, the brief her handoff run
  writes it, and a mention's turn to it.

  - **Working, lost, released.** A worker is `working` while the task is
    open and its conversation has not ended; `lost` once its conversation
    ended (the row's state, from the binding's end, or the conversation
    itself read ended), until a resume of the same session makes it
    working again; `released` once the task closed. Whether a worker can
    be resumed after its conversation restarts is not verified for either
    runtime: a resumed session that keeps its session key keeps its
    worker, and one that comes back under a new key is a new
    conversation, so the task's next coding step gets a new worker and a
    full brief (the lost-worker rule).
  - **Routing.** With the worker's conversation open, a handoff of the
    task's step goes to it (`Oneiroi.Sunna.Coder.Bindings`).
  - **Briefs.** The first brief, and the first after a replacement, is
    full; a later one is short, naming the step, the exact pin, what
    changed since the worker's last step, any review note and what done
    looks like. The pin outranks the worker's memory.
  - **A mention's turn** (seshat/turns#3's `@T<n>-<resident>-coder`) is a
    letter to the conversation holding the worker, citing its latest
    step, asking it to answer in the thread; it moves no step.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Store.Queue, as: S

  # The system's facade, named by atom: part B's summary lives there
  # (`task_brief/4`, sunna/work#4), and this subsystem never depends on
  # its own system's facade at compile time.
  @sunna :"Elixir.Oneiroi.Sunna"

  @type t :: %{
          resident_id: String.t(),
          session_key: String.t(),
          title: String.t() | nil,
          state: String.t(),
          started_at: DateTime.t(),
          act: String.t() | nil,
          replaced: non_neg_integer()
        }

  @doc """
  The task's worker (sunna/coder#3): `%{resident_id, session_key, title,
  state: "working" | "lost" | "released", started_at, act, replaced}`,
  or nil when the task never had one. A worker recorded working whose
  conversation has ended reads lost.
  """
  @spec task_worker(String.t(), pos_integer()) :: t() | nil
  def task_worker(household_id, task) do
    case row(household_id, task) do
      %S.Task{worker_resident_id: id, worker_session_key: key} = t
      when is_binary(id) and is_binary(key) ->
        %{
          resident_id: id,
          session_key: key,
          title: t.worker_title,
          state: state(t),
          started_at: t.worker_started_at,
          act: t.worker_act,
          replaced: t.worker_replaced || 0
        }

      _none ->
        nil
    end
  end

  defp state(%S.Task{worker_state: "working"} = t) do
    case Kumbukumbu.conversation(t.worker_resident_id, t.worker_session_key) do
      %{ended: true} -> "lost"
      _open_or_unknown -> "working"
    end
  end

  defp state(%S.Task{worker_state: state}), do: state

  @doc """
  The task's worker when it can take the step now: working, hers, and its
  conversation one of her primary's open conversations. Else nil, and the
  handoff chooses as sunna#219 has it.
  """
  @spec open_worker(String.t(), pos_integer(), String.t(), [map()]) :: t() | nil
  def open_worker(household_id, task, resident_id, open) do
    with %{state: "working", resident_id: ^resident_id, session_key: key} = w <-
           task_worker(household_id, task),
         true <- Enum.any?(open, &(&1.session_key == key)) do
      w
    else
      _ -> nil
    end
  end

  @doc """
  The open worker for a step her primary handles, its runtime read now:
  nil when the step is no coder's or the task's worker cannot take it.
  """
  @spec open_worker_for(String.t(), pos_integer(), String.t()) :: t() | nil
  def open_worker_for(household_id, task, resident_id) do
    runtime = Queue.primary_runtime(resident_id)

    open_worker(
      household_id,
      task,
      resident_id,
      Kumbukumbu.open_coder_conversations(resident_id, runtime)
    )
  end

  # ---- the brief (sunna/coder#3, sunna/work#4) ----

  @doc """
  The brief paragraph of her handoff run's prompt for a step of the task
  (sunna/coder#3): short when the task's worker can take it (the step,
  the exact pin, what changed since the worker's last step, any review
  note, what done looks like), full when the task has no worker yet or
  its worker was lost. Either way the worker reads the document at the
  pin before it changes anything, and stops and asks where the brief and
  the pin disagree.
  """
  @spec brief(String.t(), pos_integer(), String.t(), String.t()) :: String.t()
  def brief(household_id, task, act, resident_id) do
    case open_worker_for(household_id, task, resident_id) do
      %{} = w -> short(household_id, task, act, resident_id, w)
      nil -> full(task, task_worker(household_id, task))
    end
  end

  @pin_rule "Tell it to read the document at that pin before it changes anything, since what it remembers may be an older revision, and to stop and ask where your brief and the pin disagree."

  defp short(household_id, task, act, resident_id, w) do
    since = last_step_at(household_id, task, act, w.session_key)

    "\n\n**The brief: short** (sunna/coder#3). Task ##{task}'s worker is your coder's conversation #{where(w)}, which has done its coding steps since #{w.act}: the handoff goes to it. Write the letter as a short brief and say so at its head (\"Short brief\"): the step (#{act}), the exact pin to work from, what changed since its last step (below), any review note to answer, and what done looks like. " <>
      @pin_rule <>
      "\n\nWhat changed since its last step:\n\n" <>
      changed(household_id, task, resident_id, since)
  end

  defp full(task, %{state: "lost"} = w),
    do:
      "\n\n**The brief: full** (sunna/coder#3). Task ##{task}'s worker, #{where(w)}, was lost: its conversation ended. The conversation this step binds to becomes the task's new worker, and the task's history says the worker was replaced. " <>
        full_words()

  defp full(task, _none_or_released),
    do:
      "\n\n**The brief: full** (sunna/coder#3). Task ##{task} has no worker yet: the conversation this step binds to becomes its worker, kept for the task's coding steps until it closes, and for no other task's. " <>
        full_words()

  defp full_words,
    do:
      "Write the letter as a full brief and say so at its head (\"Full brief\"): the task and what it is for, the step, the document it builds from with its exact pin, what done looks like, and anything it cannot find in the document. " <>
        @pin_rule

  defp where(%{title: title, session_key: key}) when is_binary(title),
    do: "#{inspect(title)}, session_key #{key}"

  defp where(%{session_key: key}), do: "session_key #{key}"

  # When the worker last moved one of the task's steps: the latest of its
  # other steps bound to its conversation.
  defp last_step_at(household_id, task, act, key) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where:
            a.household_id == ^household_id and a.task == ^task and a.act_id != ^act and
              a.binding_session_key == ^key,
          select: max(a.updated_at)
        )
      )
    end)
  end

  # What changed since the worker's last step: part B's summary
  # (`Oneiroi.Sunna.task_brief/4`, sunna/work#4) when this build has it,
  # else the task's history lines since then (`history_since/3`).
  defp changed(household_id, task, resident_id, since) do
    args = [household_id, task, resident_id, since]

    if Code.ensure_loaded?(@sunna) and function_exported?(@sunna, :task_brief, 4),
      do: Kernel.apply(@sunna, :task_brief, args),
      else: history_since(household_id, task, since)
  end

  @doc """
  The task's history lines since an instant, one a line, oldest first:
  what changed on the task while its worker was not working it. The
  stand-in for part B's `task_brief/4` where this build has none.
  """
  @spec history_since(String.t(), pos_integer(), DateTime.t() | nil) :: String.t()
  def history_since(household_id, task, since) do
    lines =
      Scope.platform(fn ->
        Repo.all(
          from(h in S.History,
            where:
              h.household_id == ^household_id and h.task == ^task and
                (is_nil(type(^since, :utc_datetime_usec)) or
                   h.at > type(^since, :utc_datetime_usec)),
            order_by: [h.at, h.id],
            select: %{act: h.act_id, what: h.what, outcome: h.outcome, pin: h.pin, note: h.note}
          )
        )
      end)

    case lines do
      [] -> "Nothing recorded on the task since."
      lines -> Enum.map_join(lines, "\n", &line/1)
    end
  end

  defp line(h) do
    [h.act, h.what, h.outcome, h.pin && "at #{h.pin}", h.note]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
    |> then(&("- " <> &1))
  end

  # ---- a mention's turn (sunna/coder#3, seshat/turns#3) ----

  @doc """
  One mention's turn to the task's worker: a letter to the conversation
  holding it, citing the worker's latest step so it goes by that
  conversation's key, naming the thread and the reply and asking it to
  answer there. It moves no step: the platform writes it, so it lifts no
  rest, and nothing else reads it as a move. Refused, naming the check,
  when the task has no worker (`sunna_worker_none`), when the worker is
  another resident's coder's (`sunna_worker_not_hers`), or when it is
  lost or released (`sunna_worker_unavailable`).
  """
  @spec worker_turn(String.t(), pos_integer(), String.t(), map()) ::
          {:ok, :sent} | {:error, Error.t()}
  def worker_turn(household_id, task, resident_id, attrs) do
    with {:ok, w} <- reachable(task_worker(household_id, task), task, resident_id),
         {:ok, _sent} <-
           Kumbukumbu.send_letter(
             resident_id,
             nil,
             %{
               to: "coder",
               to_session: w.session_key,
               text: turn_text(task, attrs),
               step: %{
                 "household" => household_id,
                 "task" => task,
                 "act" => latest_act(household_id, task, w)
               }
             },
             Actor.platform()
           ) do
      {:ok, :sent}
    end
  end

  defp reachable(nil, task, _resident_id),
    do:
      {:error,
       Error.new(:sunna_worker_none, :sunna_workers_none,
         named: "task ##{task} has no worker under a coder yet"
       )}

  defp reachable(%{resident_id: id}, task, resident_id) when id != resident_id,
    do:
      {:error,
       Error.new(:sunna_worker_not_hers, :sunna_workers_not_hers,
         named: "task ##{task}'s worker is under another resident's coder"
       )}

  defp reachable(%{state: "working"} = w, _task, _resident_id), do: {:ok, w}

  defp reachable(%{state: state}, task, _resident_id),
    do:
      {:error,
       Error.new(:sunna_worker_unavailable, :sunna_workers_unavailable,
         named: "task ##{task}'s worker is #{state}",
         state: state
       )}

  # The worker's latest step on the task: the one bound to its
  # conversation most recently, else the step that started it.
  defp latest_act(household_id, task, w) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where:
            a.household_id == ^household_id and a.task == ^task and
              a.binding_session_key == ^w.session_key,
          order_by: [desc: a.binding_since],
          limit: 1,
          select: a.act_id
        )
      )
    end) || w.act
  end

  defp turn_text(task, attrs) do
    thread = field(attrs, :thread)
    reply = field(attrs, :reply)
    by = field(attrs, :by) || "someone"
    note = field(attrs, :note)

    at = if reply, do: "#{thread}, reply ##{reply}", else: "#{thread}"

    [
      "Oneiroi: you are task ##{task}'s worker, and #{by} mentions you in #{at} (sunna/coder#3, seshat/turns#3).",
      note && "What it asks: #{note}",
      "Answer there with household_reply on that thread#{if reply, do: ", in_reply_to #{reply}", else: ""}: your post shows as her coder's. This one turn moves no step and settles nothing; a mention asks, it does not oblige, and a decision still goes by the queue (sunna/questions#4)."
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp field(attrs, key), do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))

  defp row(household_id, task) do
    Scope.platform(fn ->
      Repo.one(from(t in S.Task, where: t.household_id == ^household_id and t.number == ^task))
    end)
  end
end
