defmodule Oneiroi.Seshat.Library.NounView do
  @moduledoc """
  Reader-relative fold of noun histories. A merge never copies a row into
  another noun. Project its original side first, then join visible sides.
  Dependencies are checked after projection, including both ends of links.
  """
  alias Oneiroi.Config
  alias Oneiroi.Seshat.Library.EventView

  @label "The history as this reading reaches it"
  @names ~w(create alias)
  @observations ~w(first observe)

  # `holds` are the parts a report holds out, by id, and an event
  # effect's hold (`%{reason, target, number}`, seshat/memory_reports#5),
  # which the event's own fold reads.
  def project(events, reachable, holds \\ []) do
    limits = for %{"op" => "narrow"} = e <- events, into: %{}, do: {e["part"], e["labels"]}
    {ids, event_holds} = Enum.split_with(holds, &is_binary/1)

    visible =
      events
      |> Enum.reject(&(&1["id"] in ids))
      |> Enum.map(&Map.put(&1, "labels", Map.get(limits, &1["id"], &1["labels"])))
      |> Enum.filter(reachable)
      |> close()
      |> EventView.unheld()
      |> EventView.scrub()

    groups = groups(visible)

    docs =
      for {key, sides} <- groups, into: %{} do
        rows = Enum.filter(visible, &(&1["noun"] in sides))
        {key, document(key, sides, rows, event_holds)}
      end

    Enum.map(docs, fn {_, doc} -> Map.put(doc, :backlinks, backlinks(doc, docs)) end)
  end

  # Recompute after removing a name, a cited observation or a hidden merge.
  defp close(rows) do
    ids = MapSet.new(rows, & &1["id"])
    names = MapSet.new(Enum.filter(rows, &(&1["op"] in @names)), & &1["noun"])

    kept =
      Enum.filter(rows, fn e ->
        (is_nil(e["noun"]) or MapSet.member?(names, e["noun"])) and
          source_visible?(e["source"], ids) and
          Enum.all?(e["requires"] || [], &MapSet.member?(ids, &1)) and
          Enum.all?(e["links"] || [], &MapSet.member?(names, &1))
      end)

    if length(kept) == length(rows), do: kept, else: close(kept)
  end

  defp source_visible?(source, ids) when is_binary(source) do
    not String.starts_with?(source, ~w(noun/ observation/ alias/)) or MapSet.member?(ids, source)
  end

  defp source_visible?(_, _), do: true

  defp groups(rows) do
    names = for e <- rows, e["op"] in @names, into: %{}, do: {e["noun"], [e["noun"]]}

    Enum.reduce(rows, names, fn
      %{"op" => "merge", "noun" => a, "other" => b}, acc ->
        Map.put(Map.delete(acc, b), a, Map.fetch!(acc, a) ++ Map.fetch!(acc, b))

      %{"op" => "split", "noun" => a, "other" => b}, acc ->
        Map.merge(acc, %{a => [a], b => [b]})

      _, acc ->
        acc
    end)
  end

  defp document(key, sides, rows, event_holds) do
    names = Enum.filter(rows, &(&1["op"] in @names))
    main = Enum.find(names, &(&1["noun"] == key))
    observations = for e <- rows, e["op"] in @observations, do: mark(e, rows)
    full = Enum.any?(rows, &(&1["op"] == "grow"))

    kind =
      Enum.reduce(rows, main["kind"], fn
        %{"op" => "kind", "noun" => ^key, "kind" => k}, _ -> k
        _, k -> k
      end)

    retired =
      Enum.reduce(rows, false, fn
        %{"op" => "retire"}, _ -> true
        %{"op" => "restore"}, _ -> false
        _, r -> r
      end)

    %{
      noun: key,
      sides: sides,
      name: main["text"],
      kind: kind,
      names: names,
      aliases: names -- [main],
      observations: observations,
      full: full,
      retired: retired,
      summary: summary(rows),
      history_label: @label,
      history: rows,
      growth_offered:
        not (full or retired) and
          days(observations) >= growth_days()
    }
    |> event(kind, rows, retired, event_holds)
  end

  # An event's record beside its document (kumbukumbu/memory#12 to #20).
  defp event(doc, "event", rows, retired, holds) do
    retired_at =
      if retired,
        do: rows |> Enum.filter(&(&1["op"] == "retire")) |> List.last() |> Map.get("recorded")

    Map.put(doc, :event, EventView.fold(rows, retired_at, holds))
  end

  defp event(doc, _kind, _rows, _retired, _holds), do: doc

  defp mark(e, rows) do
    Enum.reduce(rows, e, fn row, acc ->
      cond do
        row["supersedes"] == e["id"] -> Map.put(acc, "superseded_by", row["id"])
        row["disagrees"] == e["id"] -> Map.put(acc, "disagreement", row["id"])
        true -> acc
      end
    end)
  end

  defp summary(rows) do
    case Enum.find(Enum.reverse(rows), &(&1["op"] == "summary")) do
      nil -> nil
      row -> Map.put(row, "label", "Her current reading")
    end
  end

  def growth_days,
    do: Config.fetch!(:kumbukumbu, :noun_growth_days) || Config.fetch!(:ethos, :portrait_days)

  defp days(rows), do: rows |> MapSet.new(&String.slice(&1["observed"], 0, 10)) |> MapSet.size()

  defp backlinks(doc, docs) do
    for {key, other} <- docs,
        row <- other.observations,
        Enum.any?(row["links"] || [], &(&1 in doc.sides)),
        do: %{noun: key, observation: row["id"]}
  end

  def find(docs, "portraits/" <> _ = ref) do
    Enum.find(docs, fn d ->
      Enum.any?(d.names, &(&1["portrait"] in [ref, ref <> ".md"]))
    end)
  end

  def find(docs, ref) do
    Enum.find(docs, fn d ->
      ref in d.sides or Enum.any?(d.names ++ d.observations, &(&1["id"] == ref))
    end)
  end

  def matches(docs, query) do
    q = String.downcase(query)

    for doc <- docs,
        not doc.retired,
        part <- doc.names ++ doc.observations ++ List.wrap(doc.summary),
        String.contains?(String.downcase(part["text"]), q) or q in (part["links"] || []),
        do: %{noun: doc.noun, name: doc.name, match: part}
  end
end
