defmodule Oneiroi.Brain.Bookmarks.HouseDelivery do
  @moduledoc "Attach facts and ledger inputs only to authorized, delivered house words."

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  def search(turn, found) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      allowed = visible(turn, rows)
      lines = for hit <- found.results, do: search_line(hit, allowed, turn)

      status =
        if found.meaning == :degraded,
          do: "Meaning search degraded. Phrase results only.\n",
          else: ""

      result = if lines == [], do: "No phrase matches.", else: Toolkit.delivery_join(lines, "\n")
      Toolkit.delivery_join([status, result])
    end
  end

  defp search_line(%{type: "charter"} = hit, _, turn) do
    note(turn, hit.path, [], hit.snippet)
    "#{hit.path} · #{hit.snippet}"
  end

  defp search_line(hit, rows, turn) do
    case Enum.find(rows, &(&1.citation == hit.citation and &1.unit == hit.unit)) do
      nil ->
        withheld(turn)

      row ->
        state = if row.current, do: "current", else: "historical"

        drift = if hit[:drift], do: " · source #{hit.drift}", else: ""

        words =
          "#{row.citation || row.path} · #{row.kind} · #{row.author} · #{row.at} · #{state} #{hit.source}#{drift} #{hit.document} #{hit.draft}\n#{hit.snippet}"

        deliver(turn, row, words, :returned)
    end
  end

  def changes(turn, page) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      allowed = for r <- visible(turn, rows), r.unit in page.units, do: r

      if length(allowed) == length(page.units),
        do: measured(turn, page.content, allowed, &is_map/1, :read),
        else: withheld(turn)
    end
  end

  def shelf(turn, shelf, render) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      visible = visible(turn, rows)
      listed = Enum.filter(visible, &(&1.kind != "reply"))
      paths = MapSet.new(listed, & &1.path)
      filter = fn items -> Enum.filter(items, &MapSet.member?(paths, &1.path)) end
      safe = %{shelf | threads: filter.(shelf.threads), documents: filter.(shelf.documents)}

      if length(safe.threads ++ safe.documents) != length(shelf.threads ++ shelf.documents) do
        withheld(turn)
      else
        words = render.(safe)

        measured(
          turn,
          words,
          listed,
          fn r -> Enum.any?(safe.threads ++ safe.documents, &(&1.path == r.path)) end,
          :returned
        )
      end
    end
  end

  defp measured(turn, words, rows, shown, stage) do
    facts = for r <- rows, shown.(r), do: deliver(turn, r, words, stage)
    spans(words, facts)
  end

  def read(turn, %{cited_as: "house/" <> _} = doc, words), do: read_house(turn, doc, words)

  def read(turn, %{cited_as: nil, kind: kind} = doc, words)
      when kind not in ["house", "sheet", "contract"],
      do: read_house(turn, doc, words)

  def read(turn, %{path: path}, words) do
    note(turn, path, [], words)
    words
  end

  defp read_house(turn, doc, words) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      paths = [doc.path, get_in(doc, [:doc, :path])]
      relevant = Enum.filter(rows, &(&1.path in paths))
      allowed = visible(turn, relevant)

      cond do
        length(allowed) != length(relevant) ->
          withheld(turn)

        relevant == [] or historical?(doc, relevant) ->
          historical(turn, doc, words)

        true ->
          measured(turn, words, allowed, &shown?(&1, doc, words), :read)
      end
    end
  end

  defp historical?(%{kind: "thread"}, _), do: false
  defp historical?(doc, [r | _]), do: not String.contains?(doc.content, r.text)

  defp historical(turn, doc, words) do
    if audience(turn).kind == "dyad" do
      note(turn, doc.cited_as || doc.path, [], words)
      Toolkit.delivery_unit(words, doc.cited_as || doc.path, :read, %{revision: doc.commit})
    else
      withheld(turn)
    end
  end

  defp shown?(row, %{kind: "thread"}, words),
    do:
      String.trim(row.text) != "" and
        String.contains?(words, String.slice(String.trim(row.text), 0, 32))

  defp shown?(_, _, words), do: not String.starts_with?(words, "Not done")

  defp spans(words, facts), do: %Delivery{text: words, spans: Enum.flat_map(facts, & &1.spans)}
  defp visible(turn, rows), do: Seshat.house_readable(turn.resident_id, rows, audience(turn))

  defp audience(turn),
    do: Map.get(turn, :audience) || Kumbukumbu.audience("dyad", turn.resident_id)

  defp withheld(turn),
    do: "withheld_by_policy (decision #{Seshat.house_decision(turn.resident_id, audience(turn))})"

  defp deliver(turn, row, words, stage) do
    ref = row.citation || row.path
    note(turn, row.ledger_ref, row.labels, words, row[:decision])

    Toolkit.delivery_unit(
      words,
      ref,
      stage,
      Map.take(row, [:revision, :unit, :decision, :labels])
    )
  end

  defp note(turn, ref, labels, words, decision \\ nil),
    do:
      Kumbukumbu.note_read_labelled(
        turn.resident_id,
        Map.get(turn, :turn_ref),
        "read/" <> ref <> if(decision, do: "#" <> decision, else: ""),
        ref,
        labels,
        words
      )
end
