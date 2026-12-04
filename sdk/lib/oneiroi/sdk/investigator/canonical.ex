defmodule Oneiroi.SDK.Investigator.Canonical do
  @moduledoc """
  The canonical bytes Kvasir verifies a signature over (kvasir#4), as
  the platform documents them: JSON with every object's keys sorted by
  their bytes, no whitespace, integers only, and every string in Unicode
  NFC. A value with no canonical form (a float, a string not in NFC, a
  key that is not a string) is refused, never normalized: the platform
  refuses it too, and normalizing would sign bytes the file does not say.

  Written here from that description, not taken from the platform's code
  (the SDK is Apache-2.0); the committed fixture in
  `test/fixtures/investigator/` holds the two to the same bytes, checked
  on both sides.

  Strings are escaped as the platform's encoder escapes them: `"` and
  `\\`, the five short control escapes (`\\b \\t \\n \\f \\r`), every other
  control character below U+0020 as `\\u00XX` in uppercase hex, and every
  other character as itself, in UTF-8.
  """

  @doc "The canonical bytes of `value`, or `{:error, path}` naming the first value with no canonical form."
  @spec encode(term()) :: {:ok, binary()} | {:error, String.t()}
  def encode(value) do
    case check(value, "$") do
      :ok -> {:ok, value |> enc() |> IO.iodata_to_binary()}
      {:error, _path} = refused -> refused
    end
  end

  defp check(map, path) when is_map(map) do
    Enum.reduce_while(map, :ok, fn {k, v}, :ok ->
      cond do
        not (is_binary(k) and nfc?(k)) -> {:halt, {:error, path <> "." <> inspect(k)}}
        (r = check(v, path <> "." <> k)) != :ok -> {:halt, r}
        true -> {:cont, :ok}
      end
    end)
  end

  defp check(list, path) when is_list(list) do
    list
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {v, i}, :ok ->
      case check(v, "#{path}[#{i}]") do
        :ok -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end

  defp check(s, path) when is_binary(s), do: if(nfc?(s), do: :ok, else: {:error, path})

  defp check(v, path),
    do: if(is_integer(v) or is_boolean(v) or is_nil(v), do: :ok, else: {:error, path})

  defp nfc?(s), do: String.valid?(s) and :unicode.characters_to_nfc_binary(s) == s

  defp enc(map) when is_map(map) do
    members =
      map
      |> Enum.sort_by(fn {k, _v} -> k end)
      |> Enum.map(fn {k, v} -> [str(k), ?:, enc(v)] end)

    [?{, Enum.intersperse(members, ?,), ?}]
  end

  defp enc(list) when is_list(list), do: [?[, Enum.intersperse(Enum.map(list, &enc/1), ?,), ?]]
  defp enc(s) when is_binary(s), do: str(s)
  defp enc(true), do: "true"
  defp enc(false), do: "false"
  defp enc(nil), do: "null"
  defp enc(n) when is_integer(n), do: Integer.to_string(n)

  defp str(s), do: [?", escape(s, []), ?"]

  defp escape(<<>>, acc), do: Enum.reverse(acc)
  defp escape(<<?", rest::binary>>, acc), do: escape(rest, ["\\\"" | acc])
  defp escape(<<?\\, rest::binary>>, acc), do: escape(rest, ["\\\\" | acc])
  defp escape(<<?\b, rest::binary>>, acc), do: escape(rest, ["\\b" | acc])
  defp escape(<<?\t, rest::binary>>, acc), do: escape(rest, ["\\t" | acc])
  defp escape(<<?\n, rest::binary>>, acc), do: escape(rest, ["\\n" | acc])
  defp escape(<<?\f, rest::binary>>, acc), do: escape(rest, ["\\f" | acc])
  defp escape(<<?\r, rest::binary>>, acc), do: escape(rest, ["\\r" | acc])

  defp escape(<<c, rest::binary>>, acc) when c < 0x20 do
    hex = c |> Integer.to_string(16) |> String.pad_leading(4, "0")
    escape(rest, ["\\u" <> hex | acc])
  end

  defp escape(<<c, rest::binary>>, acc), do: escape(rest, [c | acc])
end
