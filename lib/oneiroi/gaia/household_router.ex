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
        CloseHouseholdBallot WatchHouseholdThread SetHouseholdMentions SetHouseholdPush SetHouseholdWakeProfile SetHouseholdClock NameHousehold SetHouseCheckin RemoveHouseCheckin ScheduleHouseCheckin ConvertHouseCheckins RecordHouseCheckinFired WidenHouseholdWitnessReads)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_household_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_household_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
