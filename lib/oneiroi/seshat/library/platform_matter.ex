defmodule Oneiroi.Seshat.Library.PlatformMatter do
  @moduledoc """
  The platform's own keys in a file's front matter: what the platform
  records about a file inside the file itself (`published`, a
  resident's publication; `classification`, a house unit's), each one
  line, its value a JSON object. Pure, and text in, text out: a key is
  put, read or taken away without touching any other line or the body,
  so the file's words are the same bytes before and after.
  """

  @keys ~w(published classification)

  @doc "The platform's keys."
  @spec keys() :: [String.t()]
  def keys, do: @keys

  @doc "`text` with `key` set to `value` (a map, one JSON line): the line replaced where it is, else added at the front matter's end, else a front matter made for it."
  @spec put(String.t(), String.t(), map()) :: String.t()
  def put(text, key, value) when key in @keys and is_map(value) do
    line = key <> ": " <> Jason.encode!(value)

    case split(text) do
      {lines, body} -> join(put_line(lines, key, line), body)
      nil -> join([line], text)
    end
  end

  defp put_line(lines, key, line) do
    if Enum.any?(lines, &key?(&1, key)),
      do: Enum.map(lines, &if(key?(&1, key), do: line, else: &1)),
      else: lines ++ [line]
  end

  @doc "`text` without `key`, and without its front matter when nothing else is left in it."
  @spec delete(String.t(), String.t()) :: String.t()
  def delete(text, key) when key in @keys do
    case split(text) do
      {lines, body} ->
        case Enum.reject(lines, &key?(&1, key)) do
          ^lines -> text
          [] -> body
          kept -> join(kept, body)
        end

      nil ->
        text
    end
  end

  @doc "The value of `key` in `text`'s front matter, nil when it has none or it is not a JSON object."
  @spec get(String.t() | nil, String.t()) :: map() | nil
  def get(text, key) when is_binary(text) and key in @keys do
    with {lines, _body} <- split(text),
         line when is_binary(line) <- Enum.find(lines, &key?(&1, key)),
         {:ok, %{} = value} <- Jason.decode(String.replace_prefix(line, key <> ": ", "")) do
      value
    else
      _none -> nil
    end
  end

  def get(_text, _key), do: nil

  @doc "`text` with every platform key taken away."
  @spec strip(String.t()) :: String.t()
  def strip(text), do: Enum.reduce(@keys, text, &delete(&2, &1))

  # The front matter's lines and the rest after its closing line, as
  # `Words.FrontMatter.parse/1` reads it; nil when the text has none.
  defp split("---\n" <> rest) do
    case String.split(rest, "\n---\n", parts: 2) do
      [head, body] -> {String.split(head, "\n"), body}
      _none -> nil
    end
  end

  defp split(_text), do: nil

  defp join(lines, body), do: "---\n" <> Enum.join(lines, "\n") <> "\n---\n" <> body

  defp key?(line, key), do: String.starts_with?(line, key <> ": ")
end
