defmodule Oneiroi.Seshat.HouseholdBeatWorker do
  @moduledoc """
  The house's minute (seshat#70, its name kept from the beats it once
  ran): over every house, the sign-up sheet's backup sweep (a turn past
  its window ended expired, holds applied, digests due; gaia#72, #74,
  seshat#157), the round-robin expiry's watchdog (seshat#92) and the
  house check-ins (seshat#75). A cross-tenant job under the platform
  scope. Replay-safe: each outcome is an event its stream takes once, so
  two runs on one minute act once.
  """
  use Oneiroi.Worker, queue: :seshat_household_beats, unique: [period: 30]

  alias Oneiroi.Seshat.HouseCheckins
  alias Oneiroi.Seshat.HouseholdSheet
  alias Oneiroi.Seshat.Turns.HouseholdRounds

  def run(_args) do
    HouseholdSheet.tick_all()
    # A round-robin turn whose expiry job was lost would hold its thread
    # for ever; the minute ends it (gaia#55).
    HouseholdRounds.sweep()
    HouseCheckins.tick_all()
  end
end
