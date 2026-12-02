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
    * The spec's section numbers, off its headings (`### 6.3 memory`).

  Pure: text in, data out. The check reads the files.
  """

  @heading_id ~r/^\s*#+\s+#(\d+)\b/
  @item_id ~r/^\s*(?:[-*]\s+)?\*\*#(\d+)\b/
  @section ~r/^#+\s+(\d+(?:\.\d+)*)[.\s]/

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

  @doc "The spec's section numbers, as written in its headings."
  @spec sections(String.t()) :: MapSet.t(String.t())
  def sections(text) do
    for {line, _n} <- lines(text),
        [_all, number] <- [Regex.run(@section, line)],
        into: MapSet.new() do
      number
    end
  end

  @doc "The text's lines, each with its number."
  @spec lines(String.t()) :: [{String.t(), pos_integer()}]
  def lines(text), do: text |> String.split(["\r\n", "\n"]) |> Enum.with_index(1)
end
