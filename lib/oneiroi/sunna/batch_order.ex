defmodule Oneiroi.Sunna.BatchOrder do
  @moduledoc """
  The queue stream's side of sunna#247. Keep the ranks as well as the
  order, since an arrangement may leave out any task, retaining its rank.
  Each batch remembers the act that changed its own order or membership.
  """
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E

  def fold(orders, %E.BacklogArranged{} = e) do
    changes = Enum.flat_map(e.entries, &placements/1)
    update(orders, changes, e, "arranged")
  end

  def fold(orders, %E.BatchSorted{} = e) do
    changes = for {n, r} <- Enum.with_index(e.after), do: {n, e.batch, r}
    update(orders, changes, e, "sorted by dependencies")
  end

  defp placements(entry) do
    case Map.new(entry, fn {k, v} -> {to_string(k), v} end) do
      %{"batch" => b, "tasks" => tasks} -> for {n, r} <- Enum.with_index(tasks), do: {n, b, r}
      %{"task" => n} -> [{n, nil, nil}]
      _ -> []
    end
  end

  defp update(orders, changes, e, what) do
    replaced = MapSet.new(changes, &elem(&1, 0))
    kept = for {b, order} <- orders, [n, r] <- order.ranks, n not in replaced, do: {n, b, r}
    groups = Enum.group_by(kept ++ changes, &elem(&1, 1), fn {n, _, r} -> [n, r] end)
    act = %{actor: "#{e.actor.kind}:#{e.actor.id}", at: DateTime.to_iso8601(e.at), what: what}

    (Map.keys(orders) ++ Map.keys(groups))
    |> Enum.uniq()
    |> Enum.reject(&is_nil/1)
    |> Map.new(fn b ->
      ranks = Enum.sort_by(Map.get(groups, b, []), fn [n, r] -> {r, n} end)
      old = orders[b]
      previous = if old, do: numbers(old.ranks), else: []
      record = remember(previous, numbers(ranks), old, act)
      {b, Map.put(record, :ranks, ranks)}
    end)
  end

  defp remember(same, same, old, _act), do: old

  defp remember(before, now, _old, act) do
    change = if MapSet.new(before) == MapSet.new(now), do: "order", else: "membership"
    Map.put(act, :change, change)
  end

  defp numbers(ranks), do: Enum.map(ranks, &hd/1)

  def decide(orders, c) do
    current = orders[c.batch]
    # Archives are task-stream facts. Only an observed archive can
    # excuse an extra member on the queue stream (sunna#247).
    members = Enum.reject(numbers(current[:ranks] || []), &MapSet.member?(c.archived, &1))

    cond do
      members != numbers(c.ranks) ->
        changed(c.batch, current)

      c.before == c.after ->
        []

      true ->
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
