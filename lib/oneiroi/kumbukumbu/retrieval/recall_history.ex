defmodule Oneiroi.Kumbukumbu.Retrieval.RecallHistory do
  @moduledoc """
  Read pre-lineage path receipts without rewriting the event log. Use
  recorded identities first, then an unambiguous holding interval. Never
  resolve an old receipt by looking up the name's latest occupant.
  """
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Scope

  def counts(scope, id, rows, opts) do
    intervals = history(id, rows)

    if map_size(intervals) == 0 do
      rows
    else
      names = Map.keys(intervals) ++ keys(intervals)
      facts = Scope.run(scope, fn -> RetrievalStore.historical_receipts(id, names) end)

      counts =
        facts
        |> bind(intervals)
        |> Enum.uniq_by(&{&1.session_key, &1.turn_ref, &1.stage, &1.target})

      kept = Enum.reject(rows, &(&1.target in names))
      kept ++ latest(RetrievalStore.count_uses(counts), counts, opts[:last_turn])
    end
  end

  def facts(id, rows), do: bind(rows, history(id, rows))

  defp history(id, rows) do
    owner = Config.fetch!(:kumbukumbu, :records)

    targets =
      for row <- rows, not String.starts_with?(row.target, "lineage:"), uniq: true, do: row.target

    if targets != [] and Code.ensure_loaded?(owner) and
         function_exported?(owner, :recall_history, 2),
       do: owner.recall_history(id, targets),
       else: %{}
  end

  defp keys(intervals) do
    for {_, holders} <- intervals, holder <- holders, uniq: true, do: "lineage:" <> holder.lineage
  end

  defp bind(rows, intervals) do
    for row <- rows, target = key(row, intervals), do: %{row | target: target}
  end

  defp key(row, intervals) do
    case Map.fetch(intervals, row.target) do
      :error ->
        row.target

      {:ok, holders} ->
        recorded = get_in(row, [:evidence, "lineage"])
        matches = Enum.filter(holders, &held?(&1, recorded, row.at))

        case Enum.uniq_by(matches, & &1.lineage) do
          [holder] -> "lineage:" <> holder.lineage
          _ -> nil
        end
    end
  end

  defp held?(holder, nil, at) do
    DateTime.compare(holder.opened.at, at) != :gt and
      (is_nil(holder.closed) or DateTime.compare(holder.closed.at, at) != :lt)
  end

  defp held?(holder, recorded, _), do: holder.lineage == recorded

  defp latest(rows, facts, true) do
    turns = Map.new(facts, &{&1.target, &1.turn_ref})
    Enum.map(rows, &Map.put(&1, :last_turn_ref, turns[&1.target]))
  end

  defp latest(rows, _, _), do: rows
end
