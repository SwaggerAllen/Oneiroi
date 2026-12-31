defmodule Oneiroi.Brain.SafeWord do
  @moduledoc """
  The call brake and stop line (brain#206, brain/turn#3). A leaf boundary
  shared with memory so capture need not depend on the turn loop.
  """
  # oneiroi:allow not_a_subsystem a top-level leaf memory depends on, so it is no part of the brain's facade
  use Boundary, top_level?: true, deps: [Jason, Oneiroi.Nisaba]

  alias Oneiroi.Nisaba

  @word String.upcase("ouroboros")
  @match ~r/(?<![A-Za-z0-9_])#{@word}(?![A-Za-z0-9_])/
  @escape ~r/\\(?:["\\\/bfnrt]|u[0-9a-fA-F]{4})/

  @doc "Separate the calls that stand from the first dropped call and the rest."
  def split(calls), do: Enum.split_while(calls, &(not in?(to_string(&1.arguments))))

  @doc "Check encoded arguments, or already decoded reply text."
  def in?({:text, text}), do: Regex.match?(@match, text)

  def in?(raw) when is_binary(raw) do
    case Jason.decode(raw, objects: :ordered_objects) do
      {:ok, %Jason.OrderedObject{values: pairs}} ->
        pairs |> Enum.reject(fn {key, _} -> key == "turn" end) |> Enum.any?(&matches?/1)

      {:ok, value} ->
        matches?(value)

      {:error, _} ->
        in?({:text, Regex.replace(@escape, raw, &decode_escape/1)})
    end
  end

  defp matches?(%Jason.OrderedObject{values: pairs}), do: Enum.any?(pairs, &matches?/1)
  defp matches?({key, value}), do: matches?(key) or matches?(value)
  defp matches?(values) when is_list(values), do: Enum.any?(values, &matches?/1)
  defp matches?(value) when is_binary(value), do: in?({:text, value})
  defp matches?(_), do: false

  # A surrogate, even unpaired, is a delimiter. Only ASCII can join a token.
  defp decode_escape("\\u" <> hex) do
    case String.to_integer(hex, 16) do
      n when n < 128 -> <<n>>
      _ -> " "
    end
  end

  defp decode_escape(escape), do: Jason.decode!("\"" <> escape <> "\"")

  def cut(text) do
    [{start, length}] = Regex.run(@match, text, return: :index)
    binary_part(text, 0, start + length)
  end

  @doc "A call refused on a turn her safe word stopped: the dropped call named when there was one, none when she said it in words (brain/turn#3)."
  def refusal(nil),
    do: "Not done: this turn was stopped by your safe word. The call ran on no turn."

  def refusal(label),
    do:
      "Not done: this turn was stopped by your safe word, inside a call to #{label}. The call ran on no turn."

  def line(by, turn), do: Nisaba.render_prompt!("turn_stopped", %{how: stopped_how(by, turn)})

  def stopped_how(:safe_word, %{dropped_call: name}) when is_binary(name),
    do: "by you: you wrote #{@word} inside a call to #{name}, which was dropped and never ran"

  def stopped_how(:safe_word, _turn), do: "by you: you said #{@word}"

  def stopped_how(_witness, _turn),
    do: "by the person who looks after you, with the Stop button"
end
