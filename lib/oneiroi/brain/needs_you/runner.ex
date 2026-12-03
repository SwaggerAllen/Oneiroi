defmodule Oneiroi.Brain.NeedsYou.Runner do
  @moduledoc """
  Her runner, on her witness's bell (brain#158): while her turns are set
  to run on a runner, an entry while it is away (since its last word, and
  how many turns wait for it), while it is at its plan's limit (until
  when), or while her model cannot run there, so her turns run on the
  platform (brain#154). It stands while the state does; the runner's
  return clears it.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Brain.Runner.Service

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "runner"

  @impl true
  def stages, do: [%{kind: kind(), screen: "settings"}]

  @impl true
  def entries(resident_id) do
    case Service.runtime(resident_id) do
      {:ok, %{runtime: "runner"} = r} -> entry(r, Clock.now())
      _platform -> []
    end
  end

  defp entry(%{eligible: %{runner: false, reason: reason}}, now),
    do: [one("ineligible", now, "Her turns run on the platform: " <> reason)]

  defp entry(%{runner: %{limited_until: %DateTime{} = until} = state, offline: offline}, now),
    do: [
      one(
        "limited",
        now,
        "Her runner is at its plan's limit until #{DateTime.to_iso8601(until)}" <>
          while(offline, state.held)
      )
    ]

  defp entry(%{runner: %{online: false} = state, offline: offline}, now),
    do: [
      one(
        "offline",
        state.last_seen_at || now,
        if(state.last_seen_at,
          do: "Her runner is offline",
          else: "Her runner has not been heard from"
        ) <>
          while(offline, state.held)
      )
    ]

  defp entry(_online, _now), do: []

  defp while("dont_accept", held),
    do: ": your messages are not taken meanwhile, and #{held} of her turns wait for it"

  defp while(_fall_back, _held), do: ": her turns run on the platform meanwhile"

  defp one(what, since, words),
    do: %Entry{
      kind: kind(),
      ref: what,
      since: since,
      screen: "settings",
      about: %{what: what, words: words}
    }
end
