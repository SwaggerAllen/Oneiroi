defmodule Oneiroi.Seshat.Household.HouseReactRouter do
  @moduledoc "The household's reacts ledger's router: `household-reacts-<household_id>` (seshat#160)."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Household.HouseReactLedger",
    prefix: "household-reacts-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching: ~w(ReactInHouse TellHouseReacts),
    # The repeat and cap checks, the sidecar's render and the told-line
    # read the ledger's rows as soon as the call has answered: the
    # dispatch waits on the eventual projection by name (apsu#41).
    awaiting: [
      {"ReactInHouse", ["seshat_house_reacts"]},
      {"TellHouseReacts", ["seshat_house_reacts"]}
    ]

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_house_react_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_house_react_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
