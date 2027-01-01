defmodule Oneiroi.Sunna.Wakes.TaskSessions do
  @moduledoc """
  What a task's moves owe its members' sessions, asked of
  `TaskSessionWorker`: a task's close releases every work session open
  on it (sunna#188), complete, dropped or archived, each once; and a
  platform line notifies only the people it concerns (sunna#190), by
  sunna#189's one destination: a review decided with changes the step it
  returns to, a repin or a draft change the ready, undecided reviews of
  that document, a merge the review waiting on it.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing; a task
  closed before it has no session to release, since none was opened.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_task_sessions",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  # A schedule's own moves notify nobody ("checkins" before the rename).
  def handle(%{actor: %{kind: :job, id: id}}, _metadata) when id in ["schedule", "checkins"],
    do: :ok

  def handle(%E.TaskCompleted{} = e, _metadata), do: release(e, "complete")
  def handle(%E.TaskDropped{} = e, _metadata), do: release(e, "dropped")
  def handle(%E.TaskArchived{} = e, _metadata), do: release(e, "archived")

  # The platform lines that notify (sunna#190): a review's decision, a
  # merge, and a step done that a review returned changes to.
  def handle(%E.ReviewDecided{outcome: outcome} = e, metadata)
      when outcome in ["approved", "changes"],
      do:
        line(e, metadata, "decided", %{
          "outcome" => outcome,
          "pin" => e.pin,
          "to" => e.return_to || List.first(e.returned || []),
          "by" => Rules.assignee_of_actor(e.actor)
        })

  def handle(%E.MergeSettled{} = e, metadata), do: line(e, metadata, "merged", %{"sha" => e.sha})

  def handle(%E.MergedByPlatform{} = e, metadata),
    do: line(e, metadata, "merged", %{"sha" => e.sha})

  def handle(%E.ActivityDone{} = e, metadata), do: line(e, metadata, "done", %{"pin" => e.pin})

  # The gate act (sunna/queue#29): on the bell of everyone whose step it
  # changes, the review's holder and the holders of what it guards.
  def handle(%E.GateDropped{} = e, metadata) do
    rid = Rules.get(e.review, :id)

    line(Map.put(e, :act, rid), metadata, "gate", %{
      "words" => Rules.gates_act_words(e.actor, "drop", rid, e.note),
      "holders" => [Rules.get(e.review, :assignee)],
      "acts" => List.wrap(e.gated),
      "by" => Rules.assignee_of_actor(e.actor)
    })
  end

  def handle(%E.GateAdded{} = e, metadata) do
    line(e, metadata, "gate", %{
      "words" => Rules.gates_act_words(e.actor, "add", e.act, e.note),
      "holders" => [Rules.get(e.spec, :assignee)],
      "acts" => List.flatten(Enum.drop(e.layers, e.position + 1) |> Enum.take(1)),
      "by" => Rules.assignee_of_actor(e.actor)
    })
  end

  # Triage's lines (sunna/queue#9, #11): a fold tells the step it held
  # and the step that owes its work, live or not; a held close returned
  # tells its step; a spin-off dropped tells the source it waited on it.
  def handle(%E.TaskFolded{} = e, metadata),
    do:
      line(e, metadata, "folded", %{
        "filing" => e.filing,
        "owing" => e.owing,
        "words" => e.line
      })

  def handle(%E.HeldCloseEnded{how: "returned"} = e, metadata),
    do: line(e, metadata, "returned", %{"note" => e.note})

  # A wait set: one notice to each holder of a started step of the task
  # (sunna/queue#55), naming her started steps.
  def handle(%E.TaskWaitSet{} = e, metadata),
    do:
      line(Map.put(e, :act, nil), metadata, "waited", %{
        "on" => e.on,
        "reason" => e.reason,
        "by" => Rules.assignee_of_actor(e.actor)
      })

  def handle(%E.TaskWaitCleared{how: "dropped"} = e, metadata),
    do: line(Map.put(e, :act, nil), metadata, "unpaused", %{"on" => e.on, "note" => e.note})

  def handle(_event, _metadata), do: :ok

  # One job an event: its id, since two moves can share an instant.
  defp line(e, metadata, step, about) do
    _ =
      Jobs.enqueue(
        TaskSessionWorker,
        Map.merge(about, %{
          "step" => step,
          "event" => metadata.event_id,
          "household_id" => e.id,
          "task" => e.task,
          "act" => e.act,
          "at" => DateTime.to_iso8601(e.at)
        }),
        unique: [
          period: :infinity,
          keys: [:event, :step],
          states: [:available, :scheduled, :executing, :retryable, :completed]
        ]
      )

    :ok
  end

  defp release(e, reason) do
    _ =
      Jobs.enqueue(
        TaskSessionWorker,
        %{"step" => "release", "household_id" => e.id, "task" => e.task, "reason" => reason},
        unique: [
          period: :infinity,
          keys: [:step, :household_id, :task, :reason],
          states: [:available, :scheduled, :executing, :retryable, :completed]
        ]
      )

    :ok
  end
end
