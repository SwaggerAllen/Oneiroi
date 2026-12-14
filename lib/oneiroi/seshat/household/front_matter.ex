defmodule Oneiroi.Seshat.Household.FrontMatter do
  @moduledoc """
  A household file's front matter read off its text: `{meta, body}`, the
  `key: value` lines between the opening `---` and the next, and the
  body after them. A leaf: `Household.Files` and the read model
  (`Household.Model`, seshat#162) both parse with it, and neither calls
  the other through it.
  """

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
end
