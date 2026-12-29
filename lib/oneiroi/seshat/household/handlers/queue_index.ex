defmodule Oneiroi.Seshat.Household.Handlers.QueueIndex do
  @moduledoc """
  Every house queue task has its index document in the household
  repository (sunna#80, lily:design/queue-ia §4; spec §6.10, repo first):
  `tasks/<project>/<slug>.md`, rendered from the rows after every event
  that touches the task. Eventual (conventions §7): each such event asks
  `Oneiroi.Seshat.Household.QueueIndexWorker` for a render a moment later, by
  which time the projection has the change; a burst of moves on one task
  is one render.

  It also keeps each house queue task's one thread (seshat#128, #131):
  opened on the task's opening, a gate act's line (sunna/queue#29), and
  the platform's line for a pin change
  (a promotion repointing, a slot filled, a pull request attached), a
  review's decision and a merge, each keyed by its event's number so a
  replay writes it once. A succession's queue has no task threads; its
  jobs write nothing.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "seshat_queue_index",
    consistency: :eventual

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Seshat.Household.QueueIndexWorker
  alias Oneiroi.Seshat.Household.ReviewThreadWorker
  alias Oneiroi.Seshat.Household.TaskThreadWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  # A review's decision goes into its task's thread (seshat#131; a
  # succession's queue, its document's thread, seshat#110).
  @impl Commanded.Event.Handler
  def handle(%Oneiroi.Sunna.Events.Queue.ReviewDecided{} = e, metadata) do
    Jobs.enqueue(ReviewThreadWorker, %{
      "household_id" => e.id,
      "task" => e.task,
      "act" => e.act,
      "outcome" => e.outcome,
      "pin" => e.pin,
      "note" => e.note,
      "actor_kind" => to_string(field(e.actor, :kind)),
      "actor_id" => field(e.actor, :id),
      "event" => metadata[:event_number]
    })

    index(e, metadata)
  end

  def handle(%Oneiroi.Sunna.Events.Queue.TaskOpened{} = e, metadata) do
    # A moment later, by which time the projection has the task's row.
    Jobs.enqueue(
      TaskThreadWorker,
      %{"op" => "open", "household_id" => e.id, "task" => e.number},
      schedule_in: 2
    )

    index(e, metadata)
  end

  # Her task session's claim and release (sunna#188): one receipt each in
  # the house task's thread, keyed by its event's number; a succession's
  # queue has no task threads. Her runs write nothing there.
  def handle(%Oneiroi.Sunna.Events.WorkSessionOpened{space: "house"} = e, metadata),
    do: session_line(e, "claimed her session on this task", metadata)

  def handle(%Oneiroi.Sunna.Events.WorkSessionReleased{space: "house"} = e, metadata),
    do: session_line(e, "released her session on this task (#{e.reason})", metadata)

  # The gate act (sunna/queue#29): one line in the task's thread,
  # `<actor> dropped gate <id>: <note>` (or added), the actor named when
  # the worker writes it; keyed by its event's number, written once.
  def handle(%Oneiroi.Sunna.Events.Queue.GateDropped{} = e, metadata) do
    gate_line(e, "drop", field(e.review, :id), metadata)
    index(e, metadata)
  end

  def handle(%Oneiroi.Sunna.Events.Queue.GateAdded{} = e, metadata) do
    gate_line(e, "add", e.act, metadata)
    index(e, metadata)
  end

  # A sort writes one history line for each changed position (sunna#247).
  def handle(%Oneiroi.Sunna.Events.Queue.BatchSorted{} = e, metadata) do
    for {old, n} <- Enum.zip(e.before, e.after), old != n do
      index(Map.put(e, :task, n), metadata)
    end

    :ok
  end

  def handle(event, metadata) do
    case line(event) do
      nil ->
        :ok

      text ->
        Jobs.enqueue(
          TaskThreadWorker,
          %{
            "op" => "line",
            "household_id" => event.id,
            "task" => event.task,
            "key" => "event:#{metadata[:event_number]}",
            "text" => text
          },
          schedule_in: 2
        )
    end

    index(event, metadata)
  end

  defp gate_line(e, change, review, metadata) do
    Jobs.enqueue(
      TaskThreadWorker,
      %{
        "op" => "gate",
        "household_id" => e.id,
        "task" => e.task,
        "key" => "event:#{metadata[:event_number]}",
        "change" => change,
        "review" => review,
        "note" => e.note,
        "actor_kind" => to_string(field(e.actor, :kind)),
        "actor_id" => field(e.actor, :id)
      },
      schedule_in: 2
    )
  end

  defp session_line(e, words, metadata) do
    with %{id: household_id} <- Oneiroi.Gaia.resident_household(e.id),
         {:ok, %{name: name}} <- Oneiroi.AgathosDaimon.fetch(e.id) do
      Jobs.enqueue(
        TaskThreadWorker,
        %{
          "op" => "line",
          "household_id" => household_id,
          "task" => e.task,
          "key" => "event:#{metadata[:event_number]}",
          "text" => "#{name} #{words}."
        },
        schedule_in: 2
      )
    end

    :ok
  end

  # The platform's line for a task's pin change or merge (seshat#131).
  defp line(%Oneiroi.Sunna.Events.Queue.ArtifactRepointed{why: "redraft"} = e),
    do: "Pin changed: #{e.act}'s new draft moved #{acts(e.acts)} from #{e.from} to #{e.to}."

  defp line(%Oneiroi.Sunna.Events.Queue.ArtifactRepointed{} = e),
    do: "Pin changed: #{e.act}'s promotion moved #{acts(e.acts)} from #{e.from} to #{e.to}."

  defp line(%Oneiroi.Sunna.Events.Queue.SlotFilled{} = e),
    do: "Pin changed: the #{e.slot} slot is filled with #{e.artifact}."

  defp line(%Oneiroi.Sunna.Events.Queue.PrAttached{} = e),
    do: "Pin changed: #{e.act} now names #{e.to}#{was(e.from)}#{at(e.pin)}."

  defp line(%Oneiroi.Sunna.Events.Queue.MergedByPlatform{} = e),
    do: "Merged by the platform: #{e.pr} at #{short(e.sha)}, for #{e.act}. #{e.gate}"

  defp line(%Oneiroi.Sunna.Events.Queue.MergeSettled{} = e),
    do: "Merged: #{e.act}'s pull request at #{short(e.sha)}."

  defp line(_event), do: nil

  defp acts([]), do: "no step"
  defp acts(acts) when is_list(acts), do: Enum.join(acts, ", ")
  defp acts(_none), do: "no step"

  defp was(nil), do: ""
  defp was(from), do: " (was #{from})"

  defp at(nil), do: ""
  defp at(pin), do: ", at #{short(pin)}"

  defp short(nil), do: "an unknown head"
  defp short(sha), do: String.slice(to_string(sha), 0, 12)

  defp index(%{__struct__: module, id: household_id} = event, _metadata) do
    case {queue_event?(module), task_of(event)} do
      {true, n} when is_integer(n) ->
        Jobs.enqueue(
          QueueIndexWorker,
          %{"household_id" => household_id, "task" => n},
          schedule_in: 2,
          unique: [period: 60, keys: [:household_id, :task], states: [:available, :scheduled]]
        )

        :ok

      _other ->
        :ok
    end
  end

  defp index(_event, _metadata), do: :ok

  defp field(nil, _key), do: nil
  defp field(map, key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp queue_event?(module),
    do: match?(["Oneiroi", "Sunna", "Events", "Queue", _], Module.split(module))

  defp task_of(%Oneiroi.Sunna.Events.Queue.TaskOpened{number: n}), do: n
  defp task_of(event), do: Map.get(event, :task)
end
