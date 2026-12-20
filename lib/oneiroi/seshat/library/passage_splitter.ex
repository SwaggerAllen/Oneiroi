defmodule Oneiroi.Seshat.PassageSplitter do
  @moduledoc "Paragraph boundaries and provider batches shared by both libraries."
  @doc "A text in chunks of at most the bound, split on paragraphs; public so the split is testable."
  @spec chunk(String.t(), pos_integer()) :: [String.t()]
  def chunk(text, bound) when is_binary(text) and bound > 0 do
    text
    |> String.split(~r/\n\s*\n/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.flat_map(&split_long(&1, bound))
    |> Enum.reduce([], fn para, acc ->
      case acc do
        [current | rest] when byte_size(current) + byte_size(para) + 2 <= bound ->
          [current <> "\n\n" <> para | rest]

        _ ->
          [para | acc]
      end
    end)
    |> Enum.reverse()
  end

  defp split_long(para, bound) when byte_size(para) <= bound, do: [para]

  defp split_long(para, bound) do
    para
    |> String.graphemes()
    |> Enum.chunk_every(bound)
    |> Enum.map(&Enum.join/1)
  end

  @doc false
  # Public for its test: `texts` in order, cut into runs of at most
  # `inputs` texts and `chars` characters; a text longer than `chars` on
  # its own is a batch of its own.
  @spec batches([String.t()], pos_integer(), pos_integer()) :: [[String.t()]]
  def batches(texts, inputs, chars) do
    texts
    |> Enum.chunk_while(
      {[], 0, 0},
      fn text, {batch, n, size} ->
        len = String.length(text)

        if batch != [] and (n + 1 > inputs or size + len > chars),
          do: {:cont, Enum.reverse(batch), {[text], 1, len}},
          else: {:cont, {[text | batch], n + 1, size + len}}
      end,
      fn
        {[], _, _} -> {:cont, {[], 0, 0}}
        {batch, _, _} -> {:cont, Enum.reverse(batch), {[], 0, 0}}
      end
    )
  end
end
