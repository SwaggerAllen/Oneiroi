defmodule Oneiroi.Apsu.Docs.Tree do
  @moduledoc """
  What the `docs` check reads out of the documents (apsu#37), each read
  as the literal form the documents are written in.

    * A doc's file map: front matter opened and closed by `---` lines,
      a `paths:` key, then one `  - <glob>` a line, or `paths: []`.
    * A doc's decision ids: a heading opening with `#<n>` (`## #1 Owns`)
      or a bold list item opening with one (`- **#3 ...**`), the two
      forms `systems/*.md` and `screens/*.md` number their rules in
      (conventions §14). A subsystem file (`systems/<system>/<name>.md`,
      apsu#91) also heads a legacy decision moved into it with its
      qualified id (`- **sunna#80 ...**`), and its bare `#<n>` is its
      own namespace's (`sunna/queue#<n>`): `decision_refs/2`.
    * Which kind of system doc a path is (`doc_path/1`, apsu#91): a top
      file, a subsystem file, a `.reasons.md` sibling or an appendix.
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
  # A decision's opening with its id qualified or bare (apsu#91): the
  # qualifier a system's name, or a system's and a subsystem's.
  @namespace "[a-z][a-z0-9-]*[a-z0-9](?:\\/[a-z](?:[a-z0-9_-]*[a-z0-9])?)?"
  @heading_ref Regex.compile!("^\\s*#+\\s+(#{@namespace})?#(\\d+)\\b")
  @item_ref Regex.compile!("^\\s*(?:[-*]\\s+)?\\*\\*(#{@namespace})?#(\\d+)\\b")
  # The appendices a system keeps beside its docs (apsu#91): a
  # `.families.md` file, and brain's tool tables until brain's split
  # names them `systems/brain/tools.families.md`.
  @appendices ["systems/brain/tool-families.md"]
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

  @typedoc "A decision's id: its namespace (`sunna`, `sunna/queue`) and its number."
  @type ref :: {String.t(), pos_integer()}

  @doc """
  Every decision a system doc defines, by its ref, with the lines it is
  defined on (apsu#91). `ns` is the doc's own namespace: a top file's is
  its system (`sunna`), a subsystem file's its system and its name
  (`sunna/queue`). A bare `#<n>` opening is `{ns, n}`. A top file reads
  only the bare form, as it always has; a subsystem file also reads an
  opening qualified with its system (a legacy id, `{"sunna", 80}`) or
  with its own namespace. Any other qualified opening defines nothing
  (`foreign_ids/2` names it).
  """
  @spec decision_refs(String.t(), String.t()) :: %{ref() => [pos_integer()]}
  def decision_refs(text, ns) do
    text
    |> openings()
    |> Enum.flat_map(fn {qualifier, n, line} ->
      case own(qualifier, ns) do
        nil -> []
        owner -> [{{owner, n}, line}]
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The openings of a subsystem file qualified with a namespace that is
  neither its system's nor its own, each `{qualified id, line}`: a
  decision is never filed in another system's namespace (apsu#91). A top
  file reads none, since it reads no qualified opening at all.
  """
  @spec foreign_ids(String.t(), String.t()) :: [{String.t(), pos_integer()}]
  def foreign_ids(text, ns) do
    for {qualifier, n, line} <- openings(text),
        is_binary(qualifier),
        String.contains?(ns, "/"),
        own(qualifier, ns) == nil,
        do: {"#{qualifier}##{n}", line}
  end

  defp openings(text) do
    text
    |> lines()
    |> Enum.flat_map(fn {line, n} ->
      case Regex.run(@heading_ref, line) || Regex.run(@item_ref, line) do
        [_all, "", id] -> [{nil, String.to_integer(id), n}]
        [_all, qualifier, id] -> [{qualifier, String.to_integer(id), n}]
        nil -> []
      end
    end)
  end

  # Whose namespace an opening's qualifier names in the doc `ns`: a bare
  # id the doc's own; in a subsystem file, its system's or its own.
  defp own(nil, ns), do: ns

  defp own(qualifier, ns) do
    if String.contains?(ns, "/") and qualifier in [ns, system_of(ns)], do: qualifier
  end

  @doc "The system a namespace belongs to: `sunna` for `sunna` and `sunna/queue` alike."
  @spec system_of(String.t()) :: String.t()
  def system_of(ns), do: ns |> String.split("/", parts: 2) |> hd()

  @doc """
  What a path under `systems/` is (apsu#91): `{:top, system}` for
  `systems/<system>.md`, `{:sub, "<system>/<name>"}` for a subsystem
  file `systems/<system>/<name>.md`, `:reasons` for a `.reasons.md`
  sibling of either, `:appendix` for a `.families.md` appendix (and
  brain's tool tables until its split renames them), and `nil` for
  anything else (the README, a deeper path, a file that is no `.md`).
  """
  @spec doc_path(String.t()) ::
          {:top, String.t()} | {:sub, String.t()} | :reasons | :appendix | nil
  def doc_path(path) do
    cond do
      Path.extname(path) != ".md" -> nil
      String.ends_with?(path, ".reasons.md") and doc_path(reasons_doc(path)) != nil -> :reasons
      String.ends_with?(path, ".families.md") or path in @appendices -> appendix(path)
      true -> doc_kind(Path.split(path))
    end
  end

  defp reasons_doc(path), do: String.replace_suffix(path, ".reasons.md", ".md")

  defp appendix(path), do: if(length(Path.split(path)) == 3, do: :appendix)

  defp doc_kind(["systems", "README.md"]), do: nil
  defp doc_kind(["systems", file]), do: {:top, Path.basename(file, ".md")}

  defp doc_kind(["systems", system, file]),
    do: {:sub, system <> "/" <> Path.basename(file, ".md")}

  defp doc_kind(_other), do: nil

  @doc "A namespace's doc: `systems/sunna.md`, `systems/sunna/queue.md`."
  @spec doc_file(String.t()) :: String.t()
  def doc_file(ns), do: "systems/#{ns}.md"

  @doc "A namespace's reasons sibling: `systems/sunna.reasons.md`, `systems/sunna/queue.reasons.md`."
  @spec reasons_file(String.t()) :: String.t()
  def reasons_file(ns), do: "systems/#{ns}.reasons.md"

  @doc """
  A scalar key of a doc's front matter (`scope: ...`, `legacy: 268`),
  its value trimmed with its line: `{:ok, value, line}`, or `:none`.
  """
  @spec front(String.t(), String.t()) :: {:ok, String.t(), pos_integer()} | :none
  def front(text, key) do
    with [{"---", 1} | rest] <- lines(text),
         {line, n} <-
           rest
           |> Enum.take_while(&(elem(&1, 0) != "---"))
           |> Enum.find(fn {line, _n} -> String.starts_with?(line, key <> ":") end) do
      {:ok, line |> String.replace_prefix(key <> ":", "") |> String.trim(), n}
    else
      _none -> :none
    end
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
