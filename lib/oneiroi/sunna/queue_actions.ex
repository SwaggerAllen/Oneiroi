defmodule Oneiroi.Sunna.QueueActions do
  @moduledoc "The shared HTTP and tool arguments, reads and board writes (brain#219)."
  import Ecto.Query
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.BatchRule
  alias Oneiroi.Sunna.BoardDecisions
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.QueueBoard
  alias Oneiroi.Sunna.QueueCommands.ChangeBoard
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRouter
  alias Oneiroi.Sunna.QueueRules
  alias Oneiroi.Sunna.QueueSpace
  alias Oneiroi.Sunna.QueueState
  alias Oneiroi.Sunna.QueueStore.History
  alias Oneiroi.Sunna.TaskMoves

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
    case BatchRule.name(name) do
      :ok -> check_values(Map.delete(args, "name"), action)
      {:invalid, text} -> refuse(:slug, "Invalid name. " <> text)
    end
  end

  defp check_values(args, action) do
    Enum.find_value(args, :ok, fn {k, v} ->
      unless valid?(k, v), do: refuse(:argument, "Invalid #{k} for #{action}")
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
    case action do
      "labels" -> {:ok, QueueBoard.labels(QueueState.get(h))}
      "batch" -> batch(load(h), args["batch"])
      "backlog" -> page(load(h), args)
      "batch_preview" -> preview(load(h), args, h)
      _ -> TaskMoves.locked(h, fn -> save(write_inputs(h, args), args, action, h, actor) end)
    end
  end

  defp write_inputs(h, %{"rule" => _}),
    do: Scope.platform(fn -> QueueBoard.load(Repo, h, :live) end)

  defp write_inputs(h, _), do: %{revision: QueueState.get(h).backlog_revision}

  defp load(h), do: Scope.platform(fn -> QueueBoard.load(Repo, h) |> Map.put(:id, h) end)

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
      tasks = Map.new(b.tasks, &{&1.number, QueueBoard.summary(&1)})

      {:ok,
       Map.merge(entry, %{
         rank: rank,
         deleted: row.deleted,
         history: history(b.id, n),
         tasks: row.deleted["members"] || Enum.map(entry.tasks, &tasks[&1]),
         finished: Enum.filter(QueueBoard.finished(b), &(&1.batch == n))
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
    case QueueBoard.preview(b, a, Enum.map(QueueReads.projects(h), & &1.slug)) do
      {:invalid, msg} -> refuse(:rule, msg)
      ok -> ok
    end
  end

  defp save(board, args, action, h, actor) do
    page = if action == "task_labels", do: QueueReads.task(h, args["task"])
    witness = Enum.find(QueueSpace.members(h), &(to_string(&1.kind) == "witness"))

    command = %ChangeBoard{
      id: h,
      actor: actor,
      at: Clock.now(),
      data: args,
      action: action,
      revision: Ecto.UUID.generate(),
      expected_revision: board.revision,
      inputs: if(args["rule"], do: QueueBoard.revisions(board)),
      owner: page && page.task.owner,
      holders: page && Enum.map(List.flatten(page.layers), & &1.assignee),
      witness: witness && "#{witness.name} (witness:#{witness.id})"
    }

    with {:ok, [e | _]} <- QueueRouter.dispatch_sited(command),
         do: {:ok, %{ok: true, batch: Map.get(e, :number)}}
  end

  def arrangement(h) do
    board = Scope.platform(fn -> QueueBoard.load(Repo, h, :live) end)

    members =
      for %{batch_kind: "rule"} = row <- board.rows, into: %{}, do: {row.number, row.tasks}

    {board.revision, members}
  end

  defp refuse(check, msg), do: BoardDecisions.refuse(check, msg)
end
