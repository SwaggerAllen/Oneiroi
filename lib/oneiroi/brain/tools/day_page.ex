defmodule Oneiroi.Brain.Tools.DayPage do
  @moduledoc """
  Join rendered days to owner rows before pagination (seshat#179).
  A stale day or passage cannot establish which words are authorized.
  """

  alias Oneiroi.Brain.Delivery
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Seshat

  def journal(turn, day, entries) do
    allowed = admitted(turn, "journal", entries)
    parts = Seshat.Journals.parts(turn.resident_id, day, allowed)
    {render("journal", day, parts), allowed}
  end

  def file(turn, %{kind: kind, path: path}, raw) do
    day = path |> Path.basename() |> String.slice(0, 10)

    parts =
      case kind do
        "journal" -> Seshat.Journals.file_parts(turn.resident_id, day, path)
        "scenes" -> Seshat.Scenes.file_parts(turn.resident_id, day)
      end

    with [_ | _] <- parts,
         %{text: ^raw} = answer <- render(kind, day, parts) do
      rows = for {row, _} <- parts, uniq: true, do: row
      allowed = admitted(turn, kind, rows)

      cond do
        allowed == rows ->
          answer

        allowed == [] ->
          nil

        kind == "journal" ->
          render(kind, day, Seshat.Journals.parts(turn.resident_id, day, allowed))

        true ->
          render(kind, day, allowed_parts(parts, allowed))
      end
    else
      _ -> nil
    end
  end

  defp allowed_parts(parts, allowed), do: for({r, _} = part <- parts, r in allowed, do: part)

  defp admitted(turn, kind, rows) do
    id = turn.resident_id
    room = Kumbukumbu.domain_now(id, turn.session_key)
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)
    labelled = labels(id, kind, rows)
    for r <- CommonRecall.admit(id, labelled, room, audience), do: r.row
  end

  defp labels(id, "journal", rows) do
    origins = CommonRecall.labels(id, Enum.map(rows, & &1.turn_ref))

    for row <- rows do
      labels = List.wrap(row.labels) ++ List.wrap(origins[row.turn_ref])
      %{row: row, citation: "journal/#{row.day}/#{row.number}", labels: labels}
    end
  end

  defp labels(id, "scenes", rows) do
    ranges = CommonRecall.scene_labels(id, rows)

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
      {row, words} -> Delivery.unit(words, "#{kind}/#{day}/#{row.number}", :read, %{at: row.at})
      words -> words
    end)
    |> Delivery.join()
  end

  # The index packs trimmed paragraphs and can split one long paragraph.
  # Walk all earlier chunks in order so identical words in distinct rows
  # remain distinct. Never infer a row from the passage's visible syntax.
  def passage(%Delivery{} = answer, ordinal, expected) do
    chunks = Seshat.Index.chunk(answer.text, Config.fetch!(:seshat, :chunk_chars))

    if Enum.at(chunks, ordinal - 1) == expected do
      {pieces, _} =
        chunks
        |> Enum.take(ordinal)
        |> Enum.map_reduce(0, fn chunk, at ->
          {parts, next} =
            chunk |> String.split("\n\n") |> Enum.map_reduce(at, &locate(answer, &1, &2))

          {Delivery.join(parts, "\n\n"), next}
        end)

      last = List.last(pieces)

      spans =
        for {a, b, t, _, e} <- last.spans, do: {a, b, t, :hit, Map.put(e, :passage, ordinal)}

      %{last | spans: spans}
    end
  end

  defp locate(answer, words, at) do
    {start, size} = :binary.match(answer.text, words, scope: {at, byte_size(answer.text) - at})
    {Delivery.bytes(answer, start, words), start + size}
  end
end
