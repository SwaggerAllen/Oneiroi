defmodule Oneiroi.Nisaba.Error do
  @moduledoc "The ledger's boundary failure vocabulary, built from its `errors/0`."
  use Oneiroi.Error, component: __MODULE__ |> Module.split() |> Enum.drop(-1) |> Module.concat()

  @doc """
  A failed call as its reader sees it: the kind, and when the provider
  answered with a status, the status and the provider's own words.

  The provider's words ride `reason:` in the details, and the adapter
  keeps only the error's `message`, never its `metadata`, which is where
  OpenRouter documents putting a moderation hit's flagged input: the
  provider's diagnosis, never the transcript (spec §6.3). One rule for
  every reader. The brain had it (brain#39) after the fixture's refused
  turns showed only `nisaba_request_refused`. A regression card did not,
  and on 2026-11-01 Lily's first run showed that same bare kind on every
  card, for a model id the provider had refused in its own words.
  """
  @spec text(term()) :: String.t()
  def text(%{kind: kind, details: details}) when is_atom(kind) do
    case Keyword.get(details || [], :reason) do
      {:status, status, message} when is_binary(message) ->
        "#{kind}: #{status} #{String.slice(message, 0, 300)}"

      {:status, status, _unparseable} ->
        "#{kind}: #{status}"

      _other ->
        Atom.to_string(kind)
    end
  end

  def text(other), do: other |> Oneiroi.Error.describe() |> inspect()

  @doc """
  A failed stream's upstream as a log reads it (nisaba#32): the provider
  OpenRouter named, how alive it was, the first data's arrival and how
  long the call ran, and whether it was the retry's. Nil for a failure
  that carries none. Never content.
  """
  @spec upstream_text(term()) :: String.t() | nil
  def upstream_text(%{details: details}) when is_list(details) do
    case Keyword.get(details, :upstream) do
      %{liveness: liveness, waited_ms: waited} = u ->
        "upstream #{u[:provider] || "unnamed"}, " <>
          liveness_text(liveness, u[:first_data_ms]) <>
          ", failed after #{seconds(waited)} s" <>
          if(u[:retried], do: ", on the retry", else: "")

      _none ->
        nil
    end
  end

  def upstream_text(_other), do: nil

  @doc "An upstream's liveness in words, with the first data's arrival when it came."
  @spec liveness_text(atom(), non_neg_integer() | nil) :: String.t()
  def liveness_text(:no_data, _first), do: "no data from upstream before the error"

  def liveness_text(:reasoning_then_stalled, first),
    do: "reasoning arrived#{first_at(first)}, then stalled"

  def liveness_text(:data_then_stalled, first),
    do: "data with no words arrived#{first_at(first)}, then stalled"

  def liveness_text(:delivered, first), do: "the reply had begun#{first_at(first)}"

  defp first_at(nil), do: ""
  defp first_at(ms), do: " at #{seconds(ms)} s"

  defp seconds(ms) when is_integer(ms), do: Float.round(ms / 1000, 1)
  defp seconds(_other), do: "?"
end
