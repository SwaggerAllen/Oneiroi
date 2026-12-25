defmodule Oneiroi.Kumbukumbu.Retrieval.ReachClassifier do
  @moduledoc """
  A fold of delivered reaches against the turn's recorded build and used fact
  (kumbukumbu#194–#197). A tool's coverage describes the answer as a whole.
  Each recorded and resolving identity supplies its own evidence.
  """

  @shape %{
    "bookmark_open" => "open",
    "bookmark_list" => "list",
    "library_search" => "search",
    "transcript_search" => "search",
    "transcript_read" => "read",
    "library_read" => "read",
    "writing_get" => "read",
    "library_cited_by" => "cited-by",
    "memory_traverse" => "traverse",
    "other" => "other"
  }

  @miss_classes ~w(near-missed unserved connected unconnected)
  @count_fields ~w(day conversation_kind class outcome target_kind via version unknown_reason connection_type hops flag)a

  @doc "Classifies a single turn from its structured evidence, without reading or writing state."
  @spec classify(map()) :: map()
  def classify(evidence) do
    reach_entries = Enum.with_index(evidence.reaches, 1) |> Enum.map(&reach/1)
    entries = Enum.flat_map(reach_entries, & &1.entries)

    grouped = Enum.group_by(entries, &row_key/1)
    snapshot = snapshot(evidence)

    rows =
      entries
      |> Enum.map(&row_key/1)
      |> Enum.uniq()
      |> Enum.map(&row(Map.fetch!(grouped, &1), snapshot))

    %{
      reach_entries: reach_entries,
      rows: rows,
      markers: for(reach <- reach_entries, reach.marker, do: reach.marker),
      misses: Enum.count(rows, &miss?/1),
      distinct_target_upper_bound: Enum.any?(rows, &is_nil(&1.target)),
      filing_numbers: Map.get(evidence, :filing_numbers, []),
      flag: evidence.reading == "flag",
      unproven_tools: unproven_tools(Map.get(evidence, :coverage, %{}))
    }
  end

  defp unproven_tools(coverage),
    do: Enum.sort(for({tool, false} <- coverage, do: tool))

  @doc "Whether this reached record contributes to the miss lower bound."
  def miss?(%{class: class, outcome: outcome}), do: outcome == "used" and class in @miss_classes

  @doc "Counts the record rows and reach markers in the closed operator vocabulary."
  @spec counts(map(), map()) :: [map()]
  def counts(record, %{day: day, conversation_kind: kind}) do
    shared = %{day: day, conversation_kind: kind, flag: record.flag}

    rows = Enum.map(record.rows, &count_key(&1, shared))

    markers =
      Enum.map(record.markers, fn marker ->
        shared
        |> Map.merge(%{via: marker.tool, outcome: marker.outcome})
        |> closed_count()
      end)

    (rows ++ markers)
    |> Enum.frequencies()
    |> Enum.map(fn {key, count} -> Map.put(key, :count, count) end)
    |> Enum.sort_by(fn row -> Enum.map(@count_fields, &Map.fetch!(row, &1)) end)
  end

  defp count_key(row, shared) do
    connection = row.connection || %{}

    row
    |> Map.merge(shared)
    |> Map.put(:connection_type, connection[:type])
    |> Map.put(:hops, connection[:hops])
    |> closed_count()
  end

  defp closed_count(row), do: Map.new(@count_fields, &{&1, Map.get(row, &1)})

  defp reach({reach, call}) do
    tool = reach.tool
    evidence = entries(reach.manifest, reach.records)

    entries =
      evidence
      |> Enum.with_index(1)
      |> Enum.map(fn {entry, position} ->
        Map.merge(entry, %{tool: tool, call: call, position: position})
      end)

    %{tool: tool, call: call, entries: entries, marker: marker(tool, reach.manifest)}
  end

  defp entries(nil, records), do: Enum.map(records, &recorded/1)

  defp entries(manifest, records) do
    records_by_target = Enum.group_by(records, & &1.target)
    Enum.map(manifest, &entry(&1, records_by_target))
  end

  defp entry(%{target: nil} = item, _records) do
    item |> Map.take([:target, :kind, :version, :grain]) |> Map.put(:state, "unproven-tool")
  end

  defp entry(%{target: target} = item, records) do
    case Map.get(records, target, []) do
      [] ->
        Map.put(item, :state, "unextracted")

      rows ->
        rows |> Enum.sort_by(&{&1.resolves, &1.version == "pinned"}, :desc) |> hd() |> recorded()
    end
  end

  defp recorded(record),
    do: Map.put(record, :state, if(record.resolves, do: "recorded", else: "unresolved"))

  defp marker(tool, nil), do: %{tool: tool, outcome: "incomplete"}
  defp marker(tool, []), do: %{tool: tool, outcome: "empty"}
  defp marker(_tool, [_ | _]), do: nil

  defp row_key(%{target: nil, call: call, position: position}), do: {call, position}
  defp row_key(%{target: target}), do: target

  defp snapshot(evidence) do
    returned = MapSet.new(evidence.returned)
    anchors = MapSet.union(returned, MapSet.new(Map.get(evidence, :seeds, [])))

    %{
      complete: evidence.complete and is_list(evidence.graph),
      reason: Map.get(evidence, :unknown_build_reason, "missing-build"),
      carried: MapSet.union(MapSet.new(evidence.carried), anchors),
      doors: MapSet.new(evidence.doors),
      considered: MapSet.new(evidence.considered),
      returned: returned,
      served_kinds: MapSet.new(evidence.served_kinds),
      connections: connections(evidence.graph || [], anchors),
      used: MapSet.new(evidence.used),
      reading: evidence.reading,
      slug: Map.get(evidence, :slug)
    }
  end

  defp connections(graph, anchors) do
    Enum.reduce(graph, %{}, fn %{from: from, to: to, type: type, label: label}, acc ->
      edge = %{type: type, label: label, hops: 1}

      cond do
        MapSet.member?(anchors, from) -> Map.put_new(acc, to, edge)
        MapSet.member?(anchors, to) -> Map.put_new(acc, from, edge)
        true -> acc
      end
    end)
  end

  defp row([first | _] = entries, snapshot) do
    identity = Enum.find(entries, &(&1.state == "recorded"))
    kind = if identity, do: identity.kind, else: Enum.find_value(entries, & &1[:kind])
    {class, reason, connection} = classify(identity, first, kind, snapshot)

    %{
      target: first.target,
      citation: citation(first.target, snapshot.slug),
      target_kind: kind,
      class: class,
      outcome: outcome(first.target, snapshot),
      via: first.tool,
      version: if(Enum.any?(entries, &(&1[:version] == "pinned")), do: "pinned", else: "current"),
      shape: entries |> Enum.map(&Map.get(@shape, &1.tool, "other")) |> Enum.uniq(),
      unknown_reason: reason,
      connection: connection,
      grain: Enum.find_value(entries, & &1[:grain])
    }
  end

  defp classify(nil, first, _kind, _snapshot), do: {"unknown", first.state, nil}

  defp classify(_identity, _first, _kind, %{complete: false, reason: reason}),
    do: {"unknown", reason, nil}

  defp classify(%{target: target}, _first, kind, snapshot) do
    cond do
      MapSet.member?(snapshot.carried, target) -> {"deepened", nil, nil}
      MapSet.member?(snapshot.doors, target) -> {"door", nil, nil}
      MapSet.member?(snapshot.considered, target) -> {"near-missed", nil, nil}
      not MapSet.member?(snapshot.served_kinds, kind) -> {"unserved", nil, nil}
      edge = snapshot.connections[target] -> {"connected", nil, edge}
      true -> {"unconnected", nil, nil}
    end
  end

  defp outcome(target, %{used: used, reading: reading}) do
    cond do
      MapSet.member?(used, target) -> "used"
      reading == "list" and not is_nil(target) -> "unused"
      true -> "not given"
    end
  end

  defp citation(nil, _slug), do: nil
  defp citation(target, nil), do: target

  defp citation(target, slug),
    do: if(String.contains?(target, ":"), do: target, else: slug <> ":" <> target)
end
