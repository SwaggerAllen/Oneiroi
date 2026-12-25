defmodule Oneiroi.Seshat.Citations.QueueTargets do
  @moduledoc """
  A queue's tasks, steps and questions as citation targets (sunna#223):
  each named by its queue (the house's, or one succession workspace's)
  and its number, and following one reads the queue as its reader
  already may, through the per-task read.

  - **Who may follow.** Whoever may read the task's page: a house's
    members and their coders, a succession's roster alone. Anyone else
    gets the scope's answer (seshat#147, #152), the same whether the
    target exists; inside a queue the reader may read, no such task,
    step or question is an ordinary answer.
  - **A step** shows as its task's page shows it: its task, verb,
    holder, status, artifact and pins, last note, open questions and the
    history lines naming it. **A task** shows its page; **a question**
    its asker, answerer, decision, lean, status and answer.
  - **Gone is said.** A pending step removed by a layer edit resolves as
    removed by it, with who and when (sunna#85); one a reset removed, from
    that reset's inventory, cancelled with its holder or replaced, then
    the step as the reset's record held it at the click (sunna#205,
    #206); a question whose asking step was removed resolves as itself,
    saying so; one a reset withdrew, as withdrawn by the platform at it.
    An archived or dropped task resolves as itself, said so.
  - **An old question alias** (sunna#197) cited as a step resolves to its
    question, saying which, and a write holding it stores the question's
    citation (`opens.respell`).

  Following never acts: it takes, answers and moves nothing, and these
  records carry no pin, so no follow says "changed since".
  """

  alias Oneiroi.Seshat.Citations.Followed
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Sunna

  defp household, do: HouseholdPort.impl()

  @doc """
  Follows a `task`, `step` or `question` citation of a house's
  (`{:house, name}`) or a succession's queue, or a house task's short
  form `T<n>` of the reader's own house (`:own_house`, apsu#92).
  """
  def follow(reader, c, _opts, :own_house) do
    case household().cited_space(reader.actor, :own_house) do
      {:ok, key, name} -> target(key, c, scope(:house, name))
      {:error, _not_member} -> Followed.reason(:no_house)
    end
  end

  def follow(reader, c, _opts, {form, name}) do
    case household().cited_space(reader.actor, {form, name}) do
      {:ok, key} -> target(key, c, scope(form, name))
      {:error, e} -> refused(e, form)
    end
  end

  defp scope(:house, name), do: "house/#{name}"
  defp scope(:succession, name), do: "succession/#{name}"

  # The house's refusals, as the shelf's (seshat#147): an unknown house
  # "no house", another "not yours"; a succession not on the reader's
  # roster a scope she may not learn, a removed one "removed".
  defp refused(%{site: :seshat_household_queue_house_unknown}, _form),
    do: Followed.reason(:no_house)

  defp refused(%{kind: :seshat_household_not_member}, :house), do: Followed.reason(:not_yours)
  defp refused(%{kind: :seshat_workspace_removed}, _form), do: Followed.reason(:workspace_removed)
  defp refused(_e, _form), do: Followed.reason(:unknown_scope)

  # ---- the three kinds ----

  defp target(key, %{kind: "task"} = c, scope) do
    n = String.to_integer(c.ref)

    case Sunna.queue_task(key, n) do
      nil -> Followed.reason(:no_such_task)
      page -> task(key, page, c, scope)
    end
  end

  defp target(key, %{kind: "step"} = c, scope) do
    [t, _k] = String.split(c.ref, ".")
    n = String.to_integer(t)

    case Sunna.queue_task(key, n) do
      nil -> Followed.reason(:no_such_task)
      page -> step(key, page, c.ref, c, scope)
    end
  end

  defp target(key, %{kind: "question"} = c, scope) do
    [t | _] = String.split(c.ref, ".")
    n = String.to_integer(t)

    case Sunna.queue_task(key, n) do
      nil -> Followed.reason(:no_such_task)
      page -> question(key, page, c.ref, c, scope, nil)
    end
  end

  # ---- a task ----

  defp task(key, page, c, scope) do
    t = page.task
    names = names(key)

    notices = Followed.anchor_notices(c) ++ task_notices(page, names)

    steps =
      for layer <- page.layers, a <- layer do
        "  #{a.act_id} #{a.name || a.type} · #{who(names, a.assignee)} · #{a.view || a.status}"
      end

    Followed.ok(
      "task ##{t.number} #{t.title} (#{scope}), #{t.status}",
      Followed.opens(scope, "task", nil, number: t.number),
      notices,
      Enum.join(
        ["Task ##{t.number} #{t.title} · #{t.status}", "Outcome: #{t.outcome}" | steps] ++
          open_questions(page.questions, nil),
        "\n"
      )
    )
  end

  defp archived(page, names) do
    line = Enum.find(Enum.reverse(page.history), &(&1.what == "archived"))

    [at: page.task.archived_at, who: line && who(names, "#{line.actor_kind}:#{line.actor_id}")]
    |> fill_who()
  end

  # ---- a step ----

  defp step(key, page, id, c, scope) do
    case Enum.find(List.flatten(page.layers), &(&1.act_id == id)) do
      nil -> gone(key, page, id, c, scope)
      a -> present(key, page, a, c, scope)
    end
  end

  defp present(key, page, a, c, scope) do
    names = names(key)
    t = page.task

    history = for h <- page.history, h.act_id == a.act_id, do: history_line(h, names)

    lines =
      [
        "Step #{a.act_id} #{verb(a)} of task ##{t.number} #{t.title}",
        "Holder: #{who(names, a.assignee)} · #{state(a)}",
        a.artifact && "Artifact: #{a.artifact}",
        pins(a),
        last_note(page.history, a.act_id)
      ]
      |> Enum.filter(&is_binary/1)

    Followed.ok(
      "step #{a.act_id} #{verb(a)} of task ##{t.number} (#{scope}), #{state(a)}",
      Followed.opens(scope, "step", nil, number: t.number, act: a.act_id),
      Followed.anchor_notices(c) ++ task_notices(page, names),
      Enum.join(lines ++ open_questions(page.questions, a.act_id) ++ history_head(history), "\n")
    )
  end

  defp verb(a), do: a.name || a.type
  defp state(a), do: a.view || a.status

  defp history_line(h, names) do
    outcome = if h.outcome, do: " #{h.outcome}", else: ""
    note = if h.note, do: ": #{first_line(h.note)}", else: ""
    "  #{stamp(h.at)} #{h.what}#{outcome} · #{who(names, "#{h.actor_kind}:#{h.actor_id}")}#{note}"
  end

  defp pins(a) do
    case Enum.reject(
           [a.pin && "pin #{a.pin}", a.approved_pin && "approved at #{a.approved_pin}"],
           &is_nil/1
         ) do
      [] -> nil
      pins -> Enum.join(pins, " · ")
    end
  end

  defp task_notices(%{task: t} = page, names) do
    cond do
      t.archived_at -> [Followed.notice(:task_archived, archived(page, names))]
      t.status == "dropped" -> [Followed.notice(:task_dropped, at: t.completed_at)]
      true -> []
    end
  end

  defp last_note(history, act) do
    case Enum.filter(history, &(&1.act_id == act and is_binary(&1.note))) do
      [] -> nil
      notes -> "Last note: " <> List.last(notes).note
    end
  end

  defp history_head([]), do: []
  defp history_head(lines), do: ["History:" | lines]

  # A step not on the task's page: an old question alias, a reset's
  # removal, a layer edit's, or no such step.
  defp gone(key, page, id, c, scope) do
    case Sunna.queue_question(key, page.task.number, id) do
      %{alias: ^id} = q ->
        question(key, page, q.citation, c, scope, id)

      _not_alias ->
        case removal(key, page, id) do
          nil -> Followed.reason(:no_such_step)
          {notice, content} -> removed(page, id, c, scope, notice, content)
        end
    end
  end

  defp removed(page, id, c, scope, notice, content) do
    Followed.ok(
      "step #{id} of task ##{page.task.number} (#{scope}), removed",
      Followed.opens(scope, "step", nil, number: page.task.number, act: id),
      Followed.anchor_notices(c) ++ [notice],
      content
    )
  end

  # How a step left its task (sunna#223): the newest reset naming it,
  # from its inventory, else the layer edit that removed it; nil when
  # neither did.
  defp removal(key, page, id) do
    names = names(key)

    reset =
      page.resets
      |> Enum.reverse()
      |> Enum.find(fn r ->
        id in List.wrap(r.removed) or Enum.any?(List.wrap(r.cancelled), &(get(&1, :act_id) == id))
      end)

    cond do
      reset -> reset_removal(reset, id, names)
      edit = Sunna.queue_removed_by_edit(key, page.task.number, id) -> edit_removal(edit, names)
      true -> nil
    end
  end

  defp reset_removal(r, id, names) do
    cancelled = Enum.find(List.wrap(r.cancelled), &(get(&1, :act_id) == id))
    notice = Followed.notice(:step_removed_by_reset, reset_facts(r, cancelled, names))

    held =
      case Enum.find(List.wrap(r.record), &(get(&1, :act_id) == id)) do
        nil -> [Followed.notice(:no_before_record).words]
        rec -> ["As it stood at the click:" | held(rec, names)]
      end

    {notice, Enum.join([notice.words, versions(r) | held], "\n")}
  end

  defp reset_facts(r, cancelled, names) do
    fill_who(
      reset: reset_kind(r),
      at: r.at,
      who: r.actor_id && who(names, "#{r.actor_kind}:#{r.actor_id}"),
      how: if(cancelled, do: "cancelled", else: "replaced"),
      holder: cancelled && who(names, get(cancelled, :holder)),
      reason: r.reason
    )
  end

  defp versions(r),
    do:
      "Template #{r.template_before || "none"} v#{r.version_before || "?"} → " <>
        "#{r.template || "none"} v#{r.version_after || "?"}"

  @held [
    name: "Name",
    type: "Verb",
    status: "Status",
    assignee: "Holder",
    decision: "Decision",
    pin: "Approved at",
    slot: "Slot",
    artifact: "Artifact"
  ]

  # The step as the reset's record held it, each field where it holds
  # one and none guessed (sunna#223).
  defp held(rec, names) do
    for {field, label} <- @held,
        v = get(rec, field),
        not is_nil(v),
        do: "#{label}: #{if field == :assignee, do: who(names, v), else: v}"
  end

  defp edit_removal(%{at: at, actor: actor}, names) do
    notice =
      Followed.notice(:step_removed_by_edit, fill_who(at: at, who: actor_name(names, actor)))

    {notice, notice.words}
  end

  defp reset_kind(%{kind: "template"}), do: "template"
  defp reset_kind(_document), do: "document"

  # ---- a question ----

  defp question(key, page, ref, c, scope, alias_of) do
    case Sunna.queue_question(key, page.task.number, ref) do
      nil ->
        Followed.reason(:no_such_question)

      q ->
        names = names(key)
        # An old alias is stored as the question's own citation (sunna#223).
        respell = alias_of && q.citation

        notices =
          Followed.anchor_notices(c) ++
            withdrawn(page, q) ++ asking_removed(key, page, q) ++ task_notices(page, names)

        label =
          (alias_of && "old question alias #{alias_of}, question #{q.citation}") ||
            "question #{q.citation}"

        lines =
          [
            "Question #{q.citation} on step #{q.asks} of task ##{page.task.number} #{page.task.title}",
            "Asked by #{who(names, q.asker)} · to #{who(names, q.answerer)} · #{q.status}",
            "Decision: #{q.decision || "decision not recorded"}",
            "Lean: #{q.lean}",
            q.answer && "Answer: #{q.answer}"
          ]
          |> Enum.filter(&is_binary/1)

        Followed.ok(
          "#{label} of task ##{page.task.number} (#{scope}), #{q.status}",
          Followed.opens(scope, "question", nil,
            number: page.task.number,
            question: q.citation,
            respell: respell
          ),
          notices,
          Enum.join(lines, "\n")
        )
    end
  end

  defp withdrawn(page, q) do
    case Enum.find(Enum.reverse(page.resets), &(q.citation in List.wrap(&1.closed))) do
      nil -> []
      r -> [Followed.notice(:question_withdrawn, reset: reset_kind(r), at: r.at)]
    end
  end

  defp asking_removed(key, page, %{removed: true} = q) do
    line =
      case removal(key, page, q.asks) do
        {notice, _content} -> notice.words
        nil -> "removed"
      end

    [Followed.notice(:asking_step_removed, step: q.asks, line: line)]
  end

  defp asking_removed(_key, _page, _q), do: []

  defp open_questions(questions, act) do
    open =
      for q <- List.wrap(questions), q.status == "open", is_nil(act) or q.asks == act do
        "  #{q.citation} to #{q.answerer}: #{q.decision}"
      end

    if open == [], do: [], else: ["Open questions:" | open]
  end

  # ---- names ----

  defp names(key) do
    for m <- Sunna.queue_members(key), into: %{}, do: {"#{m.kind}:#{m.id}", m.name}
  end

  defp who(_names, nil), do: "nobody"

  defp who(names, "coder:" <> id),
    do: "#{Map.get(names, "resident:" <> id, "a resident")}'s coder"

  defp who(names, holder) when is_binary(holder) do
    case Map.fetch(names, holder) do
      {:ok, name} -> name
      :error -> if String.starts_with?(holder, "platform"), do: "the platform", else: holder
    end
  end

  defp actor_name(names, %{kind: kind, id: id}) when not is_nil(id),
    do: who(names, "#{kind}:#{id}")

  defp actor_name(_names, %{kind: kind}), do: "the #{kind}"
  defp actor_name(_names, _none), do: nil

  defp fill_who(facts) do
    if facts[:who], do: facts, else: Keyword.merge(facts, by: "platform", who: nil)
  end

  defp get(map, key) when is_map(map), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp stamp(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%MZ")
  defp stamp(other), do: to_string(other)

  defp first_line(text), do: text |> String.split("\n", parts: 2) |> hd() |> String.slice(0, 160)
end
