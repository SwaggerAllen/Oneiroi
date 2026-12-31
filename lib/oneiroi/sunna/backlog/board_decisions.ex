defmodule Oneiroi.Sunna.Backlog.BoardDecisions do
  @moduledoc "The household aggregate's label and batch decisions (sunna#229, #232–234)."
  alias Oneiroi.Sunna.Backlog.BatchRule
  alias Oneiroi.Sunna.Backlog.Board
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  def migrate(s, c) do
    deletions =
      for n <- c.finished,
          match?(%{deleted: false}, s.batches[n]),
          do:
            event(%{c | revision: "#{c.revision}/#{n}"}, E.BatchDeleted,
              number: n,
              note: "Previously listed as finished"
            )

    deletions ++ [event(c, E.BatchOrderMigrated, empty: c.empty)]
  end

  @levels "Priority is 1 (Now), 2 (Next), 3 (Soon), 4 (Later) or 5 (Maybe never), or none to clear it"

  def execute(s, %{action: "task_labels", data: a} = c) do
    add = a["add"] || []
    remove = a["remove"] || []

    cond do
      !known?(s, c) ->
        refuse(:task, "Unknown task #{a["task"]}")

      !authorized?(c) ->
        refuse(:holder, labellers(c))

      add ++ remove == [] ->
        refuse(:labels, "Supply add or remove")

      Enum.any?(add, &(&1 in remove)) ->
        refuse(:overlap, "A label cannot be in both add and remove")

      true ->
        assign(s, c, add, remove)
    end
  end

  # A task's one priority (sunna/queue#16): a witness's or any resident's
  # on a live task of the house queue; never a coder's.
  def execute(s, %{action: "task_priority", data: a} = c) do
    ctx = c.context || %{}

    with :ok <- prioritizer(s, a, c, ctx), do: prioritize(a, c, ctx)
  end

  # A resident makes, edits and deletes batches on the house queue
  # (sunna/backlog#5, #8): the service has already held her change to
  # never unscheduling; a deletion only of a batch with no live task.
  def execute(s, %{actor: %{kind: :resident}, action: action, context: %{house: true} = ctx} = c)
      when action in ~w(batch_make batch_edit batch_delete) do
    members = ctx[:members] || []

    cond do
      ctx[:coder] == true ->
        refuse(:witness, "Only a witness such as #{witness(c)} or a resident may #{action}")

      action == "batch_delete" and members != [] ->
        refuse(
          :live_tasks,
          "Batch #{c.data["batch"]} holds live tasks #{Enum.map_join(members, ", ", &"T#{&1}")}; only a witness such as #{witness(c)} deletes a batch that holds work"
        )

      true ->
        decide(s, c)
    end
  end

  def execute(_, %{actor: %{kind: kind}} = c) when kind != :witness,
    do: refuse(:witness, "Only a witness such as #{witness(c)} may #{c.action}")

  def execute(s, c), do: decide(s, c)

  defp decide(s, %{action: "label_" <> _ = action, data: a} = c) do
    name = a["name"]

    cond do
      BatchRule.name(name) != :ok ->
        refuse(:slug, elem(BatchRule.name(name), 1))

      fault = note_fault(a["note"], action) ->
        fault

      s.labels[name] ->
        refuse(:retired, "#{name} is retired")

      unknown_retirement?(action, s.labels[name]) ->
        refuse(:unknown_label, "Unknown label #{name}")

      action == "label_retire" ->
        event(c, E.LabelRetired, name: name, note: a["note"])

      Map.has_key?(s.labels, name) ->
        refuse(:duplicate, "#{name} is already live")

      !meaning?(a["meaning"]) ->
        refuse(:meaning, "Supply a one-line meaning")

      true ->
        event(c, E.LabelDefined, name: name, meaning: a["meaning"], note: a["note"])
    end
  end

  defp decide(s, %{data: a} = c) do
    n = a["batch"]
    b = s.batches[n]

    cond do
      c.action != "batch_make" and not match?(%{deleted: false}, b) ->
        refuse(:batch, "Unknown or deleted batch #{n}")

      a["name"] && !Rules.words?(a["name"], 80) ->
        refuse(:name, "Invalid batch name (limit 80 characters)")

      c.action == "batch_make" ->
        save(s, c, s.next_batch, nil)

      c.action == "batch_edit" ->
        save(s, c, n, b)

      true ->
        batch_action(c.action, c, n)
    end
  end

  defp priority(n) when n in 1..5, do: n
  defp priority(none) when none in [nil, "none"], do: nil
  defp priority(_), do: :invalid

  defp witness(c), do: c.witness || "witness:#{c.id}"

  @doc "The refusal of an act that is the house queue's alone (sunna/queue#20)."
  def house_only(action),
    do:
      {:error,
       Error.new(:sunna_queue_house_only, :sunna_board_house_only,
         check: :house,
         named:
           "#{action} is for the house queue only; a succession workspace's queue is as it was"
       )}

  defp labellers(%{context: %{house: true, coder: false}}),
    do:
      "Only the task owner, an activity holder, a witness, or a resident on a live task may change labels"

  defp labellers(_), do: "Only the task owner, an activity holder or a witness may change labels"

  defp batch_action("batch_open", c, n), do: event(c, E.BatchOpened, number: n)
  defp batch_action("batch_close", c, n), do: event(c, E.BatchClosed, number: n)

  defp batch_action("batch_delete", c, n),
    do:
      note_fault(c.data["note"], "batch_delete") ||
        event(c, E.BatchDeleted, number: n, note: c.data["note"])

  defp batch_action(action, _, _), do: refuse(:action, "Unknown action #{action}")

  defp known?(s, c), do: Map.has_key?(s.tasks, c.data["task"]) and is_binary(c.owner)
  defp authorized?(%{actor: %{kind: :witness}}), do: true

  defp authorized?(c) do
    me = Rules.assignee_of_actor(c.actor)
    ctx = c.context || %{}

    is_binary(me) and
      (me == c.owner or holder?(me, c.holders) or
         (c.actor.kind == :resident and ctx[:house] == true and ctx[:coder] == false and
            ctx[:live] == true))
  end

  # A note left out and a note too long are two checks (sunna#130).
  defp note_fault(note, action) do
    case Rules.words_fault(note, Rules.words()) do
      nil ->
        nil

      :blank ->
        refuse(:note, "Supply note for #{action}")

      {:long, n} ->
        refuse(:note, Rules.too_long_words("The note for #{action}", n, Rules.words()))
    end
  end

  defp unknown_retirement?(action, entry), do: action == "label_retire" and is_nil(entry)
  defp meaning?(text), do: Rules.words?(text, 240) and not String.contains?(text, ["\n", "\r"])

  defp holder?(me, holders),
    do: Enum.any?(holders || [], &(&1 == me or Rules.assignee_coder_of(&1) == me))

  defp assign(s, c, add, remove) do
    error =
      Enum.find_value(add ++ remove, fn l ->
        cond do
          BatchRule.name(l) != :ok -> refuse(:slug, elem(BatchRule.name(l), 1))
          !Map.has_key?(s.labels, l) -> refuse(:unknown_label, "Unknown label #{l}")
          s.labels[l] and l in add -> refuse(:retired, "#{l} is retired")
          true -> nil
        end
      end)

    error || event(c, E.TaskLabelsChanged, task: c.data["task"], add: add, remove: remove)
  end

  defp save(s, c, n, b) do
    a = c.data

    with :ok <- rule(s, b, a["rule"]), :ok <- binding(c, a) do
      first = if a["rule"], do: %{c | revision: "#{c.revision}/batch"}, else: c

      head =
        cond do
          !b ->
            [
              event(first, E.BatchCreated,
                number: n,
                name: a["name"],
                position: a["position"] || "bottom",
                open: a["open"] == true
              )
            ]

          a["name"] ->
            [event(first, E.BatchRenamed, number: n, name: a["name"])]

          true ->
            []
        end

      cond do
        a["rule"] -> head ++ [event(c, E.BatchRuleSaved, number: n, rule: a["rule"])]
        head == [] -> refuse(:edit, "Supply name or rule")
        true -> head
      end
    end
  end

  defp binding(c, %{"rule" => _} = args) do
    case Board.check_preview(c.inputs || %{}, args) do
      :ok -> :ok
      {:invalid, msg} -> refuse(:preview_revision, msg)
    end
  end

  defp binding(_, %{"preview" => _}), do: refuse(:preview_rule, "Supply rule with preview")
  defp binding(_, _), do: :ok

  def placement(s, %{entries: entries, rule_members: members}) when is_list(entries) do
    claimed = for {batch, tasks} <- members || %{}, t <- tasks, into: %{}, do: {t, batch}
    Enum.find_value(entries, :ok, &entry(&1, s.batches, members || %{}, claimed))
  end

  def placement(_, _), do: refuse(:entries, "Supply entries as a list")

  defp entry(e, batches, members, claimed) when is_map(e) do
    n = Rules.get(e, :batch)
    tasks = if n, do: Rules.get(e, :tasks) || [], else: [Rules.get(e, :task)]

    cond do
      n && !match?(%{deleted: false}, batches[n]) ->
        refuse(:unknown_batch, "Unknown or deleted batch #{inspect(n)}")

      !is_list(tasks) ->
        refuse(:tasks, "Supply tasks as a list")

      changed?(batches[n], members[n], tasks) ->
        refuse(:computed_in, "Batch #{n} membership is computed")

      Enum.any?(tasks, &leaves?(claimed[&1], n)) ->
        refuse(:computed_out, "Rule batch membership is computed")

      true ->
        nil
    end
  end

  defp entry(_, _, _, _), do: refuse(:entry, "Invalid backlog entry")

  defp changed?(%{kind: "rule"}, prior, tasks),
    do: is_nil(prior) or Enum.sort(prior) != Enum.sort(tasks)

  defp changed?(_, _, _), do: false
  defp leaves?(from, to), do: from && from != to

  defp rule(_, _, nil), do: :ok
  defp rule(_, %{kind: "hand"}, _), do: refuse(:hand, "Cannot save a rule on a hand batch")

  defp rule(s, b, text) do
    labels = Map.new(s.labels, fn {name, retired} -> {name, %{"retired" => retired}} end)
    prior = if b, do: elem(BatchRule.parse(b.rule), 1)

    with {:ok, tree} <- BatchRule.parse(text),
         :ok <- BatchRule.validate(tree, labels, Map.keys(s.projects), prior) do
      :ok
    else
      {:invalid, msg} -> refuse(:rule, msg)
    end
  end

  defp event(c, type, fields),
    do: struct!(type, [actor: c.actor, at: c.at, id: c.id, revision: c.revision] ++ fields)

  def fold(s, %E.LabelDefined{name: l}), do: put_in(s.labels[l], false)
  def fold(s, %E.LabelRetired{name: l}), do: put_in(s.labels[l], true)

  def fold(s, %type{number: n, name: name}) when type in [E.BatchMade, E.BatchCreated] do
    b = %{name: name, kind: "hand", rule: nil, deleted: false}
    %{s | batches: Map.put(s.batches, n, b), next_batch: n + 1}
  end

  def fold(s, %E.BatchRuleSaved{} = e),
    do: update_in(s.batches[e.number], &%{&1 | kind: "rule", rule: e.rule})

  def fold(s, %E.BatchRenamed{} = e), do: put_in(s.batches[e.number].name, e.name)
  def fold(s, %E.BatchDeleted{} = e), do: put_in(s.batches[e.number].deleted, true)
  def fold(s, %E.BatchOrderMigrated{}), do: %{s | migrated: true}
  def fold(s, _), do: s

  def refuse(check, msg),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_board_refused, check: check, named: msg)}

  defp prioritizer(s, a, c, ctx) do
    cond do
      ctx[:house] != true ->
        house_only("task_priority")

      !Map.has_key?(s.tasks, a["task"]) ->
        refuse(:task, "Unknown task #{a["task"]}")

      c.actor.kind not in [:witness, :resident] or ctx[:coder] == true ->
        refuse(:who, "Only a witness or a resident sets a task's priority")

      true ->
        :ok
    end
  end

  defp prioritize(a, c, ctx) do
    value = priority(a["priority"])

    cond do
      ctx[:live] != true ->
        refuse(
          :live,
          "Task #{a["task"]} is finished, and a finished task's priority is set no more"
        )

      value == :invalid ->
        refuse(:priority, @levels)

      value == ctx[:previous] ->
        []

      true ->
        event(c, E.TaskPriorityChanged,
          task: a["task"],
          priority: value,
          previous: ctx[:previous]
        )
    end
  end
end
