defmodule Oneiroi.Seshat.Words.FrontMatter do
  @moduledoc """
  A house file's front matter (seshat#59): `{meta, body}` read off its
  text, the `key: value` lines between the opening `---` and the next
  and the body after them, and the same shape written back. Pure: the
  files, the read model (seshat#162) and its projector all parse with it.
  """

  alias Oneiroi.Seshat.Words.Values

  @doc "The front matter and body of a file's text; `{%{}, text}` when it has none."
  @spec parse(String.t()) :: {%{optional(String.t()) => String.t()}, String.t()}
  def parse("---\n" <> rest) do
    case String.split(rest, "\n---\n", parts: 2) do
      [head, body] ->
        meta = head |> String.split("\n", trim: true) |> Enum.flat_map(&meta_line/1) |> Map.new()
        {meta, String.trim_leading(body, "\n")}

      _ ->
        {%{}, rest}
    end
  end

  def parse(text), do: {%{}, text}

  defp meta_line(line) do
    case String.split(line, ": ", parts: 2) do
      [k, v] -> [{k, v}]
      _ -> []
    end
  end

  @doc "A file's text from its front matter, in the order given, each value on one line, and its body."
  @spec render(Enumerable.t({term(), term()}), String.t()) :: String.t()
  def render(meta, body) do
    lines = Enum.map_join(meta, "\n", fn {k, v} -> "#{k}: #{Values.one_line(v)}" end)
    "---\n#{lines}\n---\n\n#{String.trim_trailing(body)}\n"
  end
end
