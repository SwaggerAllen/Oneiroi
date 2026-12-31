defmodule Oneiroi.Gaia.PlatformRouter do
  @moduledoc "The platform aggregate's router (gaia#16): `platform-platform`, the front door and the roles."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Platform",
    prefix: "platform-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching: ~w(SetGate SetTriageResident GrantRole RevokeRole RecordBoot)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_platform_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_platform_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
