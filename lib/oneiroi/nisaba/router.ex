defmodule Oneiroi.Nisaba.Router do
  @moduledoc """
  The ledger aggregate's router; strong consistency and the actor
  middleware come with `Oneiroi.Router`.

  A recorded call waits on the ledger's own projection alone (nisaba#28):
  nothing else folds its events, and waiting on every strong handler in
  the platform made a metered call as slow as the slowest of them.
  """
  use Oneiroi.Router,
    aggregate: "Oneiroi.Nisaba.Ledger",
    prefix: "ledger-",
    consistency_of: [{"RecordModelCall", ["nisaba_ledger"]}],
    commands: "Oneiroi.Nisaba.Commands",
    dispatching: ~w(SetBudget RecordModelCall)

  alias Oneiroi.Nisaba.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:nisaba_dispatch_failed, :nisaba_ledger_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:nisaba_recorded_late, :nisaba_ledger_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
