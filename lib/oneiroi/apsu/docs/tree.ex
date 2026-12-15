defmodule Oneiroi.Apsu.Docs.Tree do
  @moduledoc """
  What the `docs` check reads out of the documents (apsu#37), each read
  as the literal form the documents are written in.

    * A doc's file map: front matter opened and closed by `---` lines,
      a `paths:` key, then one `  - <glob>` a line, or `paths: []`.
    * A doc's decision ids: a heading opening with `#<n>` (`## #1 Owns`)
      or a bold list item opening with one (`- **#3 ...**`), the two
      forms `systems/*.md` and `screens/*.md` number their rules in
      (conventions §14).
    * A fenced block by its info string (`oneiroi:unowned`), one entry a
      line, as the `gates` check reads `oneiroi:gates`.
    * The spec's section numbers, off its headings (`### 6.3 memory`),
      and each numbered heading with its words, level, line and body
      (apsu#71): the one section reader the `docs` check, a section
      citation's write check and its follow all read through.

  Pure: text in, data out. The check reads the files.
  """

  @heading_id ~r/^\s*#+\s+#(\d+)\b/
  @item_id ~r/^\s*(?:[-*]\s+)?\*\*#(\d+)\b/
  @section ~r/^(#+)\s+(\d+(?:\.\d+)*)[.\s](.*)$/
  @heading ~r/^(#+)\s/

  @doc """
  The `paths:` entries of a doc's front matter, each with its line:
  `{:ok, [{glob, line}]}`, `:none` without front matter or a `paths:`
  key, or `{:error, line, why}` for a key it cannot read.
  """
  @spec paths(String.t()) ::
          {:ok, [{String.t(), pos_integer()}]} | :none | {:error, pos_integer(), String.t()}
  def paths(text) do
    case lines(text) do
      [{"---", 1} | rest] -> rest |> Enum.take_while(&(elem(&1, 0) != "---")) |> paths_key()
      _no_front_matter -> :none
    end
  end

  defp paths_key(front) do
    case Enum.drop_while(front, fn {line, _n} -> not String.starts_with?(line, "paths:") end) do
      [] ->
        :none

      [{"paths: []", _n} | _rest] ->
        {:ok, []}

      [{"paths:", _n} | rest] ->
        {:ok, items(rest)}

      [{_other, n} | _rest] ->
        {:error, n, "a paths: key it cannot read (a list of `  - <glob>` lines, or [])"}
    end
  end

  defp items(rest) do
    rest
    |> Enum.take_while(fn {line, _n} -> String.starts_with?(line, " ") end)
    |> Enum.flat_map(fn {line, n} ->
      case Regex.run(~r/^\s+-\s+(\S+)\s*$/, line) do
        [_all, glob] -> [{glob, n}]
        nil -> []
      end
    end)
  end

  @doc "Every decision id a doc defines, with the lines it is defined on."
  @spec decision_ids(String.t()) :: %{pos_integer() => [pos_integer()]}
  def decision_ids(text) do
    text
    |> lines()
    |> Enum.flat_map(fn {line, n} ->
      case Regex.run(@heading_id, line) || Regex.run(@item_id, line) do
        [_all, id] -> [{String.to_integer(id), n}]
        nil -> []
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc "The entries of the fenced block opened by ```` ```<info> ````, `nil` if there is none."
  @spec fenced(String.t(), String.t()) :: [{String.t(), pos_integer()}] | nil
  def fenced(text, info) do
    case Enum.drop_while(lines(text), fn {line, _n} -> String.trim(line) != "```" <> info end) do
      [] ->
        nil

      [_open | rest] ->
        rest
        |> Enum.take_while(fn {line, _n} -> String.trim(line) != "```" end)
        |> Enum.map(fn {line, n} -> {String.trim(line), n} end)
        |> Enum.reject(fn {line, _n} -> line == "" end)
    end
  end

  @typedoc """
  A numbered heading (apsu#71): its number as written, its words (the
  text after the number and the `.` or space that ends it, trimmed), its
  level (its count of `#`), its line, and its body's first and last
  lines (`body_from > body_to` for an empty body).
  """
  @type heading :: %{
          number: String.t(),
          words: String.t(),
          level: pos_integer(),
          line: pos_integer(),
          body_from: pos_integer(),
          body_to: non_neg_integer()
        }

  @doc "The spec's section numbers, as written in its headings: `section_headings/1`'s, so the `docs` check reads the one reader."
  @spec sections(String.t()) :: MapSet.t(String.t())
  def sections(text), do: text |> section_headings() |> MapSet.new(& &1.number)

  @doc """
  Every numbered heading of a text, in document order (apsu#71), off
  `lines/1` (fenced lines included, as they always were). A body runs
  from the line after its heading to the line before the next heading,
  numbered or not, whose level is no greater, or to the end, so its
  subsections are inside it.
  """
  @spec section_headings(String.t()) :: [heading()]
  def section_headings(text) do
    lines = lines(text)
    last = length(lines)

    headings =
      for {line, n} <- lines,
          [_all, hashes] <- [Regex.run(@heading, line)],
          do: {n, String.length(hashes), Regex.run(@section, line)}

    headings
    |> Enum.with_index()
    |> Enum.flat_map(fn {heading, i} -> numbered(heading, Enum.drop(headings, i + 1), last) end)
  end

  defp numbered({_n, _level, nil}, _after, _last), do: []

  defp numbered({n, level, [_all, _hashes, number, words]}, after_it, last) do
    ends = Enum.find_value(after_it, last, fn {m, l, _s} -> if l <= level, do: m - 1 end)

    [
      %{
        number: number,
        words: String.trim(words),
        level: level,
        line: n,
        body_from: n + 1,
        body_to: ends
      }
    ]
  end

  @doc """
  Which headings carry a number (apsu#71): `:none`, `{:one, heading}`,
  or `{:many, headings}` in document order, never one picked of them.
  """
  @spec section_at(String.t(), String.t()) ::
          :none | {:one, heading()} | {:many, [heading()]}
  def section_at(text, number) do
    case Enum.filter(section_headings(text), &(&1.number == number)) do
      [] -> :none
      [one] -> {:one, one}
      many -> {:many, many}
    end
  end

  @doc "A section's heading line and its body, as the text has them."
  @spec section_text(String.t(), heading()) :: String.t()
  def section_text(text, %{line: line, body_to: to}) do
    text
    |> lines()
    |> Enum.filter(fn {_l, n} -> n >= line and n <= to end)
    |> Enum.map_join("\n", &elem(&1, 0))
    |> String.trim_trailing()
  end

  @doc "The text's lines, each with its number."
  @spec lines(String.t()) :: [{String.t(), pos_integer()}]
  def lines(text), do: text |> String.split(["\r\n", "\n"]) |> Enum.with_index(1)
end
