defmodule Oneiroi.Brain.NeedsYou.MissedCheckins do
  @moduledoc """
  A check-in recorded missed, on the witness's bell (sunna/checkins#22):
  one entry an occurrence, naming the check-in, whose it is (hers or the
  house's), its due time in its scope's zone and why it was missed,
  pushed once as any new entry is (brain#77) and counted toward the
  badge while it stands. It stands until its schedule's next occurrence is claimed,
  or for two days.

  A house check-in's miss is the house's: on every resident's bell in the
  household, ringing and counted on the first resident's alone, so the
  push sends it once and the witness's badge counts it once. Its ref is the occurrence (scope, key and day), so no tick,
  restart or replay rings it again.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "checkin_missed"

  @impl true
  def stages, do: [%{kind: kind(), screen: "schedule"}]

  @impl true
  def entries(resident_id) do
    case Sunna.missed_checkins(resident_id) do
      [] -> []
      misses -> Enum.map(misses, &entry(&1, first?(resident_id)))
    end
  end

  defp entry(m, first?) do
    %Entry{
      kind: kind(),
      ref: m.ref,
      since: m.at,
      # The Time tab: hers, or for a house check-in's the house's (`about.kind`).
      screen: "schedule",
      counted: true,
      about: %{
        what: m.words,
        reason: m.reason,
        key: m.key,
        kind: m.scope,
        rings: m.scope != "house" or first?
      }
    }
  end

  # The household's first resident rings for the house (brain#112).
  defp first?(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{members: members} ->
        Enum.find_value(members, &(&1.kind == "resident" && &1.id)) == resident_id

      _none ->
        true
    end
  end
end
