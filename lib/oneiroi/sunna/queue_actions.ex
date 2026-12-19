defmodule Oneiroi.Sunna.QueueActions do
  @moduledoc "The shared HTTP and tool arguments, reads and board writes (brain#219)."
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.BatchRule
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue.BoardChanged
  alias Oneiroi.Sunna.QueueBoard
  alias Oneiroi.Sunna.QueueCommands.ChangeBoard
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRouter
  alias Oneiroi.Sunna.QueueRules
  alias Oneiroi.Sunna.QueueSpace
  alias Oneiroi.Sunna.QueueStore.State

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
    "backlog" => {[], ~w(page finished)}
  }
  def run(h, action, args, actor, mark) do
    with true <- QueueSpace.member?(h, actor),
         :ok <- validate(action, args) do
      handle(h, action, args, actor, mark)
    else
      false -> {:error, Error.new(:sunna_queue_not_a_member, :sunna_actions_member)}
      error -> error
    end
  end

  defp validate(action, args) do
    case @fields[action] do
      nil ->
        refuse("Unknown action #{inspect(action)}")

      {required, optional} ->
        unknown = Map.keys(args) -- (required ++ optional)
        missing = required -- Map.keys(args)

        cond do
          unknown != [] ->
            refuse("Unexpected argument #{hd(unknown)} for #{action}")

          missing != [] ->
            refuse("Supply #{hd(missing)} for #{action}")

          true ->
            check_values(args, action)
        end
    end
  end

  defp check_values(%{"name" => name} = args, "label_" <> _ = action) do
    case BatchRule.name(name) do
      :ok -> check_values(Map.delete(args, "name"), action)
      {:invalid, text} -> refuse("Invalid name. " <> text)
    end
  end

  defp check_values(args, action) do
    Enum.find_value(args, :ok, fn {k, v} ->
      unless valid?(k, v), do: refuse("Invalid #{k} for #{action}")
    end)
  end

  defp valid?(k, v) when k in ["batch", "page", "task"], do: is_integer(v) and v > 0
  defp valid?(k, v) when k in ["open", "finished"], do: is_boolean(v)
  defp valid?(k, v) when k in ["add", "remove"], do: is_list(v) and Enum.all?(v, &is_binary/1)
  defp valid?("position", v), do: v in ["top", "bottom"]

  defp valid?("meaning", v),
    do: QueueRules.words?(v, 240) and not String.contains?(v, ["\n", "\r"])

  defp valid?(_, v), do: QueueRules.words?(v, QueueRules.words())

  defp handle(h, "mark" <> _ = action, args, actor, mark), do: mark.(h, action, args, actor)

  defp handle(h, action, args, actor, _) do
    board = load(h)

    case action do
      "labels" -> {:ok, board.labels}
      "batch" -> batch(board, args["batch"])
      "backlog" -> page(board, args)
      "batch_preview" -> preview(board, args, h)
      "task_labels" -> labels(board, args, h, actor)
      _ when actor.kind != :witness -> refuse("Only a witness may #{action}")
      "label_" <> _ -> define(board, args, action, h, actor)
      _ -> save(board, args, action, h, actor)
    end
  end

  defp load(h), do: Scope.platform(fn -> consistent(h) end)

  defp consistent(h) do
    board = QueueBoard.load(Repo, h)
    state = Repo.get(State, h) || %State{}

    if board.revision == state.backlog_revision and board.epoch == state.membership_epoch,
      do: board,
      else: consistent(h)
  end

  defp batch(b, n) do
    row = Enum.find(b.batches, &(&1.number == n))

    if row do
      {rank, entry} = entry(b, row)
      tasks = Map.new(b.tasks, &{&1.number, QueueBoard.summary(&1)})

      {:ok,
       Map.merge(entry, %{
         rank: rank,
         deleted: row.deleted,
         tasks: row.deleted["members"] || Enum.map(entry.tasks, &tasks[&1]),
         finished: Enum.filter(QueueBoard.finished(b), &(&1.batch == n))
       })}
    else
      refuse("Unknown batch #{n}")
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
    rows = QueueBoard.entries(b)
    i = Enum.find_index(rows, &(&1.kind == "batch" and &1.number == row.number))
    {i + 1, Enum.at(rows, i)}
  end

  defp page(b, a) do
    page = a["page"] || 1
    rows = if a["finished"], do: QueueBoard.finished(b), else: QueueBoard.entries(b)
    tasks = Map.new(b.tasks, &{&1.number, QueueBoard.summary(&1)})

    next =
      if length(rows) > page * 20,
        do: %{action: "backlog", page: page + 1, finished: a["finished"] || false}

    {:ok,
     %{
       page: page,
       next: next,
       last: is_nil(next),
       entries: rows |> Enum.slice((page - 1) * 20, 20) |> Enum.map(&brief(&1, tasks))
     }}
  end

  defp brief(%{tasks: ns} = r, tasks),
    do: %{r | tasks: Enum.map(Enum.take(ns, 3), &tasks[&1])} |> Map.put(:count, length(ns))

  defp brief(row, tasks), do: Map.merge(tasks[row.number], row)

  defp preview(b, a, h) do
    case QueueBoard.preview(b, a, Enum.map(QueueReads.projects(h), & &1.slug)) do
      {:invalid, msg} -> refuse(msg)
      ok -> ok
    end
  end

  defp empty_edit?(action, a), do: action == "batch_edit" and !a["name"] and !a["rule"]
  defp long_name?(name), do: name && String.length(name) > 80

  defp unbound?(a), do: a["preview"] && !a["rule"]
  defp cause("batch_delete", n), do: "batch #{n} deleted"
  defp cause(action, n), do: "batch #{n} #{action}"

  defp save(b, a, action, h, actor) do
    n = a["batch"]
    row = Enum.find(b.rows, &(&1.kind == "batch" and &1.number == n))

    cond do
      n && !row -> refuse("Unknown or deleted batch #{n}")
      unbound?(a) -> refuse("Supply rule with preview")
      empty_edit?(action, a) -> refuse("Supply name or rule")
      long_name?(a["name"]) -> refuse("Batch name exceeds 80 characters")
      a["rule"] -> with {:ok, p} <- preview(b, a, h), do: bind(b, a, action, h, actor, p)
      true -> write(b, a, action, h, actor, cause(action, n))
    end
  end

  defp bind(b, a, action, h, actor, p) do
    if a["preview"] == p.preview,
      do: write(b, a, action, h, actor, "rule #{a["rule"]} saved"),
      else: refuse("Stale or missing preview. Preview again: #{Jason.encode!(p)}")
  end

  defp define(b, a, action, h, actor) do
    name = a["name"]
    existing = b.labels[name]

    cond do
      existing && existing["retired"] -> refuse("#{name} is retired")
      existing && action == "label_define" -> refuse("#{name} is already live")
      !existing and action == "label_retire" -> refuse("Unknown label #{name}")
      true -> write(b, a, action, h, actor, a["note"])
    end
  end

  defp labels(b, a, h, actor) do
    add = a["add"] || []
    remove = a["remove"] || []
    task = QueueReads.task(h, a["task"])

    cond do
      !task ->
        refuse("Unknown task #{a["task"]}")

      !allowed?(task, actor) ->
        refuse("Only the task owner, an activity holder or a witness may change labels")

      add ++ remove == [] ->
        refuse("Supply add or remove")

      Enum.any?(add, &(&1 in remove)) ->
        refuse("A label cannot be in both add and remove")

      true ->
        assign(b, a, h, actor, add, remove)
    end
  end

  defp allowed?(page, actor) do
    me = Assignee.of_actor(actor)

    actor.kind == :witness or page.task.owner == me or
      Enum.any?(
        List.flatten(page.layers),
        &(&1.assignee == me or Assignee.coder_of(&1.assignee) == me)
      )
  end

  defp assign(b, a, h, actor, add, remove) do
    errors =
      Enum.find_value(add ++ remove, fn l ->
        cond do
          BatchRule.name(l) != :ok -> elem(BatchRule.name(l), 1)
          !b.labels[l] -> "Unknown label #{l}"
          b.labels[l]["retired"] and l in add -> "#{l} is retired"
          true -> nil
        end
      end)

    cause =
      Enum.map_join(add ++ remove, ", ", fn l ->
        "label #{l} #{if l in add, do: "added", else: "removed"}"
      end)

    if errors,
      do: refuse(errors),
      else:
        write(
          b,
          Map.merge(a, %{"add" => add, "remove" => remove}),
          "task_labels",
          h,
          actor,
          cause
        )
  end

  defp write(board, data, action, h, actor, cause) do
    c = %ChangeBoard{
      id: h,
      actor: actor,
      at: Clock.now(),
      data: data,
      action: action,
      cause: cause,
      revision: Ecto.UUID.generate(),
      expected_revision: board.revision,
      allowed: action == "task_labels"
    }

    with {:ok, [%BoardChanged{} = e]} <- QueueRouter.dispatch_sited(c),
         do: {:ok, %{ok: true, batch: e.number}}
  end

  def arrangement(h, entries) when is_list(entries) do
    b = load(h)
    rows = Map.new(for %{kind: "batch"} = row <- b.rows, do: {row.number, row})
    claimed = Map.new(for %{batch_kind: "rule"} = r <- b.rows, n <- r.tasks, do: {n, r.number})
    batches = for e <- entries, is_map(e), n = QueueRules.get(e, :batch), do: n

    if Enum.uniq(batches) == batches,
      do: Enum.find_value(entries, :ok, &placement(&1, rows, claimed)),
      else: refuse("Duplicate batch in entries")
  end

  def arrangement(_, _), do: refuse("Supply entries as a list")

  defp placement(e, rows, claimed) when is_map(e) do
    n = QueueRules.get(e, :batch)
    tasks = if n, do: QueueRules.get(e, :tasks) || [], else: [QueueRules.get(e, :task)]

    cond do
      n && !rows[n] ->
        refuse("Unknown or deleted batch #{inspect(n)}")

      !is_list(tasks) ->
        refuse("Supply tasks as a list")

      changed_members?(rows[n], tasks) ->
        refuse("Batch #{n} membership is computed")

      Enum.any?(tasks, &leaves_rule?(claimed[&1], n)) ->
        refuse("Rule batch membership is computed")

      true ->
        nil
    end
  end

  defp placement(_, _, _), do: refuse("Invalid backlog entry")

  defp changed_members?(%{rule: rule, tasks: prior}, tasks) when is_binary(rule),
    do: Enum.sort(tasks) != Enum.sort(prior)

  defp changed_members?(_, _), do: false
  defp leaves_rule?(from, to), do: from && from != to

  defp refuse(msg),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_board_refused, named: msg)}
end
