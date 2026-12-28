defmodule Oneiroi.Sunna.Backlog.BoardProjection do
  @moduledoc "Apply a board change and record every change of membership in the same projection transaction."
  import Ecto.Query
  alias Ecto.Multi
  alias Oneiroi.Sunna.Backlog.Board
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Store.Queue, as: S

  def change(multi, e) do
    Multi.run(multi, :board, fn repo, _ ->
      write(repo, e)
      {:ok, :changed}
    end)
  end

  def advance(multi, h, input),
    do: Multi.run(multi, :advance_input, fn repo, _ -> {:ok, bump(repo, h, input)} end)

  defp bump(repo, h, input) do
    state = repo.get(S.State, h) || %S.State{household_id: h}
    revisions = Map.update(state.input_revisions, input, 1, &(&1 + 1))

    repo.insert!(%{state | input_revisions: revisions},
      on_conflict: [set: [input_revisions: revisions]],
      conflict_target: [:household_id]
    )
  end

  def refresh(multi, e, cause) do
    Multi.run(multi, :claims, fn repo, changes ->
      unless changes[:reopened_task] == {0, nil} do
        bump(repo, e.id, "status")
        refresh_task(repo, e, Map.get(e, :number) || Map.get(e, :task), cause)
      end

      {:ok, :updated}
    end)
  end

  # A single task can change only its own claim. Read the ordered rules,
  # the task and (only on a move) the destination's tail.
  defp refresh_task(repo, e, n, cause) do
    batches =
      repo.all(
        from(b in S.Batch,
          where: b.household_id == ^e.id and is_nil(b.deleted),
          order_by: [asc_nulls_last: b.rank, asc: b.number],
          select: map(b, [:number, :rule])
        )
      )

    if batches != [] do
      case repo.get_by(S.Task, household_id: e.id, number: n) do
        # A task in triage is claimed by no batch (sunna/backlog#4).
        %{triage: "open"} -> :ok
        %{status: "open", archived_at: nil} = task -> claim_task(repo, e, task, batches, cause)
        _ -> :ok
      end
    end
  end

  defp claim_task(repo, e, task, batches, cause) do
    hands = MapSet.new(for b <- batches, is_nil(b.rule), do: b.number)
    {dest, rule} = Board.claim(task, hands, Board.rules(batches))

    ends =
      if dest && dest != task.batch, do: %{{"batch", dest} => tail(repo, e.id, dest)}, else: %{}

    move(repo, e, task, dest, rule, ends, cause)
  end

  defp tail(repo, h, n) do
    last =
      repo.one(
        from(t in S.Task,
          where:
            t.household_id == ^h and t.batch == ^n and t.status == "open" and
              is_nil(t.archived_at),
          select: max(t.rank)
        )
      )

    (last || -1) + 1
  end

  defp write(repo, %type{} = e) when type in [E.LabelDefined, E.LabelRetired] do
    labels = Board.labels(repo.get(S.State, e.id))

    item =
      Map.merge(labels[e.name] || %{}, %{
        "note" => e.note,
        "retired" => type == E.LabelRetired,
        "by" => who(e),
        "at" => e.at
      })

    item = if type == E.LabelDefined, do: Map.put(item, "meaning", e.meaning), else: item

    repo.update_all(from(s in S.State, where: s.household_id == ^e.id),
      set: [label_set: Map.put(labels, e.name, item)]
    )

    log(
      repo,
      e,
      nil,
      if(type == E.LabelDefined, do: "label defined", else: "label retired"),
      Map.put(item, "name", e.name)
    )
  end

  defp write(repo, %E.TaskLabelsChanged{} = e) do
    case repo.get_by(S.Task, household_id: e.id, number: e.task) do
      nil -> :ok
      t -> labels(repo, e, t)
    end
  end

  defp write(repo, %E.TaskPriorityChanged{} = e) do
    case repo.get_by(S.Task, household_id: e.id, number: e.task) do
      %{priority: old} = t when old != e.priority ->
        update_task(repo, e.id, e.task, priority: e.priority)
        cause = priority_words(old, e.priority)
        history(repo, e, e.task, cause, nil)

        if t.status == "open" and is_nil(t.archived_at) do
          bump(repo, e.id, "priority")
          refresh_task(repo, e, e.task, cause)
        end

      _ ->
        :ok
    end
  end

  defp write(repo, %E.BatchCreated{} = e) do
    repo.insert!(%S.Batch{
      household_id: e.id,
      number: e.number,
      name: e.name,
      made_at: e.at,
      open: e.open
    })

    # Materialize the end of the order too. Leaving the new batch
    # unranked lets a later loose task jump ahead of it.
    {made, rest} =
      Enum.split_with(order(repo, e.id), &(&1.kind == "batch" and &1.number == e.number))

    rank(if(e.position == "top", do: made ++ rest, else: rest ++ made), repo, e.id)
  end

  defp write(repo, %E.BatchRenamed{} = e), do: update_batch(repo, e.id, e.number, name: e.name)

  defp write(repo, %E.BatchRuleSaved{} = e) do
    case repo.get_by(S.Batch, household_id: e.id, number: e.number) do
      %{deleted: nil, rule: previous} ->
        update_batch(repo, e.id, e.number, rule: e.rule, saved_at: e.at, saved_by: who(e))
        log(repo, e, e.number, "rule saved", %{rule: e.rule})

        if previous != e.rule do
          bump(repo, e.id, "rule")
          recompute(repo, e, "rule #{e.rule} saved", Board.load(repo, e.id, :live))
        end

      _ ->
        :ok
    end
  end

  defp write(repo, %type{} = e) when type in [E.BatchOpened, E.BatchClosed] do
    open = type == E.BatchOpened

    case repo.get_by(S.Batch, household_id: e.id, number: e.number) do
      %{rule: r, open: old} when is_binary(r) and old != open ->
        bump(repo, e.id, "rule open state")

      _ ->
        :ok
    end

    update_batch(repo, e.id, e.number, open: open)
  end

  defp write(repo, %E.BatchOrderMigrated{} = e) do
    # Only never-used groups lose their place. In particular an all-archived
    # group retains both its original rank and its switch.
    repo.update_all(from(b in S.Batch, where: b.household_id == ^e.id and b.number in ^e.empty),
      set: [rank: nil, open: false]
    )

    repo.update_all(from(b in S.Batch, where: b.household_id == ^e.id),
      set: [legacy_order: false]
    )
  end

  defp write(repo, %E.BatchDeleted{} = e) do
    board = Board.load(repo, e.id, :live)
    i = Enum.find_index(board.rows, &(&1.kind == "batch" and &1.number == e.number))
    if i, do: delete(repo, e, board, i)
  end

  @doc "A priority change in words, for the task's history (sunna/queue#16)."
  def priority_words(nil, new), do: "priority none → #{new}"
  def priority_words(old, nil), do: "priority #{old} → none"
  def priority_words(old, new), do: "priority #{old} → #{new}"

  @doc """
  A resident's own scheduling kept, and let go (sunna/backlog#5): the
  tasks her move opened, and those she accepted from triage into an open
  hand batch, are recorded hers, from the batch they are in;
  a record goes once its task is no longer open in that batch, or that
  batch is opened, closed or deleted by anyone's act.
  """
  def scheduled(multi, e) do
    Multi.run(multi, :scheduled, fn repo, _ ->
      state = repo.get(S.State, e.id) || %S.State{household_id: e.id}
      kept = keep(state.scheduled || %{}, e)
      records = Map.merge(kept, new_records(repo, e))

      if records != (state.scheduled || %{}),
        do:
          repo.update_all(from(s in S.State, where: s.household_id == ^e.id),
            set: [scheduled: records]
          )

      {:ok, records}
    end)
  end

  defp keep(records, %type{entries: entries}) when type in [E.BacklogArranged, E.BacklogMoved] do
    places =
      for entry <- entries,
          entry = Map.new(entry, fn {k, v} -> {to_string(k), v} end),
          n <- entry["tasks"] || List.wrap(entry["task"]),
          into: %{},
          do: {to_string(n), {entry["batch"], entry["open"] == true}}

    Map.filter(records, fn {n, r} ->
      Map.get(places, n, {r["batch"], true}) == {r["batch"], true}
    end)
  end

  defp keep(records, %{number: b}), do: Map.reject(records, fn {_, r} -> r["batch"] == b end)
  defp keep(records, _), do: records

  defp new_records(
         _repo,
         %E.BacklogMoved{actor: %{kind: :resident} = a, scheduled: [_ | _] = tasks} = e
       ) do
    batches =
      for entry <- e.entries,
          entry = Map.new(entry, fn {k, v} -> {to_string(k), v} end),
          n <- entry["tasks"] || [],
          into: %{},
          do: {n, entry["batch"]}

    Map.new(tasks, &{to_string(&1), %{"by" => "resident:#{a.id}", "batch" => batches[&1]}})
  end

  # A task she accepts from triage into an open hand batch counts as one
  # she placed there (sunna/backlog#5, #11), so she may take it out again
  # under the same conditions as her own placements.
  defp new_records(repo, %E.TaskPlaced{actor: %{kind: :resident} = a, batch: b, task: n} = e) do
    case repo.get_by(S.Batch, household_id: e.id, number: b) do
      %{open: true, deleted: nil, rule: nil} ->
        %{to_string(n) => %{"by" => "resident:#{a.id}", "batch" => b}}

      _ ->
        %{}
    end
  end

  defp new_records(_repo, _e), do: %{}

  @doc "Each explicit move of a resident's or a witness's move, on its task's or batch's history."
  def moves(multi, e) do
    Multi.run(multi, :moves, fn repo, _ -> {:ok, move_lines(repo, e)} end)
  end

  defp move_lines(repo, e) do
    for m <- e.moves || [], do: move_line(repo, e, Map.new(m, fn {k, v} -> {to_string(k), v} end))
    :moved
  end

  defp move_line(repo, e, %{"kind" => "batch"} = m),
    do: log(repo, e, m["number"], "moved: #{m["from"]} → #{m["to"]}", m)

  defp move_line(repo, e, m),
    do: history(repo, e, m["number"], "moved: #{m["from"]} → #{m["to"]}", nil)

  defp labels(repo, e, t) do
    labels = Enum.uniq(t.labels ++ e.add) -- e.remove

    if labels != t.labels do
      update_task(repo, e.id, e.task, labels: labels)

      causes =
        for(l <- labels -- t.labels, do: "label #{l} added") ++
          for l <- t.labels -- labels, do: "label #{l} removed"

      for cause <- causes, do: history(repo, e, e.task, cause, nil)

      if t.status == "open" and is_nil(t.archived_at) do
        bump(repo, e.id, "labels")
        refresh_task(repo, e, e.task, Enum.join(causes, ", "))
      end
    end
  end

  defp delete(repo, e, board, i) do
    row = Enum.at(Board.entries(board), i)
    tasks = Map.new(board.live, &{&1.number, Board.summary(&1)})

    deleted = %{
      by: who(e),
      at: e.at,
      note: e.note,
      rank: i + 1,
      tasks: row.tasks,
      members: Enum.map(row.tasks, &tasks[&1]),
      open: row.open,
      name: row.name,
      rule: row.rule
    }

    update_batch(repo, e.id, e.number, deleted: deleted)
    log(repo, e, e.number, "batch deleted", deleted)

    if row.rule || row.tasks != [],
      do: bump(repo, e.id, if(row.rule, do: "rule deletion", else: "hand placement"))

    cause = "batch #{e.number} deleted"

    loose =
      for n <- row.tasks do
        update_task(repo, e.id, n, batch: nil, batch_rule: nil, open: row.open)
        history(repo, e, n, "left batch #{e.number}", cause)
        %{kind: "task", number: n}
      end

    {left, [_ | right]} = Enum.split(board.rows, i)
    rows = left ++ loose ++ right

    if loose != [] do
      rank(rows, repo, e.id)

      live = Enum.map(board.live, &release(&1, e.number))
      recompute(repo, e, cause, %{board | rows: rows, live: live})
    end
  end

  defp release(%{batch: n} = t, n), do: %{t | batch: nil, batch_rule: nil}
  defp release(t, _), do: t

  def sorted(multi, e, record) do
    Multi.run(multi, :sort_history, fn repo, _ ->
      log(repo, e, e.batch, "sorted by dependencies", record)
      {:ok, :sorted}
    end)
  end

  def before_arrangement(multi, h) do
    Multi.run(multi, :before_order, fn repo, _ ->
      batches =
        repo.all(
          from(b in S.Batch,
            where: b.household_id == ^h and not is_nil(b.rule) and is_nil(b.deleted),
            order_by: [asc_nulls_last: b.rank, asc: b.number],
            select: map(b, [:number, :open])
          )
        )

      placed =
        repo.all(
          from(t in S.Task,
            where:
              t.household_id == ^h and t.status == "open" and is_nil(t.archived_at) and
                not is_nil(t.batch),
            select: {t.number, t.batch}
          )
        )

      {:ok, {batches, Map.new(placed)}}
    end)
  end

  def arranged(multi, e) do
    Multi.run(multi, :claims, fn repo, %{before_order: {rules, from}} ->
      board = Board.load(repo, e.id, :live)

      record_order(repo, e)
      order = for %{rule: r} = row <- board.rows, r, do: Map.take(row, [:number, :open])
      changed = placements(repo, e, board.live, from)

      if Enum.map(order, & &1.number) != Enum.map(rules, & &1.number),
        do: bump(repo, e.id, "rule rank")

      if Enum.sort(order) != Enum.sort(rules), do: bump(repo, e.id, "rule open state")
      if order != rules or changed, do: recompute(repo, e, "backlog rearranged", board)
      {:ok, :updated}
    end)
  end

  defp record_order(repo, e) do
    for entry <- e.entries, n = entry[:batch] || entry["batch"] do
      log(repo, e, n, "order arranged", %{tasks: entry[:tasks] || entry["tasks"]})
    end
  end

  defp placements(repo, e, live, from) do
    changed = for t <- live, from[t.number] != t.batch, do: t
    if changed != [], do: bump(repo, e.id, "hand placement")

    for t <- changed do
      if from[t.number],
        do: history(repo, e, t.number, "left batch #{from[t.number]}", "backlog rearranged")

      if t.batch, do: history(repo, e, t.number, "joined batch #{t.batch}", "backlog rearranged")
    end

    changed != []
  end

  defp log(repo, e, batch, what, details) do
    repo.insert!(%S.History{
      household_id: e.id,
      batch: batch,
      what: what,
      details: details,
      note: Map.get(e, :note),
      at: e.at,
      actor_kind: to_string(e.actor.kind),
      actor_id: e.actor.id
    })
  end

  # Ranking needs only the numbers and places of the outer entries.
  defp order(repo, h) do
    loose =
      repo.all(
        from(t in S.Task,
          where:
            t.household_id == ^h and t.status == "open" and is_nil(t.archived_at) and
              is_nil(t.batch) and is_nil(t.checkin) and (is_nil(t.triage) or t.triage != "open"),
          select: %{number: t.number, rank: t.rank, kind: "task", open: t.open}
        )
      )

    batches =
      repo.all(
        from(b in S.Batch,
          where: b.household_id == ^h and is_nil(b.deleted),
          select: %{number: b.number, rank: b.rank, kind: "batch"}
        )
      )

    Board.ordered(loose ++ batches)
  end

  defp rank(rows, repo, h) do
    for {r, i} <- Enum.with_index(rows), Map.get(r, :rank) != i do
      if r.kind == "batch",
        do: update_batch(repo, h, r.number, rank: i),
        else: update_task(repo, h, r.number, rank: i)
    end
  end

  defp recompute(repo, e, cause, board) do
    claims = Board.claims(board)

    ends =
      Enum.reduce(board.live, %{}, fn t, acc ->
        Map.update(acc, {"batch", t.batch}, (t.rank || 0) + 1, &max(&1, (t.rank || 0) + 1))
      end)

    Enum.reduce(board.live, ends, fn t, counts ->
      {n, rule} = claims[t.number]
      move(repo, e, t, n, rule, counts, cause)
    end)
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

  defp who(%{actor: %{kind: :platform}}), do: "platform"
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
          where: t.household_id == ^h and t.number == ^n and is_nil(t.checkin)
        ),
        set: set
      )
end
