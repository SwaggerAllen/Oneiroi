defmodule Oneiroi.Apsu.Docs.Subsystems do
  @moduledoc """
  A split system's subsystem list (apsu#91): the lines between a top
  file's `<!-- oneiroi:subsystems -->` and `<!-- /oneiroi:subsystems -->`
  markers, one a subsystem, rendered from each subsystem file's front
  matter `scope:` by `mix oneiroi.spec`, never written by hand. The
  `docs` check fails while the block is not the render.

  A line is `- **<name>**: <scope>` and then its file, in backticks and
  parentheses (`systems/<system>/<name>.md`), in name order, so a session in another system reads the list and opens the
  one subsystem it needs, and a reader that has only the top file (a
  decision citation's follow, seshat#169) finds the files from it.

  Pure: text in, text out.
  """

  alias Oneiroi.Apsu.Docs.Tree

  @open "<!-- oneiroi:subsystems -->"
  @close "<!-- /oneiroi:subsystems -->"
  @file_ref ~r/\(`(systems\/[a-z][a-z0-9-]*[a-z0-9]\/[a-z](?:[a-z0-9_-]*[a-z0-9])?\.md)`\)\s*$/

  @typedoc "A subsystem as its file states it: its namespace (`sunna/queue`) and its one-line scope."
  @type entry :: %{ns: String.t(), scope: String.t()}

  @doc "The opening marker."
  @spec open() :: String.t()
  def open, do: @open

  @doc "The closing marker."
  @spec close() :: String.t()
  def close, do: @close

  @doc "The subsystem list's lines for the entries, in name order."
  @spec render([entry()]) :: String.t()
  def render(entries) do
    entries
    |> Enum.sort_by(& &1.ns)
    |> Enum.map_join("\n", fn %{ns: ns, scope: scope} ->
      [_system, name] = String.split(ns, "/", parts: 2)
      "- **#{name}**: #{scope} (`#{Tree.doc_file(ns)}`)"
    end)
  end

  @doc """
  The block's lines as written, between its markers: `{:ok, text,
  line}` (`line` the opening marker's), `:none` without markers, or
  `{:error, line, why}` for an opening marker without its close or a
  second block.
  """
  @spec block(String.t()) ::
          {:ok, String.t(), pos_integer()} | :none | {:error, pos_integer(), String.t()}
  def block(text) do
    lines = Tree.lines(text)
    opens = for {l, n} <- lines, String.trim(l) == @open, do: n
    closes = for {l, n} <- lines, String.trim(l) == @close, do: n

    case {opens, closes} do
      {[], []} ->
        :none

      {[from], [to]} when to > from ->
        inner =
          lines
          |> Enum.filter(fn {_l, n} -> n > from and n < to end)
          |> Enum.map_join("\n", &elem(&1, 0))

        {:ok, inner, from}

      {[from | _], _closes} ->
        {:error, from, "a subsystem list needs one #{@open} line and one #{@close} line after it"}

      {[], [to | _]} ->
        {:error, to, "a #{@close} line with no #{@open} line before it"}
    end
  end

  @doc """
  The text with its block replaced by the entries' render: `{:ok,
  text}`, or `{:missing, why}` when it has no block to render into.
  """
  @spec render_into(String.t(), [entry()]) :: {:ok, String.t()} | {:missing, String.t()}
  def render_into(text, entries) do
    case block(text) do
      {:ok, _inner, from} ->
        lines = Tree.lines(text)
        {before, [_open | rest]} = Enum.split_while(lines, fn {_l, n} -> n != from end)
        {_inner, after_it} = Enum.split_while(rest, fn {l, _n} -> String.trim(l) != @close end)
        body = if entries == [], do: [], else: [render(entries)]

        {:ok,
         Enum.join(
           Enum.map(before, &elem(&1, 0)) ++ [@open] ++ body ++ Enum.map(after_it, &elem(&1, 0)),
           "\n"
         )}

      :none ->
        {:missing, "has subsystem files and no #{@open} block to render their list into"}

      {:error, line, why} ->
        {:missing, "line #{line}: #{why}"}
    end
  end

  @doc """
  The text with a block holding the entries' render, added before its
  first `## ` heading (or at its end) when it has none: what the split
  writes into a top file (`mix oneiroi.docs.split`).
  """
  @spec ensure(String.t(), [entry()]) :: String.t()
  def ensure(text, entries) do
    case render_into(text, entries) do
      {:ok, rendered} ->
        rendered

      {:missing, _why} ->
        block = "## Subsystems\n\n#{@open}\n#{render(entries)}\n#{@close}\n"
        lines = String.split(text, "\n")

        case Enum.split_while(lines, &(not String.starts_with?(&1, "## "))) do
          {all, []} -> String.trim_trailing(Enum.join(all, "\n")) <> "\n\n" <> block
          {head, rest} -> Enum.join(head, "\n") <> block <> "\n" <> Enum.join(rest, "\n")
        end
    end
  end

  @doc "The subsystem files a top file's block names, in its order (`systems/sunna/queue.md`)."
  @spec files(String.t()) :: [String.t()]
  def files(text) do
    case block(text) do
      {:ok, inner, _line} ->
        for line <- String.split(inner, "\n"),
            [_all, path] <- [Regex.run(@file_ref, line)],
            do: path

      _none ->
        []
    end
  end
end
