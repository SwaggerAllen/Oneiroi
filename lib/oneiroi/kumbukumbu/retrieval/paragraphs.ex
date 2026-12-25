defmodule Oneiroi.Kumbukumbu.Retrieval.Paragraphs do
  @moduledoc "The opening and both indexes share the blank-line cut (kumbukumbu#229)."

  def split(text) do
    text
    |> String.split(~r/\r?\n(?:[^\S\n]*\n)+/u)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  def chunks(text, bound) do
    text
    |> split()
    |> Enum.flat_map(&cut(&1, bound))
    |> Enum.reject(&(String.trim(&1) == ""))
  end

  defp cut(text, bound) when byte_size(text) <= bound, do: [text]

  defp cut(text, bound),
    do: text |> String.graphemes() |> Enum.chunk_every(bound) |> Enum.map(&Enum.join/1)
end
