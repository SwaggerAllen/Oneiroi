defmodule Oneiroi.Sunna.Queue.Actions do
  @moduledoc "The shared HTTP and tool arguments, reads and board writes (brain/queue#2)."
  import Ecto.Query
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.Queue.ChangeBoard
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.Plugins
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Queue.Triage
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue.History

  @fields %{
    "labels" => {[], []},
    "label_define" => {~w(name meaning note), []},
    "label_retire" => {~w(name note), []},
    "task_labels" => {~w(task), ~w(add remove)},
    "mark" => {~w(task question), ~w(answerer)},
    "mark_concern" => {~w(task concern), []},
    "mark_answer" => {~w(task answer note), ~w(outcome class)},
    "mark_refer" => {~w(task recommendation note), ~w(outcome)},
    "mark_withdraw" => {~w(task reason), []},
    "batch" => {~w(batch), []},
    "batch_make" => {[], ~w(name rule preview position open)},
    "batch_edit" => {~w(batch), ~w(name rule preview)},
    "batch_open" => {~w(batch), []},
    "batch_close" => {~w(batch), []},
    "batch_delete" => {~w(batch note), []},
    "batch_preview" => {~w(rule), ~w(batch position)},
    "backlog" => {[], ~w(page finished)},
    # Residents' triage, the house queue's alone (sunna/queue#16 to #20,
    # sunna/backlog#5 to #9).
    "task_priority" => {~w(task priority), []},
    "task_list" => {[], ~w(page project owner template label priority batch open started)},
    "batch_place" => {~w(batch tasks), ~w(at after)},
    "batch_unplace" => {~w(tasks), []},
    "backlog_move" => {[], ~w(batch task to before after)},
    "bulk" => {~w(groups), []},
    "restore" => {~w(task), []},
    "task_reset" => {~w(task), ~w(template reason)}
  }
  def run(h, action, args, actor, mark, opts \\ []) do
    args = levels(args)

    with true <- Space.member?(h, actor),
         :ok <- validate(action, args) do
      handle(h, action, args, actor, mark, opts)
    else
      false -> {:error, Error.new(:sunna_queue_not_a_member, :sunna_actions_member)}
      error -> error
    end
  end

  defp validate(action, args) do
    case @fields[action] do
      nil ->
        refuse(:action, "Unknown action #{inspect(action)}")

      {required, optional} ->
        unknown = Map.keys(args) -- (required ++ optional)
        missing = required -- Map.keys(args)

        cond do
          unknown != [] ->
            refuse(:unexpected, "Unexpected argument #{hd(unknown)} for #{action}")

          missing != [] ->
            refuse(:missing, "Supply #{hd(missing)} for #{action}")

          true ->
            check_values(args, action)
        end
    end
  end

  defp check_values(%{"name" => name} = args, "label_" <> _ = action) do
    case Backlog.batch_rule_name(name) do
      :ok -> check_values(Map.delete(args, "name"), action)
      {:invalid, text} -> refuse(:slug, "Invalid name. " <> text)
    end
  end

  defp check_values(%{"after" => a} = args, "backlog_move" = action) do
    if ref?(a), do: check_values(Map.delete(args, "after"), action), else: bad("after", action)
  end

  defp check_values(%{"before" => b} = args, "backlog_move" = action) do
    if ref?(b), do: check_values(Map.delete(args, "before"), action), else: bad("before", action)
  end

  defp check_values(%{"batch" => "none"} = args, "task_list" = action),
    do: check_values(Map.delete(args, "batch"), action)

  defp check_values(%{"groups" => g} = args, "bulk" = action) do
    if is_list(g),
      do: check_values(Map.delete(args, "groups"), action),
      else: bad("groups", action)
  end

  defp check_values(%{"label" => l} = args, "task_list" = action) do
    if is_binary(l) or (is_list(l) and Enum.all?(l, &is_binary/1)),
      do: check_values(Map.delete(args, "label"), action),
      else: bad("label", action)
  end

  defp check_values(%{"template" => t} = args, "task_reset" = action) when is_nil(t),
    do: check_values(Map.delete(args, "template"), action)

  defp check_values(args, action) do
    Enum.find_value(args, :ok, fn {k, v} ->
      unless valid?(k, v), do: bad(k, v, action)
    end)
  end

  # A priority given as text ("2", from a tool's string), a batch
  # filter's number, and a bulk group's batch and after, read as the
  # numbers they name.
  defp levels(args) do
    args
    |> level("priority")
    |> level("batch")
    |> Map.update("groups", nil, fn
      groups when is_list(groups) ->
        Enum.map(groups, &if(is_map(&1), do: numbers(&1), else: &1))

      other ->
        other
    end)
    |> then(&if(Map.has_key?(args, "groups"), do: &1, else: Map.delete(&1, "groups")))
  end

  defp numbers(group), do: group |> level("priority") |> level("batch") |> level("after")

  defp level(%{} = map, key) do
    case map do
      %{^key => v} when is_binary(v) ->
        case Integer.parse(v) do
          {n, ""} -> Map.put(map, key, n)
          _ -> map
        end

      _ ->
        map
    end
  end

  # The arguments with values of their own, never free text.
  @not_words [
    "batch",
    "page",
    "task",
    "after",
    "priority",
    "tasks",
    "at",
    "to",
    "started",
    "open",
    "finished",
    "add",
    "remove",
    "position"
  ]

  defp bad("priority", action),
    do:
      refuse(
        :priority,
        "Invalid priority for #{action}: Priority is 1 (Now), 2 (Next), 3 (Soon), 4 (Later) or 5 (Maybe never), or none to clear it"
      )

  defp bad(k, action), do: refuse(:argument, "Invalid #{k} for #{action}")

  # Text too long is refused saying its length and the bound, apart from
  # text that is missing or malformed (sunna#130).
  defp bad("meaning", v, action) when is_binary(v), do: long_or_bad("meaning", v, 240, action)

  defp bad(k, v, action) when is_binary(v) and k not in @not_words,
    do: long_or_bad(k, v, Rules.words(), action)

  defp bad(k, _v, action), do: bad(k, action)

  defp long_or_bad(k, v, max, action) do
    case Rules.words_fault(v, max) do
      {:long, n} -> refuse(:argument, Rules.too_long_words("#{k} for #{action}", n, max))
      _other -> bad(k, action)
    end
  end

  defp ref?(%{"batch" => n} = r) when map_size(r) == 1, do: is_integer(n) and n > 0
  defp ref?(%{"task" => n} = r) when map_size(r) == 1, do: is_integer(n) and n > 0
  defp ref?(_), do: false

  defp valid?(k, v) when k in ["batch", "page", "task", "after"], do: is_integer(v) and v > 0
  defp valid?("priority", v), do: v in 1..5 or v == "none"

  defp valid?("tasks", v),
    do: is_list(v) and v != [] and Enum.all?(v, &(is_integer(&1) and &1 > 0))

  defp valid?(k, v) when k in ["at", "to"], do: v in ["top", "bottom"]
  defp valid?("started", v), do: is_boolean(v)
  defp valid?(k, v) when k in ["open", "finished"], do: is_boolean(v)
  defp valid?(k, v) when k in ["add", "remove"], do: is_list(v) and Enum.all?(v, &is_binary/1)
  defp valid?("position", v), do: v in ["top", "bottom"]

  defp valid?("meaning", v),
    do: Rules.words?(v, 240) and not String.contains?(v, ["\n", "\r"])

  defp valid?(_, v), do: Rules.words?(v, Rules.words())

  defp handle(h, "mark" <> _ = action, args, actor, mark, _opts),
    do: mark.(h, action, args, actor)

  defp handle(h, action, args, actor, _mark, opts) do
    ctx = Triage.context(h, opts)

    cond do
      action in Triage.house_acts() and not ctx.house ->
        Backlog.board_decisions_house_only(action)

      action in Triage.house_acts() and ctx.coder ->
        coder_refused(action)

      true ->
        route(h, action, args, actor, ctx, opts)
    end
  end

  defp route(h, action, args, actor, ctx, opts) do
    cond do
      action in ~w(labels batch backlog batch_preview task_list) ->
        read(h, action, args)

      action in ~w(task_priority bulk restore task_reset) ->
        triage(h, action, args, actor, ctx, opts[:acts])

      action in ~w(batch_place batch_unplace backlog_move) ->
        Triage.move(h, action, args, actor, ctx)

      action in ~w(batch_open batch_close) and actor.kind == :resident and ctx.house ->
        Triage.move(h, action, args, actor, ctx)

      true ->
        Moves.locked(h, fn -> write(h, action, args, actor, ctx) end)
    end
  end

  defp read(h, "labels", _args), do: {:ok, Backlog.board_labels(State.get(h))}
  defp read(h, "batch", args), do: batch(load(h), args["batch"])
  defp read(h, "backlog", args), do: page(load(h), args)
  defp read(h, "batch_preview", args), do: preview(load(h), args, h)
  defp read(h, "task_list", args), do: Triage.list(h, args)

  defp triage(h, "task_priority", args, actor, ctx, _acts),
    do: Triage.priority(h, args, actor, ctx)

  defp triage(h, "bulk", args, actor, ctx, acts),
    do: Triage.bulk(h, args, actor, ctx, bulk_acts(h, actor, ctx, acts))

  defp triage(h, "restore", args, actor, ctx, acts),
    do: restore(h, args["task"], actor, ctx, acts)

  defp triage(_h, "task_reset", args, actor, ctx, acts), do: reset(args, actor, ctx, acts)

  # A board write as before, a resident's held to never unscheduling
  # first (sunna/backlog#5), and told what the decision needs.
  defp write(h, action, args, actor, ctx) do
    with :ok <- Triage.guard(h, action, args, actor, ctx) do
      context = Map.merge(ctx, Triage.extra(h, action, args))
      save(write_inputs(h, args), args, action, h, actor, context)
    end
  end

  # The coder is offered none of the triage acts (brain/queue#2,
  # sunna/backlog#9); its backlog read stands.
  defp coder_refused("task_list"),
    do:
      refuse(
        :coder,
        "A coder is not offered the triage list; read the backlog with backlog, which it has"
      )

  defp coder_refused(action),
    do: refuse(:coder, "A coder is not offered #{action}: triage is the resident's own")

  defp bulk_acts(h, actor, ctx, acts) do
    Map.merge(acts, %{
      labels: fn args ->
        route(h, "task_labels", args, actor, ctx, [])
      end
    })
  end

  defp reset(args, actor, ctx, acts) do
    n = args["task"]
    edited = acts.edited.(n)

    case acts.reset.(n, args["template"], ctx, actor) do
      :ok -> {:ok, Map.merge(%{ok: true, task: n}, Triage.edited_words(edited))}
      other -> other
    end
  end

  # A restore (sunna/queue#19): its inputs read at the click under the
  # household lock, its loop check, then the task's own decision.
  defp restore(h, n, actor, ctx, acts) do
    Moves.locked(h, fn ->
      inputs = Triage.restore_inputs(h, n)

      command = %C.RestoreTask{
        actor: actor,
        at: Clock.now(),
        id: h,
        task: n,
        house: ctx.house,
        waits: inputs.waits,
        withdrawn: inputs.withdrawn,
        released: inputs.released,
        enabled: Plugins.enabled_units(h)
      }

      with :ok <- Triage.restore_loop(h, n, inputs.waits),
           :ok <- Triage.restore_guard(h, n, actor),
           {:ok, events} <- acts.restore.(command) do
        {:ok, restored(n, Enum.find(events, &match?(%E.TaskRestored{}, &1)))}
      end
    end)
  end

  defp restored(n, nil), do: %{ok: true, task: n}

  defp restored(n, e),
    do: %{
      ok: true,
      task: n,
      released: e.released,
      waits_stand: e.stood,
      waits_cleared: e.cleared,
      waits_moved: e.moved || [],
      into: e.into
    }

  defp write_inputs(h, %{"rule" => _}),
    do: Scope.platform(fn -> Backlog.board_load(Repo, h, :live) end)

  defp write_inputs(h, _), do: %{revision: State.get(h).backlog_revision}

  defp load(h), do: Scope.platform(fn -> Backlog.board_load(Repo, h) |> Map.put(:id, h) end)

  defp history(h, n) do
    query =
      from(l in History,
        where: l.household_id == ^h and is_nil(l.task),
        order_by: l.id,
        select: map(l, [:what, :batch, :details, :note, :actor_kind, :actor_id, :at])
      )

    query =
      if n,
        do: from(l in query, where: l.batch == ^n),
        else: from(l in query, where: is_nil(l.batch) or l.what == "batch deleted")

    Scope.platform(fn -> Repo.all(query) end)
  end

  defp batch(b, n) do
    row = Enum.find(b.batches, &(&1.number == n))

    if row do
      {rank, entry} = entry(b, row)
      tasks = Map.new(b.tasks, &{&1.number, Backlog.board_summary(&1)})

      {:ok,
       Map.merge(entry, %{
         rank: rank,
         deleted: row.deleted,
         history: history(b.id, n),
         tasks: row.deleted["members"] || Enum.map(entry.tasks, &tasks[&1]),
         finished: Enum.filter(Backlog.board_finished(b), &(&1.batch == n))
       })}
    else
      refuse(:batch, "Unknown batch #{n}")
    end
  end

  defp entry(_, %{deleted: d} = row) when is_map(d) do
    {d["rank"],
     %{
       number: row.number,
       name: row.name,
       rule: row.rule,
       saved_at: row.saved_at,
       saved_by: row.saved_by,
       batch_kind: if(row.rule, do: "rule", else: "hand"),
       tasks: d["tasks"],
       open: d["open"]
     }}
  end

  defp entry(b, row) do
    rows = Backlog.board_entries(b)
    i = Enum.find_index(rows, &(&1.kind == "batch" and &1.number == row.number))
    {i + 1, Enum.at(rows, i)}
  end

  defp page(b, a) do
    page = a["page"] || 1
    rows = if a["finished"], do: Backlog.board_finished(b), else: Backlog.board_entries(b)
    tasks = Map.new(b.tasks, &{&1.number, Backlog.board_summary(&1)})

    next =
      if length(rows) > page * 20,
        do: %{action: "backlog", page: page + 1, finished: a["finished"] || false}

    {:ok,
     %{
       page: page,
       history: history(b.id, nil) |> Enum.reverse() |> Enum.slice((page - 1) * 20, 20),
       next: next,
       last: is_nil(next),
       entries: rows |> Enum.slice((page - 1) * 20, 20) |> Enum.map(&brief(&1, tasks))
     }}
  end

  defp brief(%{tasks: ns} = r, tasks),
    do: %{r | tasks: Enum.map(Enum.take(ns, 3), &tasks[&1])} |> Map.put(:count, length(ns))

  defp brief(row, tasks), do: Map.merge(tasks[row.number], row)

  defp preview(b, a, h) do
    case Backlog.board_preview(b, a, Enum.map(Reads.projects(h), & &1.slug)) do
      {:invalid, msg} -> refuse(:rule, msg)
      ok -> ok
    end
  end

  defp save(board, args, action, h, actor, context) do
    page = if action == "task_labels", do: Reads.task(h, args["task"])
    witness = Enum.find(Space.members(h), &(to_string(&1.kind) == "witness"))

    command = %ChangeBoard{
      id: h,
      actor: actor,
      at: Clock.now(),
      data: args,
      action: action,
      revision: Ecto.UUID.generate(),
      expected_revision: board.revision,
      inputs: if(args["rule"], do: Backlog.board_revisions(board)),
      owner: page && page.task.owner,
      holders: page && Enum.map(List.flatten(page.layers), & &1.assignee),
      witness: witness && "#{witness.name} (witness:#{witness.id})",
      context: context
    }

    with {:ok, [e | _]} <- Commands.queue_dispatch(command),
         do: {:ok, %{ok: true, batch: Map.get(e, :number)}}
  end

  def arrangement(h) do
    read = arrangement_read(h)
    {read.revision, read.members}
  end

  @doc """
  The backlog as it stands, live (sunna/backlog#14): its revision, its
  entries as the backlog read gives them, and each rule batch's stored
  members. Stored, never re-derived: a member moves only when an input
  of the rules does, and its own write recomputes it then.
  """
  def arrangement_read(h) do
    board = Scope.platform(fn -> Backlog.board_load(Repo, h, :live) end)

    members =
      for %{batch_kind: "rule"} = row <- board.rows, into: %{}, do: {row.number, row.tasks}

    %{revision: board.revision, members: members, entries: Backlog.board_entries(board)}
  end

  defp refuse(check, msg), do: Backlog.board_decisions_refuse(check, msg)
end
