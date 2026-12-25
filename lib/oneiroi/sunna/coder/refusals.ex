defmodule Oneiroi.Sunna.Coder.Refusals do
  @moduledoc """
  Her coder's refusals as their reader sees them (sunna#217 to #219): the
  hand-off's and a run's registration's, each with its word and the
  fields the kit or the client prints.
  """

  @doc """
  A refusal with its fields shown to its reader (apsu#57's `shown`): the
  kit prints `refused=<word>` and its holder, reset or cap from them. A
  lease refusal from Kumbukumbu gets its word the same way.
  """
  @spec shown(term()) :: term()
  def shown({:error, %{details: details} = e}) when is_list(details) do
    fields = Keyword.delete(details, :shown)
    shown = fields |> Map.new() |> Map.put_new(:refusal, lease_word(e))
    {:error, %{e | details: Keyword.put(details, :shown, reject_nil(shown))}}
  end

  def shown(other), do: other

  defp lease_word(%{kind: :kumbukumbu_lease_unknown}), do: "unknown_lease"
  defp lease_word(%{kind: :kumbukumbu_lease_stale}), do: "stale_lease"
  defp lease_word(_e), do: nil

  defp reject_nil(map), do: map |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()
end
