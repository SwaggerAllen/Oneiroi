defmodule Oneiroi.Sunna.Queue.Task.Reset do
  @moduledoc """
  The two reset buttons, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136): a witness's alone, on one open
  task, each reading and changing its live record (its activities, their
  statuses, holders and decisions, its slots and its questions), never
  its history.

  - The template reset (sunna#205) rebuilds the task's layers from its
    template's current version, or from the current version of a
    template the witness names in its place (the task's template from
    then on), resolved for the task by the caller, and is refused naming the first fact that shows the task has started: an
    approval, an answer, a filled slot, a finished activity, a taken step
    or an open question, in that order (a question an object since
    sunna#197).
  - The document reset (sunna#206) detaches what the task generated (its
    attached documents but its sources, and every filled slot's
    artifact), cancels a taken step openly, withdraws an open question
    as the platform (sunna#197's withdrawn: its lean stands, its answerer
    told), and rebuilds the task on the version it is on as not
    started: every activity waiting, held by nobody yet, with no decision,
    every slot empty, and every question of the old steps kept, marked
    removed.

  Each writes one `TaskReset` carrying the live record at the click, the
  versions before and after, what it detached, cancelled and withdrew, and
  the reason. The rebuilt activities take new ids, numbered on from the
  task's highest; every old id is kept as removed, so a later move on it
  is refused naming the reset (`Acts.absent/2`).

  Writes the task's `layers`, `next_k`, `template_version`,
  `resolve_conflicts`, `removed`, `asking` and the merge pass's counts,
  its activities, and its questions' `removed`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [
      activity_from: 3,
      asking: 1,
      get: 2,
      me: 1,
      open_task: 2,
      optional_words: 1,
      resolves_conflicts?: 2
    ]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  # `Assignee.print(Assignee.unknown())`, written out: a compile-time call
  # into the rules' facade would make this file wait on all it calls.
  @unknown "unknown"

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.ResetTask]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.TaskReset, E.StepCancelled]

  # ---- execute ----

  def execute(%{} = s, %C.ResetTask{} = c) do
    reason = Rules.blank_nil(c.reason)

    with {:ok, task} <- open_task(s, c.task),
         :ok <- resetter(task, c),
         :ok <- optional_words(reason) do
      acts = for layer <- task.layers, id <- layer, do: s.acts[id]
      ids = MapSet.new(acts, & &1.id)

      questions =
        s
        |> Map.get(:questions, %{})
        |> Map.values()
        |> Enum.filter(&(MapSet.member?(ids, &1.asks) and not &1.removed))
        |> Enum.sort_by(&{&1.asks, &1.n})

      case c.kind do
        "template" -> template_reset(task, acts, questions, reason, c)
        "documents" -> document_reset(task, acts, questions, reason, c)
        _other -> {:error, Error.new(:sunna_queue_invalid, :sunna_queue_reset_kind)}
      end
    end
  end

  # ---- the template reset (sunna#205) ----

  # Onto the template the witness named, or the task's own (sunna#205).
  defp template_reset(task, acts, questions, reason, c) do
    onto = c.template || Map.get(task, :template)

    with :ok <- has_template(task, onto),
         :ok <- template_read(onto, c.layers),
         :ok <- not_started(acts, questions),
         :ok <- reviews_kept(task, s_layers(task, acts), c.layers),
         {:ok, layers} <- numbered(task, c.layers),
         :ok <- Rules.task_shape_ok(layers, 0),
         :ok <- Rules.task_builders(List.flatten(layers), c.builders, onto),
         :ok <-
           Rules.fault_ok(
             Rules.bound_fault(List.flatten(layers), c.bound),
             &Error.new(:sunna_queue_bound_refused, :sunna_queue_reset_bound, named: &1)
           ) do
      [
        reset(
          task,
          acts,
          "template",
          layers,
          c.version,
          %{},
          reason,
          c
        )
      ]
    end
  end

  # A reset whose result would change the task's reviews is refused,
  # naming the gate act (sunna/queue#29).
  defp reviews_kept(task, now, layers) do
    if Rules.gates_loose_reviews(now) == Rules.gates_loose_reviews(layers),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_gate_act_required, :sunna_queue_reset_gates,
           named:
             Rules.gates_gate_act_words(
               "the reset would change task ##{task.number}'s reviews from its template's"
             )
         )}
  end

  defp s_layers(task, acts) do
    by_id = Map.new(acts, &{&1.id, &1})
    Enum.map(task.layers, fn layer -> Enum.map(layer, &by_id[&1]) end)
  end

  defp has_template(_task, onto) when is_binary(onto), do: :ok

  defp has_template(task, _none),
    do:
      {:error,
       Error.new(:sunna_queue_reset_no_template, :sunna_queue_reset_no_template,
         named:
           "task ##{task.number} was opened from no template, so name a template to reset it onto"
       )}

  defp template_read(_onto, layers) when is_list(layers) and layers != [], do: :ok

  defp template_read(onto, _none),
    do:
      {:error,
       Error.new(:sunna_queue_no_such_template, :sunna_queue_reset_template_absent,
         named: "the house has no template named #{onto}"
       )}

  # The first fact that shows the task has started, in the order the
  # rule lists them (sunna#205): an approval, an answer, a filled slot, a
  # finished activity, a taken step, an open question. A question is
  # named by its citation (sunna#197).
  @doc "The first fact that shows a task has started, refused in the reset's words, or :ok (sunna/queue#18)."
  def not_started(acts, questions) do
    checks = [
      {"approved", acts, &(&1.type == "review" and is_binary(&1.approved_pin))},
      {"waived", acts, &is_binary(Map.get(&1, :waived_by))},
      {"answered", questions, &(&1.status == "answered")},
      {"filled", acts, &filled?/1},
      {"done", acts, &(&1.status == "done")},
      {"skipped", acts, &(&1.status == "skipped")},
      {"taken", acts, &taken?/1},
      {"open", questions, &(&1.status == "open")}
    ]

    case Enum.find_value(checks, &first_fact/1) do
      nil ->
        :ok

      {what, one} ->
        fact = fact(what, one)
        id = Map.get(one, :citation) || one.id

        {:error,
         Error.new(:sunna_queue_reset_started, :sunna_queue_reset_started,
           named: fact,
           shown: %{fact: fact, act: id, what: what}
         )}
    end
  end

  defp first_fact({what, list, test}) do
    case Enum.find(list, test) do
      nil -> nil
      one -> {what, one}
    end
  end

  defp fact("filled", act), do: "slot #{act.slot} filled (#{act.id})"
  defp fact(what, %{citation: citation}), do: "question #{citation} #{what}"
  defp fact(what, act), do: "#{act.id} #{what}"

  defp filled?(act),
    do:
      is_binary(act.slot) and is_binary(act.artifact) and
        not String.starts_with?(act.artifact, "slot:")

  # The template's layers as the task's own, numbered on from the task's
  # highest id: an id is never given twice in a task.
  defp numbered(task, layers) do
    with {:ok, numbered} <- Rules.task_layers(task.number, layers) do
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

  defp document_reset(task, acts, questions, reason, c) do
    taken = Enum.filter(acts, &taken?/1)
    open = Enum.filter(questions, &(&1.status == "open"))
    attached = attached(c.documents)
    detached = Enum.uniq(attached ++ for(a <- acts, filled?(a), do: a.artifact))

    touched = %{
      detached: detached,
      cancelled: Enum.map(taken, &%{act_id: &1.id, holder: &1.assignee}),
      closed: Enum.map(open, &%{question: &1.citation, answerer: &1.answerer})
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

  defp taken?(a), do: a.status in ~w(active blocked failed)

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

  # An open question withdrawn by the platform (sunna#197's withdrawn,
  # as dropping or archiving a task does): its lean stands, which the
  # history says, and its answerer is told (`QuestionWakes`).
  defp closed(q, reason, c),
    do: %E.QuestionWithdrawn{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      question: q.citation,
      by: "platform",
      note:
        "Withdrawn by the platform: the document reset of #{Date.to_iso8601(DateTime.to_date(c.at))}#{because(reason)} rebuilt task ##{c.task} as not started."
    }

  defp because(nil), do: ""
  defp because(reason), do: " (#{reason})"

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

  # The task's own layers as not started: every activity
  # held by nobody yet with no decision, every slot empty, each with a new
  # id and its throwback carried to the new ids.
  defp rebuilt(task, acts) do
    by_id = Map.new(acts, &{&1.id, &1})
    k0 = Map.get(task, :next_k) || 1

    ids =
      task.layers
      |> List.flatten()
      |> Enum.with_index(k0)
      |> Map.new(fn {old, k} -> {old, "#{task.number}.#{k}"} end)

    for layer <- task.layers do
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

  # `touched`: what a document reset detached, cancelled and withdrew.
  # The template after is the one the witness named, else the task's
  # own (sunna#205); a document reset names none.
  defp reset(task, acts, kind, layers, version, touched, reason, c) do
    before = Map.get(task, :template)
    template = c.template || before

    %E.TaskReset{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      kind: kind,
      template: template,
      retemplated: template != before,
      template_before: before,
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

  # The cancel is the reset's own notice to its holder; the rebuild is
  # the reset's fold. The old steps' questions stay citable, removed.
  def apply(%{} = s, %E.StepCancelled{}), do: s

  def apply(%{} = s, %E.TaskReset{} = e) do
    task = s.tasks[e.task]
    removed = List.wrap(e.removed)
    cancelled = for c <- List.wrap(e.cancelled), into: MapSet.new(), do: get(c, :act_id)
    when_words = e.at |> DateTime.to_date() |> Date.to_iso8601()
    why = if e.reason, do: " (#{e.reason})", else: ""

    gone = gone(e, removed, cancelled, when_words, why)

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
        template: template_after(task, e),
        template_version: e.version_after,
        resolve_conflicts: resolves_conflicts?(template_after(task, e), e.layers),
        bounces: 0,
        escalation: nil,
        reruns: [],
        held: nil,
        removed: Map.merge(Map.get(task, :removed) || %{}, gone)
      })
      |> then(fn t -> if e.kind == "documents", do: Map.put(t, :waivers, %{}), else: t end)

    s = %{s | tasks: Map.put(s.tasks, e.task, task), acts: acts}
    s = Map.put(s, :questions, removed_questions(s, removed))
    %{s | tasks: Map.update!(s.tasks, e.task, &Map.put(&1, :asking, asking(s)))}
  end

  # The old steps' questions, kept and marked removed (sunna#197).
  defp removed_questions(s, removed) do
    Map.new(Map.get(s, :questions) || %{}, fn {k, q} ->
      {k, if(q.asks in removed, do: %{q | removed: true}, else: q)}
    end)
  end

  defp gone(e, removed, cancelled, when_words, why) do
    for id <- removed, into: %{} do
      words =
        if MapSet.member?(cancelled, id),
          do: "#{id} was cancelled by the document reset of #{when_words}#{why}",
          else: "#{id} was replaced by the #{e.kind} reset of #{when_words}#{why}"

      {id, words}
    end
  end

  # The template a reset leaves the task on: the one named in place of
  # its own (sunna#205), else its own, as every older reset left it.
  defp template_after(_task, %E.TaskReset{retemplated: true, template: template}), do: template
  defp template_after(task, _e), do: Map.get(task, :template)

  defp next_k(layers) do
    layers
    |> List.flatten()
    |> Enum.map(fn id -> id |> String.split(".") |> List.last() |> String.to_integer() end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  defp resetter(_task, %{actor: %{kind: :witness}}), do: :ok

  # A resident resets a task she owns: onto a template on the house queue
  # (sunna/queue#18), or by picking a template at her accept of a task in
  # triage (sunna/backlog#3); another's is refused, naming its owner.
  defp resetter(task, %{actor: %{kind: :resident} = actor} = c) do
    if resident_reset?(task, c), do: owner(task, actor), else: not_witness()
  end

  defp resetter(_task, _c), do: not_witness()

  defp not_witness,
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_reset_not_witness,
         named: "only a witness of the house resets a task"
       )}

  defp resident_reset?(%{triage: %{state: "open"}}, _c), do: true
  defp resident_reset?(_task, %{kind: "template", house: true}), do: true
  defp resident_reset?(_task, _c), do: false

  defp owner(task, actor) do
    if me(actor) == Map.get(task, :owner),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_reset_not_owner,
           named:
             "task ##{task.number} is #{Map.get(task, :owner)}'s, and only its owner or a witness resets it"
         )}
  end
end
