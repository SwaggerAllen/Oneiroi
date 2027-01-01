defmodule Oneiroi.Seshat.Library.MessageSections do
  @moduledoc """
  Correspondence as stored (seshat/library#26, #27, #32). Offsets are
  byte offsets, starting at the separator and stopping just past the body.
  The same spans tell the citation rewrites which bytes to keep.
  """

  alias Oneiroi.Seshat.Library.MessageTime

  @separator "\n---\n\n"
  @marker "<!-- oneiroi:message"
  @boundary ~r/\n---\n\n(?:<!-- oneiroi:message|## Pasted \d{4}-\d\d-\d\d \d\d:\d\d UTC(?=\n|\z))/
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  @doc "Read up to the first bad marker, never searching a message body for a boundary."
  def parse(content), do: scan(content, 0, [])

  defp scan(content, offset, sections) do
    case Regex.run(@boundary, content, offset: offset, return: :index) do
      nil ->
        finish(sections, byte_size(content), nil)

      [{start, size}] ->
        line = start + byte_size(@separator)

        case tail(content, line) do
          @marker <> _ -> read_message(content, sections, start, line)
          "## Pasted " <> stamp -> read_legacy(content, sections, start, start + size, stamp)
        end
    end
  end

  defp read_legacy(
         content,
         sections,
         start,
         next,
         <<day::binary-size(10), " ", time::binary-size(5), _::binary>>
       ) do
    case MessageTime.normalize(day <> "T" <> time <> "Z") do
      {:ok, written} ->
        legacy = %{start: start, stop: nil, section: nil, key: MessageTime.instant(written)}
        scan(content, next, [legacy | close_legacy(sections, start)])

      :invalid ->
        scan(content, next, sections)
    end
  end

  defp read_message(content, sections, start, line) do
    with [marker, rest] <- :binary.split(tail(content, line), "\n"),
         {section, bytes} <- decode(marker),
         <<body::binary-size(bytes), after_body::binary>> <- rest,
         true <- boundary?(after_body) do
      stop = byte_size(content) - byte_size(after_body)

      message = %{
        start: start,
        stop: stop,
        section: section,
        key: MessageTime.instant(section.written),
        body: body
      }

      scan(content, stop, [message | close_legacy(sections, start)])
    else
      _ ->
        number = length(:binary.matches(binary_part(content, 0, line), "\n")) + 1
        finish(sections, start, %{offset: line, line: number})
    end
  end

  defp tail(content, offset), do: binary_part(content, offset, byte_size(content) - offset)
  defp boundary?(@separator <> _), do: true
  defp boundary?(rest), do: whitespace?(rest)
  defp whitespace?(rest), do: Regex.match?(~r/\A[ \t\r\n]*\z/, rest)

  # A legacy body, unlike a message body, ends at the next recognized boundary.
  defp close_legacy([%{stop: nil} = last | rest], stop), do: [%{last | stop: stop} | rest]
  defp close_legacy(sections, _stop), do: sections

  defp finish(sections, stop, bad),
    do: %{sections: sections |> close_legacy(stop) |> Enum.reverse(), bad: bad}

  defp decode(line) do
    with [json] <- Regex.run(~r/\A<!-- oneiroi:message (.*) -->\z/, line, capture: :all_but_first),
         {:ok, %Jason.OrderedObject{values: pairs}} <-
           Jason.decode(json, objects: :ordered_objects),
         [
           {"v", 1},
           {"id", id},
           {"from", from},
           {"written", written},
           {"added", added},
           {"bytes", bytes}
         ] <- pairs,
         true <- valid_id?(id) and valid_from?(from) and valid_bytes?(bytes),
         true <- is_binary(written) and is_binary(added),
         {:ok, ^written} <- MessageTime.normalize(written),
         {:ok, ^added} <- MessageTime.normalize(added),
         true <- String.ends_with?(added, "+00:00") do
      {%{id: id, from: from, written: written, added: added}, bytes}
    else
      _ -> :invalid
    end
  end

  defp valid_id?(id), do: is_binary(id) and Regex.match?(@uuid, id)

  defp valid_from?(from),
    do: is_binary(from) and String.trim(from) != "" and not String.contains?(from, ["\n", "\r"])

  defp valid_bytes?(bytes), do: is_integer(bytes) and bytes >= 0

  @doc "The id check comes before duplicate, taken and placement, even on a confirmed submission."
  def lookup(content, parsed, message) do
    case Enum.split_while(parsed.sections, &(&1.section == nil or &1.section.id != message.id)) do
      {_, [found | following]} -> compare(found.section, found.body, message, position(following))
      {_, []} -> lookup_tail(content, parsed.bad, message)
    end
  end

  defp lookup_tail(_content, nil, _message), do: :new

  # Past a broken marker we have no boundaries to trust. Any exact marker
  # holding this id counts, even when we cannot recover its body to compare.
  defp lookup_tail(content, bad, message) do
    rest = tail(content, bad.offset)

    ~r/^<!-- oneiroi:message .* -->$/m
    |> Regex.scan(rest, return: :index)
    |> Enum.find_value(:new, fn [{start, size}] ->
      case decode(binary_part(rest, start, size)) do
        {%{id: id} = section, bytes} when id == message.id ->
          body = body_after(tail(rest, start + size), bytes)
          compare(section, body, message, hand_edited(bad))

        _ ->
          nil
      end
    end)
  end

  defp body_after(rest, bytes) do
    case rest do
      <<"\n", body::binary-size(bytes), _::binary>> -> body
      _ -> nil
    end
  end

  defp compare(section, body, message, placement) do
    if section.from == message.from and section.written == message.written and
         words(body) == {message.link, message.text},
       do: {:replay, section, placement},
       else: {:used, section}
  end

  @doc "The first matching message within a day either way, ignoring its link."
  def duplicate(parsed, message) do
    key = MessageTime.instant(message.written)

    Enum.find_value(parsed.sections, fn entry ->
      if entry.section != nil and entry.section.from == message.from and
           abs(entry.key - key) <= 86_400 and
           match?({_, text} when text == message.text, words(entry.body)),
         do: entry.section
    end)
  end

  # Only the link and the words are read from the body. The marker
  # supplies the author and dates, even if the visible heading changed.
  defp words(nil), do: nil

  defp words(body) do
    case Regex.run(~r/\A[^\n]*\n(?:([^\n]+)\n)?\n(.*)\n\n<sub>added [^\n]*<\/sub>\n\z/s, body) do
      [_, link, text] -> {link, text}
      _ -> nil
    end
  end

  @doc "Insert the section in one splice, returning its exact span to the document write."
  def insert(content, parsed, message) do
    {offset, newline, placement} = place(content, parsed, MessageTime.instant(message.written))
    section = build(message)
    <<left::binary-size(offset), right::binary>> = content
    {left <> newline <> section <> right, placement, offset + byte_size(newline), section}
  end

  defp place(content, %{bad: %{} = bad}, _key), do: append(content, hand_edited(bad))

  defp place(content, %{sections: sections}, key) do
    case Enum.drop_while(sections, &(&1.key <= key)) do
      [first | _] = later -> {first.start, "", position(later)}
      [] -> at_end(content, List.last(sections))
    end
  end

  defp at_end(content, %{section: %{}, stop: stop}) do
    if whitespace?(tail(content, stop)),
      do: {stop, "", position([])},
      else: append(content, position([]))
  end

  defp at_end(content, _other), do: append(content, position([]))

  defp append(content, placement) do
    newline = if String.ends_with?(content, "\n"), do: "", else: "\n"
    {byte_size(content), newline, placement}
  end

  defp position([]), do: %{at: "end"}
  defp position(later), do: %{at: "between", later: length(later)}
  defp hand_edited(bad), do: %{at: "end", reason: "unparseable", line: bad.line}

  @doc "The exact bytes of an insertion, also used to identify it on resend."
  def build(message) do
    link = if message.link == "", do: "", else: message.link <> "\n"
    offset = binary_part(message.written, 19, 6)

    body =
      "## #{message.from} · #{minute(message.written)} #{offset}\n" <>
        link <>
        "\n#{message.text}\n\n<sub>added #{minute(message.added)} UTC by #{message.witness}</sub>\n"

    json =
      Jason.OrderedObject.new(
        v: 1,
        id: message.id,
        from: message.from,
        written: message.written,
        added: message.added,
        bytes: byte_size(body)
      )
      |> Jason.encode!()
      |> String.replace("<", "\\u003c")
      |> String.replace(">", "\\u003e")
      |> String.replace("&", "\\u0026")

    @separator <> @marker <> " " <> json <> " -->\n" <> body
  end

  defp minute(stored), do: binary_part(stored, 0, 16) |> String.replace("T", " ")

  @doc "Verify the new span and reparse every old section before writing (seshat/library#26)."
  def verify(old, content, offset, section) do
    size = byte_size(section)

    with <<left::binary-size(offset), ^section::binary-size(size), right::binary>> <- content,
         %{bad: nil, sections: [%{section: %{}, stop: ^size}]} <- parse(section),
         true <- left <> right == old or (right == "" and left == old <> "\n") do
      unchanged?(parse(old), content, offset, size)
    else
      _ -> false
    end
  end

  defp unchanged?(%{bad: %{}}, _content, _offset, _size), do: true

  defp unchanged?(old, content, offset, size) do
    %{sections: sections, bad: bad} = parse(content)
    {inserted, kept} = Enum.split_with(sections, &(&1.start == offset))

    is_nil(bad) and match?([%{stop: stop}] when stop == offset + size, inserted) and
      length(old.sections) == length(kept) and
      Enum.zip_reduce(old.sections, kept, true, fn before, after_entry, same ->
        same and same_span?(before, after_entry, offset, size)
      end)
  end

  # Only a legacy section at physical EOF can gain a byte: the newline
  # required before the separator in a document that ended without one.
  defp same_span?(before, after_entry, offset, size) do
    shift = if before.start < offset, do: 0, else: size
    newline = before.section == nil and before.stop + 1 == offset and after_entry.stop == offset

    before.start + shift == after_entry.start and
      (before.stop + shift == after_entry.stop or newline)
  end
end
