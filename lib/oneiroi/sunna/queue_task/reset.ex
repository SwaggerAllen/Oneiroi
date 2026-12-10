defmodule Oneiroi.Sunna.QueueTask.Reset do
  @moduledoc """
  The two reset buttons, a part of a task's aggregate
  (`Oneiroi.Sunna.QueueTask`, sunna#136): a witness's alone, on one open
  task, each reading and changing its live record (its activities, their
  statuses, holders and decisions, its slots and its questions), never
  its history.

  - The template reset (sunna#205) rebuilds the task's layers from its
    template's current version, resolved for the task by the caller, and
    is refused naming the first fact that shows the task has started: an
    approval, an answer, a filled slot, a finished activity, a taken step
    or an open question, in that order.
  - The document reset (sunna#206) detaches what the task generated (its
    attached documents but its sources, and every filled slot's
    artifact), cancels a taken step openly, closes an open question
    unanswered, and rebuilds the task on the version it is on as not
    started: every activity waiting, held by nobody yet, with no decision,
    every slot empty and no question.

  Each writes one `TaskReset` carrying the live record at the click, the
  versions before and after, what it detached, cancelled and closed, and
  the reason. The rebuilt activities take new ids, numbered on from the
  task's highest; every old id is kept as removed, so a later move on it
  is refused naming the reset (`Acts.absent/2`).

  Writes the task's `layers`, `next_k`, `template_version`,
  `resolve_conflicts`, `removed` and the merge pass's counts, and its
  activities.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.QueueTask.Acts,
    only: [activity_from: 3, get: 2, open_task: 2, optional_words: 1, resolves_conflicts?: 2]

  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueRules, as: R

  @unknown Assignee.print(Assignee.unknown())

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.ResetTask]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.TaskReset, E.StepCancelled, E.QuestionClosed]

  # ---- execute ----

  def execute(%{} = s, %C.ResetTask{} = c) do
    reason = R.blank_nil(c.reason)

    with {:ok, task} <- open_task(s, c.task),
         :ok <- witness(c.actor),
         :ok <- optional_words(reason) do
      acts = for layer <- task.layers, id <- layer, do: s.acts[id]

      case c.kind do
        "template" -> template_reset(task, acts, reason, c)
        "documents" -> document_reset(task, acts, reason, c)
        _other -> {:error, Error.new(:sunna_queue_invalid, :sunna_queue_reset_kind)}
      end
    end
  end

  # ---- the template reset (sunna#205) ----

  defp template_reset(task, acts, reason, c) do
    with :ok <- has_template(task),
         :ok <- template_read(task, c.layers),
         :ok <- not_started(acts),
         {:ok, layers} <- numbered(task, c.layers),
         :ok <- R.task_shape_ok(layers, 0),
         :ok <- R.task_builders(List.flatten(layers), c.builders, get(task, :template)) do
      [reset(task, acts, "template", layers, c.version, %{}, reason, c)]
    end
  end

  defp has_template(task) do
    if is_binary(Map.get(task, :template)),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_reset_no_template, :sunna_queue_reset_no_template,
           named:
             "task ##{task.number} was opened from no template, so it has no current version to be reset onto"
         )}
  end

  defp template_read(_task, layers) when is_list(layers) and layers != [], do: :ok

  defp template_read(task, _none),
    do:
      {:error,
       Error.new(:sunna_queue_no_such_template, :sunna_queue_reset_template_absent,
         named: "the house has no template named #{task.template}"
       )}

  # The first fact that shows the task has started, in the order the
  # rule lists them (sunna#205): an approval, an answer, a filled slot, a
  # finished activity, a taken step, an open question.
  defp not_started(acts) do
    checks = [
      {"approved", &(&1.type == "review" and is_binary(&1.approved_pin))},
      {"waived", &is_binary(Map.get(&1, :waived_by))},
      {"answered", &(&1.type == "question" and &1.status == "done")},
      {"filled", &filled?/1},
      {"done", &(&1.status == "done")},
      {"skipped", &(&1.status == "skipped")},
      {"taken", &(&1.type != "question" and &1.status in ~w(active blocked failed))},
      {"open", &(&1.type == "question" and &1.status not in ~w(done skipped))}
    ]

    case Enum.find_value(checks, &first_fact(&1, acts)) do
      nil ->
        :ok

      {what, act} ->
        fact = fact(what, act)

        {:error,
         Error.new(:sunna_queue_reset_started, :sunna_queue_reset_started,
           named: fact,
           shown: %{fact: fact, act: act.id, what: what}
         )}
    end
  end

  defp first_fact({what, test}, acts) do
    case Enum.find(acts, test) do
      nil -> nil
      act -> {what, act}
    end
  end

  defp fact("filled", act), do: "slot #{act.slot} filled (#{act.id})"
  defp fact(what, act), do: "#{act.id} #{what}"

  defp filled?(act),
    do:
      is_binary(act.slot) and is_binary(act.artifact) and
        not String.starts_with?(act.artifact, "slot:")

  # The template's layers as the task's own, numbered on from the task's
  # highest id: an id is never given twice in a task.
  defp numbered(task, layers) do
    with {:ok, numbered} <- R.task_layers(task.number, layers) do
      shift = (Map.get(task, :next_k) || 1) - 1
      {:ok, Enum.map(numbered, fn layer -> Enum.map(layer, &shifted(&1, shift)) end)}
    end
  end

  defp shifted(a, shift),
    do: %{a | id: shift_id(a.id, shift), throwback: a.throwback && shift_id(a.throwback, shift)}

  defp shift_id(id, shift) do
    [n, k] = String.split(id, ".")
    "#{n}.#{String.to_integer(k) + shift}"
  end

  # ---- the document reset (sunna#206) ----

  defp document_reset(task, acts, reason, c) do
    taken = Enum.filter(acts, &taken?/1)
    open = Enum.filter(acts, &open_question?/1)
    attached = attached(c.documents)
    detached = Enum.uniq(attached ++ for(a <- acts, filled?(a), do: a.artifact))

    touched = %{
      detached: detached,
      cancelled: Enum.map(taken, &%{act_id: &1.id, holder: &1.assignee}),
      closed: Enum.map(open, &%{act_id: &1.id, answerer: &1.assignee})
    }

    Enum.map(taken, &cancelled(&1, reason, c)) ++
      Enum.map(open, &closed(&1, reason, c)) ++
      Enum.map(attached, &detach(&1, c)) ++
      withdrawn(task, c) ++
      [
        reset(
          task,
          acts,
          "documents",
          rebuilt(task, acts),
          Map.get(task, :template_version),
          touched,
          reason,
          c
        )
      ]
  end

  defp taken?(a), do: a.type != "question" and a.status in ~w(active blocked failed)
  defp open_question?(a), do: a.type == "question" and a.status not in ~w(done skipped)

  # Every document attached to it but its sources (sunna#206).
  defp attached(documents) do
    for d <- List.wrap(documents),
        get(d, :role) != "source",
        do: get(d, :citation)
  end

  defp cancelled(a, reason, c),
    do: %E.StepCancelled{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: a.id,
      holder: a.assignee,
      reason: reason
    }

  defp closed(q, reason, c),
    do: %E.QuestionClosed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: q.id,
      asks: q.asks,
      answerer: q.assignee,
      reason: reason
    }

  defp detach(citation, c),
    do: %E.DocumentDetached{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      citation: citation
    }

  defp withdrawn(task, c) do
    for {by, _from} <- Map.get(task, :waivers) || %{},
        do: %E.WaiverWithdrawn{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: nil,
          by: by,
          note: "Withdrawn by the document reset: the task is rebuilt as not started."
        }
  end

  # The task's own layers as not started: no question, every activity
  # held by nobody yet with no decision, every slot empty, each with a new
  # id and its throwback carried to the new ids.
  defp rebuilt(task, acts) do
    by_id = Map.new(acts, &{&1.id, &1})
    k0 = Map.get(task, :next_k) || 1

    kept =
      task.layers
      |> Enum.map(fn layer -> Enum.reject(layer, &(by_id[&1].type == "question")) end)
      |> Enum.reject(&(&1 == []))

    ids =
      kept
      |> List.flatten()
      |> Enum.with_index(k0)
      |> Map.new(fn {old, k} -> {old, "#{task.number}.#{k}"} end)

    for layer <- kept do
      for old <- layer do
        a = by_id[old]

        %{
          id: ids[old],
          name: a.name,
          slot: a.slot,
          type: a.type,
          assignee: @unknown,
          artifact: if(is_binary(a.slot), do: "slot:#{a.slot}", else: a.artifact),
          destination: a.destination,
          action: a.action,
          optional: a.optional,
          throwback: a.throwback && ids[a.throwback]
        }
      end
    end
  end

  # ---- the event ----

  # `touched`: what a document reset detached, cancelled and closed.
  defp reset(task, acts, kind, layers, version, touched, reason, c) do
    %E.TaskReset{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      kind: kind,
      template: Map.get(task, :template),
      record: Enum.map(acts, &record/1),
      slots: for(a <- acts, filled?(a), into: %{}, do: {a.slot, a.artifact}),
      version_before: Map.get(task, :template_version),
      version_after: version,
      layers: layers,
      removed: Enum.map(acts, & &1.id),
      detached: Map.get(touched, :detached, []),
      cancelled: Map.get(touched, :cancelled, []),
      closed: Map.get(touched, :closed, []),
      reason: reason
    }
  end

  defp record(a),
    do: %{
      act_id: a.id,
      name: a.name,
      type: a.type,
      status: a.status,
      assignee: a.assignee,
      decision: decision(a),
      pin: a.approved_pin,
      answer: Map.get(a, :answer),
      slot: a.slot,
      artifact: a.artifact
    }

  defp decision(%{type: "review"} = a) do
    cond do
      is_binary(Map.get(a, :waived_by)) -> "waived"
      is_binary(a.approved_pin) -> "approved"
      true -> nil
    end
  end

  defp decision(_a), do: nil

  # ---- apply ----

  # The cancel and the close are the reset's own notices to their
  # holders; the rebuild is the reset's fold.
  def apply(%{} = s, %E.StepCancelled{}), do: s
  def apply(%{} = s, %E.QuestionClosed{}), do: s

  def apply(%{} = s, %E.TaskReset{} = e) do
    task = s.tasks[e.task]
    removed = List.wrap(e.removed)
    cancelled = for c <- List.wrap(e.cancelled), into: MapSet.new(), do: get(c, :act_id)
    when_words = e.at |> DateTime.to_date() |> Date.to_iso8601()
    why = if e.reason, do: " (#{e.reason})", else: ""

    gone =
      for id <- removed, into: %{} do
        words =
          if MapSet.member?(cancelled, id),
            do: "#{id} was cancelled by the document reset of #{when_words}#{why}",
            else: "#{id} was replaced by the #{e.kind} reset of #{when_words}#{why}"

        {id, words}
      end

    acts =
      for spec <- List.flatten(e.layers), into: Map.drop(s.acts, removed) do
        act = activity_from(spec, e.task, false)
        {act.id, act}
      end

    layers = Enum.map(e.layers, fn layer -> Enum.map(layer, &get(&1, :id)) end)

    task =
      task
      |> Map.merge(%{
        layers: layers,
        next_k: max(Map.get(task, :next_k) || 1, next_k(layers)),
        template_version: e.version_after,
        resolve_conflicts: resolves_conflicts?(Map.get(task, :template), e.layers),
        bounces: 0,
        escalation: nil,
        reruns: [],
        held: nil,
        removed: Map.merge(Map.get(task, :removed) || %{}, gone)
      })
      |> then(fn t -> if e.kind == "documents", do: Map.put(t, :waivers, %{}), else: t end)

    %{s | tasks: Map.put(s.tasks, e.task, task), acts: acts}
  end

  defp next_k(layers) do
    layers
    |> List.flatten()
    |> Enum.map(fn id -> id |> String.split(".") |> List.last() |> String.to_integer() end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  defp witness(%{kind: :witness}), do: :ok

  defp witness(_actor),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_reset_not_witness,
         named: "only a witness of the house resets a task"
       )}
end
