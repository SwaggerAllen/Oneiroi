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
end
