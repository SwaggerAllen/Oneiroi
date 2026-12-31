defmodule Oneiroi.Xenia.PresenceRouter do
  @moduledoc "The presence ledger's router: `presence-<resident_id>` (xenia#26)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Xenia.PresenceLedger",
    prefix: "presence-",
    commands: "Oneiroi.Xenia.Commands",
    dispatching:
      ~w(SetPresence RecordFollows ExcludeAccount IncludeAccount DrawPass ReadItem StageInteraction DecideInteraction MarkInteractionSent FailInteraction AttestPresence FinishPass CloseDay SettleDay OpenStep ClaimInteraction SweepUncertain RetryInteraction)

  alias Oneiroi.Xenia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:xenia_dispatch_failed, :xenia_presence_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:xenia_recorded_late, :xenia_presence_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
