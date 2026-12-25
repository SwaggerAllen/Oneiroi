defmodule Oneiroi.Seshat.Library.PassageSplitter do
  @moduledoc "Paragraph boundaries and provider batches shared by both libraries."
  alias Oneiroi.Kumbukumbu.Retrieval.Paragraphs

  @doc "A text in chunks of at most the bound, split on paragraphs; public so the split is testable."
  @spec chunk(String.t(), pos_integer()) :: [String.t()]
  def chunk(text, bound) when is_binary(text) and bound > 0 do
    Paragraphs.chunks(text, bound)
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
