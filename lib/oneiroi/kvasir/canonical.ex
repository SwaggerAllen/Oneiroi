defmodule Oneiroi.Kvasir.Canonical do
  @moduledoc """
  The canonical bytes of a request (db-access-consent §3, §4.1, kvasir#4):
  JSON with every object's keys sorted, no whitespace, integers only and
  strings in Unicode NFC. The investigator signs these bytes, the
  validation digest binds them, and the ask and the receipts render
  them; one encoding, so the displayed, digested, signed and executed
  request cannot drift (T-V1).

  A value with no canonical form (a float, a non-NFC string, a key that
  is not a string) is refused rather than normalized: normalizing would
  change the bytes the investigator signed.
  """

  @doc "The canonical bytes of `value`, or `:error` when it has no canonical form."
  @spec encode(term()) :: {:ok, binary()} | :error
  def encode(value) do
    if canonical?(value), do: {:ok, value |> enc() |> IO.iodata_to_binary()}, else: :error
  end

  @doc "A SHA-256 digest, lowercase hex."
  @spec digest(iodata()) :: String.t()
  def digest(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  # Whether every piece has a canonical form: checked whole before any
  # byte is written, so encoding never meets a value it must refuse.
  defp canonical?(map) when is_map(map),
    do: Enum.all?(map, fn {k, v} -> is_binary(k) and nfc?(k) and canonical?(v) end)

  defp canonical?(list) when is_list(list), do: Enum.all?(list, &canonical?/1)
  defp canonical?(s) when is_binary(s), do: nfc?(s)
  defp canonical?(v), do: is_integer(v) or is_boolean(v) or is_nil(v)

  defp nfc?(s), do: String.valid?(s) and :unicode.characters_to_nfc_binary(s) == s

  defp enc(map) when is_map(map) do
    pairs =
      map
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {k, v} -> [Jason.encode!(k), ?:, enc(v)] end)
      |> Enum.intersperse(?,)

    [?{, pairs, ?}]
  end

  defp enc(list) when is_list(list),
    do: [?[, list |> Enum.map(&enc/1) |> Enum.intersperse(?,), ?]]

  defp enc(s) when is_binary(s), do: Jason.encode!(s)
  defp enc(n) when is_integer(n), do: Integer.to_string(n)
  defp enc(b) when is_boolean(b), do: Atom.to_string(b)
  defp enc(nil), do: "null"
end
