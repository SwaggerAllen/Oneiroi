defmodule Oneiroi.Apsu.Docs.Glob do
  @moduledoc """
  A file map's glob, matched against a path rather than the disk
  (apsu#37).

  The `docs` check asks which file maps claim each file git tracks, so it
  matches paths it already has instead of walking the tree: `Path.wildcard/2`
  over `client/**` walks `node_modules`, and a walk sees ignored files a
  map need not claim. The grammar is the one the maps are written in:
  `**` crosses directories (`lib/x/**` is everything under `lib/x`, and
  `a/**/b` takes zero or more directories between), `*` and `?` stay
  inside one, `[0-9]` is a class and `{a,b}` an alternative.

  A glob with none of those characters is a literal, a path named
  exactly, and a literal claim is narrower than a glob's
  (systems/README.md).
  """

  @doc "The compiled matcher for `glob`."
  @spec compile(String.t()) :: Regex.t()
  def compile(glob) do
    Regex.compile!("\\A" <> convert(String.graphemes(glob), 0, []) <> "\\z")
  end

  @doc "Whether `glob` names one path exactly."
  @spec literal?(String.t()) :: boolean()
  def literal?(glob), do: not String.contains?(glob, ["*", "?", "[", "{"])

  defp convert([], _depth, acc), do: acc |> Enum.reverse() |> Enum.join()
  defp convert(["*", "*", "/" | rest], depth, acc), do: convert(rest, depth, ["(?:.*/)?" | acc])
  defp convert(["*", "*" | rest], depth, acc), do: convert(rest, depth, [".*" | acc])
  defp convert(["*" | rest], depth, acc), do: convert(rest, depth, ["[^/]*" | acc])
  defp convert(["?" | rest], depth, acc), do: convert(rest, depth, ["[^/]" | acc])
  defp convert(["{" | rest], depth, acc), do: convert(rest, depth + 1, ["(?:" | acc])
  defp convert(["}" | rest], depth, acc) when depth > 0, do: convert(rest, depth - 1, [")" | acc])
  defp convert(["," | rest], depth, acc) when depth > 0, do: convert(rest, depth, ["|" | acc])

  defp convert(["[" | rest], depth, acc) do
    case Enum.split_while(rest, &(&1 != "]")) do
      {class, ["]" | after_class]} when class != [] ->
        convert(after_class, depth, ["[" <> class_body(class) <> "]" | acc])

      _unclosed ->
        convert(rest, depth, [Regex.escape("[") | acc])
    end
  end

  defp convert([char | rest], depth, acc), do: convert(rest, depth, [Regex.escape(char) | acc])

  defp class_body(["!" | rest]), do: "^" <> class_body(rest)
  defp class_body(chars), do: Enum.map_join(chars, &escape_in_class/1)

  defp escape_in_class("-"), do: "-"
  defp escape_in_class(char), do: Regex.escape(char)
end
