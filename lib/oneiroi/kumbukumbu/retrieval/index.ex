defmodule Oneiroi.Kumbukumbu.Retrieval.Index do
  @moduledoc """
  The bookmark index the brain is shown every turn (spec §6.3, F7), built
  from the bookmark rows under a token budget, pure.

  Pins first, newest first, taking at most half the budget; then the rest
  by weight and then recency until the budget is spent. The text ends by
  saying how many were left out, and how many of those were pins,
  because an index that looks complete and is not is the one failure
  this rule exists to prevent. Tokens are
  estimated at four bytes a token, as every estimate in the brain is.
  """

  alias Oneiroi.AgathosDaimon

  @bytes_per_token 4

  @type built :: %{
          text: String.t(),
          included: [pos_integer()],
          left_out: non_neg_integer(),
          near_misses: [%{number: pos_integer(), line: String.t(), reason: String.t()}],
          further: non_neg_integer(),
          tokens: non_neg_integer()
        }

  @doc """
  The index over `bookmarks` (each with `tags` loaded) within `budget`
  tokens. `total:` is how many the bookmarks were taken from, when they
  are the first of more (kumbukumbu/retrieval#7): the index says how many
  of all of them it left out, and its near-misses are those of the given
  it did not take, the rest counted (`further`).
  """
  @spec build([map()], pos_integer(), String.t(), keyword()) :: built()
  def build(bookmarks, budget, zone \\ "Etc/UTC", opts \\ [])
      when is_list(bookmarks) and is_integer(budget) and budget > 0 do
    {pinned, rest} = Enum.split_with(bookmarks, &pinned?/1)
    pinned = Enum.sort_by(pinned, & &1.number, :desc)
    rest = Enum.sort_by(rest, &{-&1.weight, -&1.number})

    {pinned_lines, pinned_tokens, pinned_out} = take(pinned, div(budget, 2), zone)
    {rest_lines, _rest_tokens, rest_out} = take(rest, budget - pinned_tokens, zone)

    included = Enum.map(pinned_lines ++ rest_lines, &elem(&1, 0))
    left_out = Keyword.get(opts, :total, length(bookmarks)) - length(included)
    lines = Enum.map(pinned_lines ++ rest_lines, &elem(&1, 1))

    # The near-miss record (spec §5, P6): every bookmark ranked and not
    # taken, in rank order, with the reason it lost, so the brain's
    # inspector can show what the index chose not to draw on.
    near_misses =
      Enum.map(pinned_out, fn {b, text} ->
        %{
          number: b.number,
          line: text,
          reason: "pinned, but the pins' half of the budget was spent"
        }
      end) ++
        Enum.map(rest_out, fn {b, text} ->
          %{
            number: b.number,
            line: text,
            reason:
              "ranked at weight #{Float.round(b.weight * 1.0, 3)} below what the budget held"
          }
        end)

    footer = footer(left_out, length(pinned_out))

    text = Enum.join(lines ++ [footer], "\n")

    %{
      text: text,
      included: included,
      left_out: left_out,
      near_misses: near_misses,
      further: max(left_out - length(near_misses), 0),
      tokens: tokens(text)
    }
  end

  @doc "The recency index's closing line: what it left out and the reads that reach it."
  @spec footer(non_neg_integer(), non_neg_integer()) :: String.t()
  def footer(0, _pins_out), do: "Every bookmark is listed."

  def footer(n, pins_out),
    do:
      "#{n} more not shown; bookmark (action: open, number) reads any, bookmark (action: list) pages back through the rest, and transcript (action: search) reaches past the index." <>
        pins_line(pins_out)

  @doc "One bookmark's index line: number, day (in `zone`, her schedule's, agathos-daimon#33), pin, tags and the resident's line."
  @spec line(map(), String.t()) :: String.t()
  def line(b, zone \\ "Etc/UTC") do
    tags = if b.tags == [], do: "", else: " [" <> Enum.join(b.tags, ", ") <> "]"
    pin = if pinned?(b), do: " (pinned)", else: ""
    "##{b.number} #{AgathosDaimon.local_day(zone, b.anchor_at)}#{pin}#{tags} #{b.line}"
  end

  @doc "Tokens a text is estimated at: four bytes a token."
  @spec tokens(String.t()) :: non_neg_integer()
  def tokens(text), do: div(byte_size(text) + @bytes_per_token - 1, @bytes_per_token)

  defp pinned?(b), do: b.pinned_at != nil

  # A pin is a decision, and the pins' half of the budget can leave one
  # out; the footer says how many, and where every pin is listed, so a
  # pin left out is never a pin forgotten (kumbukumbu#39).
  defp pins_line(0), do: ""

  defp pins_line(1),
    do: " 1 pin not shown; bookmark (action: list, pinned: true) lists every pin."

  defp pins_line(n),
    do: " #{n} pins not shown; bookmark (action: list, pinned: true) lists every pin."

  # Lines in order until the next would not fit; a line that does not fit
  # does not stop a shorter one after it from being tried, since the
  # order is a ranking and not a queue.
  defp take(bookmarks, budget, zone) do
    Enum.reduce(bookmarks, {[], 0, []}, fn b, {lines, used, out} ->
      text = line(b, zone)
      cost = tokens(text)

      if used + cost <= budget,
        do: {lines ++ [{b.number, text}], used + cost, out},
        else: {lines, used, out ++ [{b, text}]}
    end)
  end
end
