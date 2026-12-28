defmodule Oneiroi.Sunna.Rules.Plugins.Render do
  @moduledoc """
  A plugin's guidance rendered from its declared variables (sunna/queue#38):
  `{{name}}` filled once, a placeholder left unfilled an error and never a
  blank, a value holding `{{…}}` carried as written and never filled
  again; a value from a state file, a result or a listing inside a block
  labelled with its citation and pin, material and never instructions;
  each value cut at its budget with the exact read that continues it.
  Pure: the values are read by the caller, as the holder.
  """

  @doc "The text with every placeholder filled, in one pass: `{:ok, text}` or `{:error, {:unfilled, name}}`."
  @spec fill(String.t(), %{String.t() => String.t()}) :: {:ok, String.t()} | {:error, term()}
  def fill(text, values) do
    case Enum.find(placeholders(text), &(not Map.has_key?(values, &1))) do
      nil -> {:ok, Regex.replace(~r/\{\{(\w+)\}\}/, text, fn _whole, k -> values[k] end)}
      name -> {:error, {:unfilled, name}}
    end
  end

  defp placeholders(text),
    do: ~r/\{\{(\w+)\}\}/ |> Regex.scan(text) |> Enum.map(&List.last/1) |> Enum.uniq()

  @doc "A data value inside its labelled block: `[state: <citation>@<pin>]` … `[end of state]`."
  @spec block(String.t(), String.t(), String.t() | nil) :: String.t()
  def block(text, citation, pin),
    do: "[state: #{citation}@#{pin || "none"}]\n#{text}\n[end of state]"

  @doc """
  A value cut at its budget: the first `budget` characters and the exact
  read that continues it (`continue`, called with the offset), never
  silently trimmed.
  """
  @spec bounded(String.t(), pos_integer(), (non_neg_integer() -> String.t())) :: String.t()
  def bounded(text, budget, continue) do
    if String.length(text) <= budget,
      do: text,
      else:
        String.slice(text, 0, budget) <>
          "\n[cut at #{budget} characters; the rest: #{continue.(budget)}]"
  end
end
