defmodule Oneiroi.Sunna.Backlog.BatchOrder do
  @moduledoc """
  The queue stream's side of sunna#247. Keep the ranks as well as the
  order, since an arrangement may leave out any task, retaining its rank.
  For a rule batch, remember the last explicit ordering. Its current
  membership also depends on task streams and is read under the lock.
  """
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E

  def fold(s, %type{} = e) when type in [E.BacklogArranged, E.BacklogMoved] do
    changes = Enum.flat_map(e.entries, &placements/1)
    batches = for entry <- e.entries, b = entry[:batch] || entry["batch"], do: b
    update(s, batches, changes, e, "arranged")
  end

  def fold(s, %E.BatchSorted{} = e) do
    changes = for {n, r} <- Enum.with_index(e.after), do: {n, e.batch, r}
    update(s, [e.batch], changes, e, "sorted by dependencies")
  end

  # Accepted from triage (sunna/backlog#3): at the end of its batch.
  def fold(s, %E.TaskPlaced{} = e) do
    ranks = (s.orders[e.batch] || %{ranks: []}).ranks
    last = ranks |> Enum.map(&List.last/1) |> Enum.max(fn -> -1 end)
    update(s, [e.batch], [{e.task, e.batch, last + 1}], e, "accepted from triage")
  end

  defp placements(entry) do
    case Map.new(entry, fn {k, v} -> {to_string(k), v} end) do
      %{"batch" => b, "tasks" => tasks} -> for {n, r} <- Enum.with_index(tasks), do: {n, b, r}
      %{"task" => n} -> [{n, nil, nil}]
      _ -> []
    end
  end

  defp update(s, batches, changes, e, what) do
    # A rule entry always supplies its complete live order (#232).
    # Omitted tasks may have left through recomputation since the last
    # arrangement. Only the projection retains their historical places.
    rules = for b <- batches, match?(%{kind: "rule"}, s.batches[b]), do: b
    orders = s.orders
    replaced = MapSet.new(changes, &elem(&1, 0))

    kept =
      for {b, order} <- Map.drop(orders, rules),
          [n, r] <- order.ranks,
          n not in replaced,
          do: {n, b, r}

    groups = Enum.group_by(kept ++ changes, &elem(&1, 1), fn {n, _, r} -> [n, r] end)
    act = %{actor: "#{e.actor.kind}:#{e.actor.id}", at: DateTime.to_iso8601(e.at), what: what}

    (Map.keys(orders) ++ Map.keys(groups))
    |> Enum.uniq()
    |> Enum.reject(&is_nil/1)
    |> Map.new(fn b ->
      ranks = Enum.sort_by(Map.get(groups, b, []), fn [n, r] -> {r, n} end)
      old = orders[b]
      record = remember(e, b, ranks, old, act)
      {b, Map.put(record, :ranks, ranks)}
    end)
  end

  defp remember(%E.BatchSorted{batch: b}, b, _ranks, _old, act),
    do: Map.put(act, :change, "order")

  defp remember(_, _, ranks, old, act) do
    before = if old, do: numbers(old.ranks), else: []
    now = numbers(ranks)

    cond do
      before == now -> old
      MapSet.new(before) == MapSet.new(now) -> Map.put(act, :change, "order")
      true -> Map.put(act, :change, "membership")
    end
  end

  defp numbers(ranks), do: Enum.map(ranks, &hd/1)

  def decide(s, c) do
    case s.batches[c.batch] do
      %{deleted: false, kind: "hand"} -> hand(s.orders[c.batch], c)
      # Rule claims also change on task streams. As for ArrangeBacklog,
      # compare against the ordered claims read under the household lock.
      %{deleted: false, kind: "rule"} when c.rule_members == c.before -> sorted(c)
      _ -> changed(c.batch, s.orders[c.batch])
    end
  end

  defp hand(current, c) do
    # Archives are task-stream facts. Only an observed archive can
    # excuse an extra member on the queue stream (sunna#247).
    members = Enum.reject(numbers(current[:ranks] || []), &MapSet.member?(c.archived, &1))

    if members == numbers(c.ranks), do: sorted(c), else: changed(c.batch, current)
  end

  defp sorted(%{before: same, after: same}), do: []

  defp sorted(c) do
    %E.BatchSorted{
      id: c.id,
      actor: c.actor,
      at: c.at,
      batch: c.batch,
      before: c.before,
      after: c.after,
      revision: c.revision
    }
  end

  def changed(batch, act) do
    named =
      if act do
        "Batch #{batch} #{act.change} changed when #{act.what} by #{act.actor} at #{act.at}"
      else
        "Batch #{batch} has no stored members"
      end

    {:error, Error.new(:sunna_queue_sort_changed, :sunna_queue_sort_order_changed, named: named)}
  end
end
