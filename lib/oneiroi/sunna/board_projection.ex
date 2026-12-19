defmodule Oneiroi.Sunna.BoardProjection do
  @moduledoc "Apply a board change and record every change of membership in the same projection transaction."
  import Ecto.Query
  alias Ecto.Multi
  alias Oneiroi.Sunna.QueueBoard
  alias Oneiroi.Sunna.QueueStore, as: S

  def change(multi, e) do
    Multi.run(multi, :board, fn repo, _ ->
      board = QueueBoard.load(repo, e.id)
      write(repo, board, e.action, Jason.decode!(Jason.encode!(e.data)), e)
      recompute(repo, e, e.cause, board)
      {:ok, :changed}
    end)
  end

  def before_arrangement(multi, h) do
    Multi.run(multi, :before_order, fn repo, _ -> {:ok, QueueBoard.load(repo, h)} end)
  end

  def advance(multi, h) do
    Multi.run(multi, :epoch, fn repo, _ -> {:ok, bump(repo, h)} end)
  end

  defp bump(repo, h),
    do:
      repo.update_all(from(s in S.State, where: s.household_id == ^h), inc: [membership_epoch: 1])

  def refresh(multi, e, cause) do
    Multi.run(multi, :claims, fn repo, changes ->
      recompute(repo, e, cause, changes[:before_order])
      {:ok, :updated}
    end)
  end

  defp write(repo, board, action, d, e) when action in ["label_define", "label_retire"] do
    item = Map.merge(board.labels[d["name"]] || %{}, Map.take(d, ["meaning", "note"]))
    item = Map.merge(item, %{"retired" => action == "label_retire", "by" => who(e), "at" => e.at})

    repo.update_all(from(s in S.State, where: s.household_id == ^e.id),
      set: [label_set: Map.put(board.labels, d["name"], item)]
    )
  end

  defp write(repo, board, "task_labels", d, e) do
    task = Enum.find(board.tasks, &(&1.number == d["task"]))
    labels = (task.labels ++ d["add"]) |> Enum.uniq() |> Enum.reject(&(&1 in d["remove"]))
    update_task(repo, e.id, task.number, labels: labels)
    for l <- labels -- task.labels, do: history(repo, e, task.number, "label #{l} added", nil)
    for l <- task.labels -- labels, do: history(repo, e, task.number, "label #{l} removed", nil)
  end

  defp write(repo, board, "batch_make", d, e) do
    repo.insert!(%S.Batch{
      household_id: e.id,
      number: e.number,
      name: d["name"],
      made_at: e.at,
      open: d["open"] == true
    })

    save(repo, e, d)

    List.insert_at(board.rows, if(d["position"] == "top", do: 0, else: -1), %{
      kind: "batch",
      number: e.number
    })
    |> rank(repo, e.id)
  end

  defp write(repo, _, "batch_edit", d, e), do: save(repo, e, d)

  defp write(repo, board, "batch_delete", d, e) do
    i = Enum.find_index(board.rows, &(&1.kind == "batch" and &1.number == e.number))
    row = Enum.at(QueueBoard.entries(board), i)

    tasks = Map.new(board.live, &{&1.number, QueueBoard.summary(&1)})

    deleted = %{
      by: who(e),
      at: e.at,
      note: d["note"],
      rank: i + 1,
      tasks: row.tasks,
      members: Enum.map(row.tasks, &tasks[&1]),
      open: row.open
    }

    update_batch(repo, e.id, e.number, deleted: deleted)

    loose =
      for n <- row.tasks do
        update_task(repo, e.id, n, batch: nil, batch_rule: nil, open: row.open)
        history(repo, e, n, "left batch #{e.number}", e.cause)
        %{kind: "task", number: n}
      end

    {before_rows, [_ | after_rows]} = Enum.split(board.rows, i)
    rank(before_rows ++ loose ++ after_rows, repo, e.id)
  end

  defp write(repo, _, action, _, e) when action in ["batch_open", "batch_close"],
    do: update_batch(repo, e.id, e.number, open: action == "batch_open")

  defp save(repo, e, d) do
    if d["rule"],
      do: update_batch(repo, e.id, e.number, rule: d["rule"], saved_at: e.at, saved_by: who(e))

    if Map.has_key?(d, "name"), do: update_batch(repo, e.id, e.number, name: d["name"])
  end

  defp rank(rows, repo, h) do
    for {r, i} <- Enum.with_index(rows), Map.get(r, :rank) != i do
      if r.kind == "batch",
        do: update_batch(repo, h, r.number, rank: i),
        else: update_task(repo, h, r.number, rank: i)
    end
  end

  defp recompute(repo, e, cause, before) do
    board = QueueBoard.load(repo, e.id)
    if before && QueueBoard.inputs(before) != QueueBoard.inputs(board), do: bump(repo, e.id)
    if cause == "backlog rearranged", do: record_placements(repo, e, before, board)
    claims = QueueBoard.claims(board)

    ends =
      Enum.reduce(board.live, %{}, fn t, acc ->
        Map.update(acc, {"batch", t.batch}, (t.rank || 0) + 1, &max(&1, (t.rank || 0) + 1))
      end)

    Enum.reduce(board.live, ends, fn t, counts ->
      {n, rule} = claims[t.number]
      move(repo, e, t, n, rule, counts, cause)
    end)
  end

  defp record_placements(repo, e, before, board) do
    from = Map.new(before.live, &{&1.number, &1.batch})

    for t <- board.live, from[t.number] != t.batch do
      if from[t.number],
        do: history(repo, e, t.number, "left batch #{from[t.number]}", "backlog rearranged")

      if t.batch, do: history(repo, e, t.number, "joined batch #{t.batch}", "backlog rearranged")
    end
  end

  defp move(repo, e, %{batch: n} = t, n, rule, counts, _) do
    if rule != t.batch_rule, do: update_task(repo, e.id, t.number, batch_rule: rule)
    counts
  end

  defp move(repo, e, t, n, rule, counts, cause) do
    key = {"batch", n}
    rank = if n, do: counts[key] || 0
    update_task(repo, e.id, t.number, batch: n, batch_rule: rule, rank: rank, open: false)
    if t.batch, do: history(repo, e, t.number, "left batch #{t.batch}", cause)
    if n, do: history(repo, e, t.number, "joined batch #{n}", cause)
    Map.put(counts, key, (rank || 0) + 1)
  end

  defp who(e), do: "#{e.actor.kind}:#{e.actor.id}"

  defp history(repo, e, n, what, note) do
    repo.insert!(%S.History{
      household_id: e.id,
      task: n,
      what: what,
      note: note,
      at: e.at,
      actor_kind: to_string(e.actor.kind),
      actor_id: e.actor.id
    })
  end

  defp update_batch(repo, h, n, set),
    do:
      repo.update_all(from(b in S.Batch, where: b.household_id == ^h and b.number == ^n),
        set: set
      )

  defp update_task(repo, h, n, set),
    do:
      repo.update_all(
        from(t in S.Task,
          where: t.household_id == ^h and t.number == ^n
        ),
        set: set
      )
end
