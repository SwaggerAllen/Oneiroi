defmodule Oneiroi.Xenia.ProfilesRouter do
  @moduledoc "The profiles ledger's router: `profiles-<resident_id>` (xenia#19)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Xenia.ProfilesLedger",
    prefix: "profiles-",
    commands: "Oneiroi.Xenia.Commands",
    dispatching: ~w(SetProfile RevokeProfile RestoreProfile)

  alias Oneiroi.Xenia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:xenia_dispatch_failed, :xenia_profiles_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:xenia_recorded_late, :xenia_profiles_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
