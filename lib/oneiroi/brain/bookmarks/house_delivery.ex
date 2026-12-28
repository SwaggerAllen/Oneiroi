defmodule Oneiroi.Brain.Bookmarks.HouseDelivery do
  @moduledoc """
  Attach facts and ledger inputs to delivered house words. A member reads
  the whole house in every turn (kumbukumbu/domains#3): nothing here
  withholds a read, a listing or a search line. What she read enters the
  turn's ledger with its house labels (kumbukumbu/retrieval#2), so the
  write that carries it is decided where it leaves.
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  def search(turn, found) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      lines = for hit <- found.results, line = search_line(hit, rows, turn), do: line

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
    # A hit whose unit moved since the search read it is no line.
    with %{} = row <- Enum.find(rows, &(&1.citation == hit.citation and &1.unit == hit.unit)) do
      state = if row.current, do: "current", else: "historical"

      drift = if hit[:drift], do: " · source #{hit.drift}", else: ""

      words =
        "#{row.citation || row.path} · #{row.kind} · #{row.author} · #{row.at} · #{state} #{hit.source}#{drift} #{hit.document} #{hit.draft}\n#{hit.snippet}"

      deliver(turn, row, words, :returned)
    end
  end

  def changes(turn, page) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      shown = for r <- rows, r.unit in page.units, do: r
      measured(turn, page.content, shown, &is_map/1, :read)
    end
  end

  def shelf(turn, shelf, render) do
    with {:ok, _, rows} <- Seshat.house_units(turn.resident) do
      listed = Enum.filter(rows, &(&1.kind != "reply"))
      words = render.(shelf)

      measured(
        turn,
        words,
        listed,
        fn r -> Enum.any?(shelf.threads ++ shelf.documents, &(&1.path == r.path)) end,
        :returned
      )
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

      if relevant == [] or historical?(doc, relevant),
        do: historical(turn, doc, words),
        else: measured(turn, words, relevant, &shown?(&1, doc, words), :read)
    end
  end

  defp historical?(%{kind: "thread"}, _), do: false
  defp historical?(doc, [r | _]), do: not String.contains?(doc.content, r.text)

  # An older revision, or a path with no unit: read whole in every turn,
  # unlabelled on the ledger, so a write carrying it past the house is
  # refused as unclassified (kumbukumbu/retrieval#2).
  defp historical(turn, doc, words) do
    note(turn, doc.cited_as || doc.path, [], words)
    Toolkit.delivery_stored(doc.content)

    Toolkit.delivery_unit(words, doc.cited_as || doc.path, :read, %{
      revision: doc.commit,
      page: true
    })
  end

  defp shown?(row, %{kind: "thread"}, words),
    do:
      String.trim(row.text) != "" and
        String.contains?(words, String.slice(String.trim(row.text), 0, 32))

  defp shown?(_, _, words), do: not String.starts_with?(words, "Not done")

  defp spans(words, facts), do: %Delivery{text: words, spans: Enum.flat_map(facts, & &1.spans)}

  # A unit is measured on the whole page it was shown on, header and foot
  # included: the span is the page's (`page: true`), and the unit's own
  # words are the record kept from it (brain/tools#10).
  defp deliver(turn, row, words, stage) do
    ref = row.citation || row.path
    note(turn, row.ledger_ref, row.labels, words)
    if is_binary(Map.get(row, :text)), do: Toolkit.delivery_stored(row.text)

    Toolkit.delivery_unit(
      words,
      ref,
      stage,
      row |> Map.take([:revision, :unit, :labels]) |> Map.put(:page, true)
    )
  end

  defp note(turn, ref, labels, words),
    do:
      Kumbukumbu.note_read_labelled(
        turn.resident_id,
        Map.get(turn, :turn_ref),
        "read/" <> ref,
        ref,
        labels,
        words
      )
end
