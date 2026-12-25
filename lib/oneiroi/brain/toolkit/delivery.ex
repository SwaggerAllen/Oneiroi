defmodule Oneiroi.Brain.Toolkit.Delivery do
  @moduledoc """
  Text with source intervals, produced while the canonical rows are still
  available. Headings, footers and paging instructions carry no evidence.
  Intervals use byte offsets into the exact UTF-8 answer. A character page
  cuts them at the same grapheme boundaries as the words (kumbukumbu#219).
  """

  alias Oneiroi.Seshat.Library.Documents

  defstruct text: "", spans: []
  @type t :: %__MODULE__{text: String.t(), spans: [tuple()]}

  def text(%__MODULE__{text: text}), do: text
  def text(text), do: text

  def unit(words, target, stage, provenance \\ %{}) do
    evidence =
      Map.put_new_lazy(provenance, :revision, fn -> Documents.hash(words) end)

    %__MODULE__{text: words, spans: [{0, byte_size(words), target, stage, evidence}]}
  end

  def listed(rows, kind, render) do
    join(
      for(
        row <- rows,
        do:
          unit(render.(row), "#{kind}/#{Map.get(row, :number) || Map.get(row, :key)}", :returned)
      ),
      "\n"
    )
  end

  def join(parts, sep \\ "") do
    {spans, _size} =
      parts
      |> Enum.intersperse(sep)
      |> Enum.map_reduce(0, &offset/2)

    %__MODULE__{text: Enum.map_join(parts, sep, &text/1), spans: List.flatten(spans)}
  end

  defp offset(%__MODULE__{text: text, spans: spans}, at) do
    moved = for {a, b, t, s, e} <- spans, do: {a + at, b + at, t, s, e}
    {moved, at + byte_size(text)}
  end

  defp offset(text, at), do: {[], at + byte_size(text)}

  def slice(%__MODULE__{} = answer, from, size) do
    start = byte_size(String.slice(answer.text, 0, from))
    words = String.slice(answer.text, from, size)
    bytes(answer, start, words)
  end

  def bytes(%__MODULE__{} = answer, start, words) do
    finish = start + byte_size(words)

    spans =
      for {a, b, t, s, e} <- answer.spans,
          a < finish,
          b > start,
          do: {max(0, a - start), min(finish, b) - start, t, s, e}

    %__MODULE__{text: words, spans: spans}
  end

  def held(answer, []), do: answer
  def held(answer, reports) when is_binary(answer), do: held(%__MODULE__{text: answer}, reports)

  def held(answer, reports) do
    spans =
      for report <- reports,
          do: {0, byte_size(answer.text), report["target"], :held, %{report: report}}

    %{answer | spans: spans ++ answer.spans}
  end

  def facts(%__MODULE__{} = answer, via) do
    for {a, b, target, stage, evidence} <- answer.spans,
        a < b,
        String.trim(binary_part(answer.text, a, b - a)) != "",
        s <- stages(stage),
        uniq: true,
        do: fact(target, s, via, evidence)
  end

  defp fact(target, "held", via, evidence),
    do: %{target: target, stage: "held", via: via, reports: [evidence.report]}

  defp fact(target, s, via, evidence) do
    %{target: target, stage: s, via: via, evidence: Map.put(evidence, :route, via)}
  end

  defp stages(:hit), do: ["considered", "returned"]
  defp stages(stage), do: [to_string(stage)]
end
