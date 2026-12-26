defmodule Oneiroi.Kumbukumbu.Retrieval.ReachRecords do
  @moduledoc "The reach projection, replayed from structured build and tool evidence under each reader's rights."

  import Ecto.Query
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Kumbukumbu.ConversationStore.{ReachEvidence, Session}
  alias Oneiroi.Kumbukumbu.Retrieval.ReachClassifier
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  One turn's reach record, under the resident's or witness's read rights:
  `turn_readable?` answers whether a scope other than hers may read the
  turn (`scope, session_key, turn_ref`), which conversations decides.
  """
  def record(resident, turn_ref, scope, visible_target, turn_readable?) do
    resident
    |> rows(turn_ref)
    |> Enum.find_value(fn row ->
      if visible_turn?(scope, row, turn_readable?), do: project(row, scope, visible_target)
    end)
  end

  @doc "Closed-field reach counts, stripped of all underlying identities."
  def counts(resident, scope, visible_target, turn_readable?) do
    rows =
      resident
      |> rows(nil)
      |> Enum.filter(&visible_turn?(scope, &1, turn_readable?))
      |> Enum.map(fn row -> {row, read_evidence(row.evidence, row)} end)

    read_visible = visible_for_read(rows, scope, visible_target)

    {counts, unproven} =
      Enum.reduce(rows, {[], MapSet.new()}, fn {row, evidence}, {counts, unproven} ->
        projected = filter(evidence, scope, read_visible)
        record = ReachClassifier.classify(projected)

        row_counts =
          ReachClassifier.counts(record, %{
            day: row.at |> DateTime.to_date() |> Date.to_iso8601(),
            conversation_kind: row.kind
          })

        unproven = Enum.reduce(record.unproven_tools, unproven, &MapSet.put(&2, &1))
        {Enum.reverse(row_counts, counts), unproven}
      end)

    counts =
      counts
      |> Enum.group_by(&Map.delete(&1, :count), & &1.count)
      |> Enum.map(fn {fields, ns} -> Map.put(fields, :count, Enum.sum(ns)) end)
      |> Enum.sort()

    %{counts: counts, summary: summary(counts), unproven_tools: Enum.sort(unproven)}
  end

  defp rows(resident, turn_ref) do
    query =
      from(e in ReachEvidence,
        join: s in Session,
        on: s.resident_id == e.resident_id and s.key == e.session_key,
        where: ^tenant(),
        where: not is_nil(e.evidence),
        where:
          fragment(
            "?->'reaches' <> '[]'::jsonb OR coalesce(?->'filings', '[]'::jsonb) <> '[]'::jsonb OR ?->'filing_numbers' <> '[]'::jsonb",
            e.evidence,
            e.evidence,
            e.evidence
          ),
        select: %{
          session_key: e.session_key,
          turn_ref: e.turn_ref,
          evidence: e.evidence,
          at: e.at,
          kind: s.kind,
          list_used: e.list_used,
          text_used: e.text_used,
          reading: e.reading
        },
        order_by: [e.at, e.turn_ref]
      )

    query = if turn_ref, do: from(e in query, where: e.turn_ref == ^turn_ref), else: query
    Scope.resident(resident, fn -> Repo.all(query) end)
  end

  defp visible_turn?({:resident, _}, _row, _turn_readable?), do: true

  defp visible_turn?(scope, row, turn_readable?),
    do: turn_readable?.(scope, row.session_key, row.turn_ref)

  defp project(row, scope, visible_target) do
    row.evidence
    |> read_evidence(row)
    |> filter(scope, visible_target)
    |> ReachClassifier.classify()
    |> public_record(row)
  end

  defp read_evidence(evidence, row) do
    known(
      evidence,
      ~w(slug complete carried doors considered returned seeds served_kinds filing_numbers)a
    )
    |> Map.put(:reaches, Enum.map(evidence["reaches"], &reach/1))
    |> Map.put(
      :graph,
      evidence["graph"] && Enum.map(evidence["graph"], &known(&1, ~w(from to type label)a))
    )
    |> Map.put(:coverage, coverage(evidence))
    |> Map.put(:used, Enum.uniq((row.list_used || []) ++ (row.text_used || [])))
    |> Map.put(:reading, row.reading)
    |> Map.put(
      :filing_numbers,
      Enum.uniq(
        (evidence["filing_numbers"] || []) ++
          Enum.map(evidence["filings"] || [], & &1["filing_number"])
      )
    )
  end

  defp coverage(evidence) do
    evidence
    |> Map.get("reaches", [])
    |> Map.new(fn reach ->
      tool = reach["tool"]
      {tool, Map.get(evidence["coverage"] || %{}, tool, false)}
    end)
  end

  defp reach(reach) do
    manifest = reach["manifest"]

    %{
      tool: reach["tool"],
      manifest: manifest && Enum.map(manifest, &known(&1, ~w(target kind)a)),
      records: Enum.map(reach["records"], &known(&1, ~w(target kind version grain resolves)a))
    }
  end

  defp known(map, keys), do: Map.new(keys, &{&1, Map.get(map, Atom.to_string(&1))})

  @target_lists [:carried, :doors, :considered, :returned, :seeds, :used]

  defp visible_for_read(_rows, {:resident, _}, visible_target), do: visible_target

  defp visible_for_read(rows, _scope, visible_target) do
    targets =
      for {_row, evidence} <- rows,
          target <- visibility_targets(evidence),
          uniq: true,
          do: {evidence.slug, target}

    visible =
      MapSet.new(Enum.filter(targets, fn {slug, target} -> visible_target.(slug, target) end))

    fn slug, target -> MapSet.member?(visible, {slug, target}) end
  end

  defp visibility_targets(evidence) do
    targets =
      evidence.reaches
      |> Enum.flat_map(&reach_targets/1)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    graph =
      for edge <- evidence.graph || [],
          MapSet.member?(targets, edge.from) or MapSet.member?(targets, edge.to),
          endpoint <- [edge.from, edge.to],
          do: endpoint

    Enum.uniq(graph ++ MapSet.to_list(targets))
  end

  defp filter(evidence, {:resident, _}, _visible_target), do: evidence

  defp filter(evidence, _, visible_target) do
    visible =
      evidence
      |> visibility_targets()
      |> Enum.filter(&visible_target.(evidence.slug, &1))
      |> MapSet.new()

    visible? = &MapSet.member?(visible, &1)

    evidence =
      Enum.reduce(
        @target_lists,
        evidence,
        &Map.update!(&2, &1, fn values -> Enum.filter(values, visible?) end)
      )

    reaches = Enum.flat_map(evidence.reaches, &filter_reach(&1, visible?))

    %{
      evidence
      | graph:
          evidence.graph &&
            Enum.filter(evidence.graph, &(visible?.(&1.from) and visible?.(&1.to))),
        reaches: reaches,
        coverage: Map.take(evidence.coverage, Enum.map(reaches, & &1.tool)),
        filing_numbers: []
    }
  end

  defp reach_targets(reach),
    do: Enum.map(reach.records ++ (reach.manifest || []), & &1.target)

  defp filter_reach(reach, visible?) do
    manifest = reach.manifest && Enum.filter(reach.manifest, &visible?.(&1.target))
    records = Enum.filter(reach.records, &visible?.(&1.target))

    if manifest == [] and reach.manifest != [] and records == [],
      do: [],
      else: [%{reach | manifest: manifest, records: records}]
  end

  defp public_record(record, row) do
    closed_counts =
      ReachClassifier.counts(record, %{day: DateTime.to_date(row.at), conversation_kind: row.kind})

    record
    |> Map.take([:rows, :markers, :misses, :distinct_target_upper_bound, :filing_numbers])
    |> Map.update!(:rows, fn rows ->
      Enum.map(
        rows,
        &Map.take(
          &1,
          ~w(citation target_kind class outcome via version shape unknown_reason connection grain)a
        )
      )
    end)
    |> Map.update!(:markers, fn markers -> Enum.map(markers, &Map.take(&1, [:tool, :outcome])) end)
    |> Map.put_new(:filing_numbers, [])
    |> Map.put(:summary, summary(closed_counts))
  end

  defp summary(counts) do
    misses =
      for row <- counts,
          row.outcome == "used" and row.class in ~w(near-missed connected unconnected unserved),
          reduce: 0 do
        sum -> sum + row.count
      end

    %{
      misses: misses,
      unknown_by_reason: grouped(counts, :class, "unknown", :unknown_reason, :reason),
      incomplete_by_tool: grouped(counts, :outcome, "incomplete", :via, :tool)
    }
  end

  defp grouped(counts, where, value, from, to) do
    counts
    |> Enum.filter(&(Map.get(&1, where) == value))
    |> Enum.group_by(&Map.get(&1, from), & &1.count)
    |> Enum.map(fn {key, counts} -> %{to => key, :count => Enum.sum(counts)} end)
    |> Enum.sort()
  end
end
