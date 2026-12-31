defmodule Oneiroi.Seshat.Library.KindsRouter do
  @moduledoc "The kinds aggregate's router (seshat#51): `kinds-<resident_id>`, her own kinds and the system kinds' gates."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Library.KindsLedger",
    prefix: "kinds-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching: ~w(DefineKind ProposeKindGate AnswerKindGate)

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_kinds_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_kinds_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
