defmodule Oneiroi.Gaia.HouseholdRouter do
  @moduledoc "The household aggregate's router (gaia#17): `household-<id>`, the billing owner and its memberships."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Household",
    prefix: "household-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching:
      ~w(FoundHousehold JoinHouseholdWitness JoinHouseholdResident LeaveHouseholdResident GrantHouseholdTerms
        ProposeHouseholdContract SignHouseholdContract OpenHouseholdBallot VoteHouseholdBallot
        CloseHouseholdBallot WatchHouseholdThread SetHouseholdMentions SetHouseholdPush SetHouseholdWakeProfile RegisterHouseholdBeat SetHouseholdClock NameHousehold SetHouseCheckin RemoveHouseCheckin RecordHouseCheckinFired
        TickHouseholdBeats EndHouseholdTurn OpenHouseholdTurn)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_household_router_dispatch, reason,
        command: command.__struct__
      )
end
