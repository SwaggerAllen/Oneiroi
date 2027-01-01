defmodule Oneiroi.Seshat.Library.PlatformMatter do
  @moduledoc """
  The keys the platform writes into a file's own front matter: a draft's
  publication (`published`, seshat/library#20) and a house unit's
  classification (`classification`). Each is one line, `<key>: <json
  object>` (a JSON object is a YAML flow mapping, so the line reads as
  front matter anywhere), and nothing else of the file is touched: the
  author's own front matter and the body stay byte for byte.

  Pure. `strip/1` gives the file's words without any platform key, for
  every comparison of words (is this commit a new draft), every copy,
  every embedding and every export that should see only what the author
  wrote; a block left empty by the strip goes with it, so a file the
  platform gave its block to strips back to exactly what it was.

  Only a line whose value is a JSON object is the platform's: an author's
  own key of the same name (`published: false`) is hers, never read,
  replaced or stripped.

  A leading `---` block counts as front matter only when it closes and
  every line in it reads as front matter (`key:`, an indented
  continuation, a list item, or blank); a body that merely starts with a
  `---` rule is a body, and a key put on it gets a block of its own.
  """

  @keys ~w(published classification)

  @doc "The platform's keys."
  @spec keys() :: [String.t()]
  def keys, do: @keys

  @doc "Sets or replaces one platform key's value, a map, keeping the rest of the file as it is."
  @spec put(String.t(), String.t(), map()) :: String.t()
  def put(text, key, %{} = value) when key in @keys do
    line = key <> ": " <> Jason.encode!(value)

    case split(text) do
      {:matter, nl, lines, rest} ->
        join(nl, drop_key(lines, key) ++ [line], rest)

      {:none, nl} ->
        "---" <> nl <> line <> nl <> "---" <> nl <> text
    end
  end

  @doc "Removes one platform key, and the block with it when nothing else is left in it."
  @spec delete(String.t(), String.t()) :: String.t()
  def delete(text, key) when key in @keys do
    case split(text) do
      {:matter, nl, lines, rest} -> rejoin(text, nl, lines, drop_key(lines, key), rest)
      {:none, _nl} -> text
    end
  end

  @doc "One platform key's value as a map with string keys, or nil (absent or unreadable)."
  @spec get(String.t(), String.t()) :: map() | nil
  def get(text, key) when key in @keys do
    with {:matter, _nl, lines, _rest} <- split(text),
         "" <> json <- Enum.find_value(lines, &(key_line?(&1, key) && value_of(&1, key))),
         {:ok, %{} = map} <- Jason.decode(json) do
      map
    else
      _ -> nil
    end
  end

  @doc "The file's words without any platform key."
  @spec strip(String.t()) :: String.t()
  def strip(text) do
    case split(text) do
      {:matter, nl, lines, rest} ->
        rejoin(text, nl, lines, Enum.reduce(@keys, lines, &drop_key(&2, &1)), rest)

      {:none, _nl} ->
        text
    end
  end

  # ---- the block ----

  # `{:matter, newline, lines, rest}` for a leading front-matter block:
  # its lines between the fences and everything after the closing fence's
  # line ending; `{:none, newline}` otherwise, with the file's own line
  # ending for a block made new.
  defp split(text) do
    nl = if String.contains?(first_line(text), "\r\n"), do: "\r\n", else: "\n"
    open = "---" <> nl

    with true <- String.starts_with?(text, open),
         rest = binary_part(text, byte_size(open), byte_size(text) - byte_size(open)),
         {:ok, lines, after_close} <- closed(rest, nl),
         true <- Enum.all?(lines, &matter_line?/1) do
      {:matter, nl, lines, after_close}
    else
      _ -> {:none, nl}
    end
  end

  defp first_line(text) do
    case :binary.match(text, "\n") do
      {at, 1} -> binary_part(text, 0, at + 1)
      :nomatch -> text
    end
  end

  # The block's lines up to the closing fence, and what follows it.
  defp closed(rest, nl) do
    cond do
      String.starts_with?(rest, "---" <> nl) ->
        {:ok, [], binary_part(rest, byte_size(nl) + 3, byte_size(rest) - byte_size(nl) - 3)}

      rest == "---" ->
        {:ok, [], ""}

      true ->
        rest |> String.split(nl <> "---" <> nl, parts: 2) |> fenced(rest, nl)
    end
  end

  defp fenced([head, tail], _rest, nl), do: {:ok, String.split(head, nl), tail}

  # A fence that ends the text.
  defp fenced([_], rest, nl) do
    if String.ends_with?(rest, nl <> "---"),
      do: {:ok, String.split(binary_part(rest, 0, byte_size(rest) - 3 - byte_size(nl)), nl), ""},
      else: :open
  end

  defp matter_line?(line) do
    line == "" or String.starts_with?(line, [" ", "\t", "- ", "#"]) or
      Regex.match?(~r/\A[A-Za-z0-9_][A-Za-z0-9_.-]*:( |\z)/, line)
  end

  defp value_of(line, key) do
    case line do
      ^key <> ": " <> json -> String.trim(json)
      _ -> nil
    end
  end

  # The platform's line of the key: its value a JSON object, the one shape
  # it writes. An author's own line of the same name (`published: false`)
  # is hers, and stays.
  defp drop_key(lines, key), do: Enum.reject(lines, &key_line?(&1, key))

  defp key_line?(line, key) do
    case value_of(line, key) do
      "{" <> _ = json -> match?({:ok, %{}}, Jason.decode(json))
      _other -> false
    end
  end

  defp join(nl, lines, rest), do: "---" <> nl <> Enum.join(lines, nl) <> nl <> "---" <> nl <> rest

  # The block as the drop left it: the file unchanged when nothing was
  # dropped, the block gone when nothing but blank lines is left.
  defp rejoin(text, _nl, same, same, _rest), do: text

  defp rejoin(_text, nl, _before, lines, rest),
    do: if(Enum.all?(lines, &(&1 == "")), do: rest, else: join(nl, lines, rest))
end
