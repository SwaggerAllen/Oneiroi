defmodule Oneiroi.Brain.Library.DayPage do
  @moduledoc """
  Join rendered days to owner rows before pagination (seshat#181).
  A stale day or passage cannot establish which words are authorized.
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Journal.Journals
  alias Oneiroi.Seshat.Journal.Scenes
  alias Oneiroi.Seshat.Library.Index

  def journal(turn, day, entries) do
    allowed = admitted(turn, "journal", entries)
    parts = Journals.parts(turn.resident_id, day, allowed)
    {visible(turn, "journal/#{day}.md", "journal", day, parts), allowed}
  end

  def file(turn, %{kind: kind, path: path}, raw, purpose \\ :read) do
    day = path |> Path.basename() |> String.slice(0, 10)

    parts =
      case kind do
        "journal" -> Journals.file_parts(turn.resident_id, day, path)
        "scenes" -> Scenes.file_parts(turn.resident_id, day)
      end

    with [_ | _] <- parts,
         %{text: ^raw} <- render(kind, day, parts) do
      rows = for {row, _} <- parts, uniq: true, do: row
      allowed = admitted(turn, kind, rows)

      scope = if purpose == :search, do: {:index, turn.resident_id}, else: turn

      cond do
        allowed == rows ->
          visible(scope, path, kind, day, parts)

        allowed == [] ->
          nil

        kind == "journal" ->
          visible(
            scope,
            path,
            kind,
            day,
            Journals.parts(turn.resident_id, day, allowed)
          )

        true ->
          visible(scope, path, kind, day, allowed_parts(parts, allowed))
      end
    else
      _ -> nil
    end
  end

  # Validate the stored file first. Filter annotations before computing
  # delivery offsets, including on an otherwise fully admitted day.
  defp visible(scope, path, kind, day, parts) do
    scoped =
      Enum.map(parts, fn
        {row, words} -> {row, passage_words(scope, path, words)}
        words -> words
      end)

    render(kind, day, scoped)
  end

  defp passage_words({:index, id}, path, words), do: Seshat.day_index_passage(id, path, words)
  defp passage_words(turn, path, words), do: Seshat.day_passage(turn, path, words)

  defp allowed_parts(parts, allowed), do: for({r, _} = part <- parts, r in allowed, do: part)

  defp admitted(turn, kind, rows) do
    labelled = labels(turn.resident_id, kind, rows)
    for r <- Toolkit.read_access_admit(turn, labelled), do: r.row
  end

  defp labels(id, "journal", rows) do
    origins = Kumbukumbu.common_recall_labels(id, Enum.map(rows, & &1.turn_ref))

    for row <- rows do
      labels = List.wrap(row.labels) ++ List.wrap(origins[row.turn_ref])
      %{row: row, citation: "journal/#{row.day}/#{row.number}", labels: labels}
    end
  end

  defp labels(id, "scenes", rows) do
    ranges = Kumbukumbu.common_recall_scene_labels(id, rows)

    for row <- rows do
      %{
        row: row,
        citation: "scenes/#{row.day}/#{row.number}",
        labels: ranges[{row.from_turn, row.to_turn}]
      }
    end
  end

  defp render(kind, day, parts) do
    parts
    |> Enum.map(fn
      {row, words} ->
        Toolkit.delivery_unit(words, "#{kind}/#{day}/#{row.number}", :read, %{at: row.at})

      words ->
        words
    end)
    |> Toolkit.delivery_join()
  end

  # The index packs trimmed paragraphs and can split one long paragraph.
  # Walk all earlier chunks in order so identical words in distinct rows
  # remain distinct. Never infer a row from the passage's visible syntax.
  def passage(%Delivery{} = answer, ordinal, expected) do
    chunks = Index.chunk(answer.text, Config.fetch!(:seshat, :chunk_chars))

    if Enum.at(chunks, ordinal - 1) == expected do
      {pieces, _} =
        chunks
        |> Enum.take(ordinal)
        |> Enum.map_reduce(0, fn chunk, at ->
          {parts, next} =
            chunk |> String.split("\n\n") |> Enum.map_reduce(at, &locate(answer, &1, &2))

          {Toolkit.delivery_join(parts, "\n\n"), next}
        end)

      last = List.last(pieces)

      spans =
        for {a, b, t, _, e} <- last.spans, do: {a, b, t, :hit, Map.put(e, :passage, ordinal)}

      %{last | spans: spans}
    end
  end

  defp locate(answer, words, at) do
    {start, size} = :binary.match(answer.text, words, scope: {at, byte_size(answer.text) - at})
    {Toolkit.delivery_bytes(answer, start, words), start + size}
  end
end
