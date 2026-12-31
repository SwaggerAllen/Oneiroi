defmodule Oneiroi.Xenia.RoutesRouter do
  @moduledoc "The routes ledger's router: `routes-<resident_id>` (xenia#19)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Xenia.RoutesLedger",
    prefix: "routes-",
    commands: "Oneiroi.Xenia.Commands",
    dispatching: ~w(DefineRoute AskRoute LandRoute FailRoute)

  alias Oneiroi.Xenia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:xenia_dispatch_failed, :xenia_routes_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:xenia_recorded_late, :xenia_routes_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
