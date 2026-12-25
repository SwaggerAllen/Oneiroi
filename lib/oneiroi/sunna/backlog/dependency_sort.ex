defmodule Oneiroi.Sunna.Backlog.DependencySort do
  @moduledoc """
  A batch's one-shot dependency order (sunna#244 to #247). Both preview
  and Apply use this walk. Waits point from a task to its prerequisite.
  Only the members have places, but outside tasks can join them.
  """

  @doc """
  Takes shown members in stored order, the queue's task waits and each
  freed prerequisite's reason. Returns the inputs relevant to Apply,
  the proposal and the wait paths that pulled prerequisites forward,
  or every cycle through a member.
  """
  @spec preview([integer()], [{integer(), integer()}], map()) :: map()
  def preview(members, edges, statuses) do
    rank = members |> Enum.with_index() |> Map.new()
    edges = edges |> Enum.uniq() |> Enum.sort()

    {spent, live} =
      Enum.split_with(edges, fn {_, on} -> statuses[on] in ~w(dropped complete release) end)

    # A wait must be reachable from a member and lead back to a member.
    # Keep all such routes for Apply, even if just one explains a move.
    from_batch = reachable(members, Enum.group_by(live, &elem(&1, 0), &elem(&1, 1)))
    reverse = Enum.group_by(live, &elem(&1, 1), &elem(&1, 0))
    to_batch = reachable(members, reverse)
    relevant = for {a, b} <- live, a in from_batch, b in to_batch, do: [a, b]
    leftovers = for {a, b} <- spent, a in from_batch, do: %{task: a, on: b, reason: statuses[b]}

    graph =
      relevant
      |> Enum.group_by(&hd/1, &List.last/1)
      |> Map.new(fn {a, bs} ->
        {a, Enum.sort_by(bs, &Map.get(rank, &1, {:outside, &1}))}
      end)

    cycles = cycles(members, graph, reverse)
    {proposed, reasons} = if cycles == [], do: order(members, graph, rank), else: {nil, []}

    %{
      members: members,
      waits: relevant,
      leftovers: leftovers,
      proposed: proposed,
      reasons: reasons,
      cycles: cycles
    }
  end

  defp reachable(starts, graph, blocked \\ MapSet.new()) do
    Enum.reduce(starts, MapSet.new(), &visit(&1, graph, blocked, &2))
  end

  defp visit(task, graph, blocked, seen) do
    if task in blocked or task in seen do
      seen
    else
      Enum.reduce(
        Map.get(graph, task, []),
        MapSet.put(seen, task),
        &visit(&1, graph, blocked, &2)
      )
    end
  end

  # Start once per member and exclude all earlier starts. Following the
  # sorted edges then gives both the canonical rotation and list order.
  # At each fork, only follow edges that can return without revisiting
  # the path. This avoids enumerating paths through an acyclic tangle.
  defp cycles(members, graph, reverse) do
    {paths, _} =
      Enum.map_reduce(members, MapSet.new(), fn start, earlier ->
        {circuits(start, [start], graph, reverse, earlier), MapSet.put(earlier, start)}
      end)

    Enum.concat(paths)
  end

  defp circuits(start, [task | _] = path, graph, reverse, blocked) do
    returning = reachable([start], reverse, blocked)

    graph
    |> Map.get(task, [])
    |> Enum.filter(&(&1 in returning))
    |> Enum.flat_map(fn
      ^start -> [Enum.reverse([start | path])]
      next -> circuits(start, [next | path], graph, reverse, MapSet.put(blocked, next))
    end)
  end

  defp order(members, graph, rank) do
    {_, placed, reasons} =
      Enum.reduce(members, {MapSet.new(), [], []}, &place([&1], graph, rank, &2))

    {Enum.reverse(placed), Enum.reverse(reasons)}
  end

  defp place([task | _] = path, graph, rank, {seen, _, _} = acc) do
    if task in seen do
      acc
    else
      {seen, placed, reasons} =
        task |> prerequisites(graph, rank) |> Enum.reduce(acc, &place(&1, graph, rank, &2))

      reasons = if path == [task], do: reasons, else: [Enum.reverse(path) | reasons]
      {MapSet.put(seen, task), [task | placed], reasons}
    end
  end

  # Stop each path at the next member. Outside tasks do not get a
  # turn in the ordering, so collect the members first, then walk in
  # their stored order. Remember one witness path per member.
  defp prerequisites(task, graph, rank) do
    [task]
    |> through_outside(graph, rank, %{})
    |> Enum.filter(fn {on, _} -> Map.has_key?(rank, on) end)
    |> Enum.sort_by(fn {on, _} -> rank[on] end)
    |> Enum.map(&elem(&1, 1))
  end

  defp through_outside([task | _] = path, graph, rank, paths) do
    Enum.reduce(Map.get(graph, task, []), paths, fn on, acc ->
      cond do
        Map.has_key?(acc, on) -> acc
        Map.has_key?(rank, on) -> Map.put(acc, on, [on | path])
        true -> through_outside([on | path], graph, rank, Map.put(acc, on, [on | path]))
      end
    end)
  end
end
