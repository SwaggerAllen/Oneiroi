defmodule Oneiroi.HuginnMuninn.Router do
  @moduledoc "The audits router: `audits-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.HuginnMuninn.Audits",
    prefix: "audits-",
    commands: "Oneiroi.HuginnMuninn.Commands",
    dispatching:
      ~w(DefineCounter IncrementCounter RetireCounter DefineUserAudit RetireUserAudit RecordRun)

  alias Oneiroi.HuginnMuninn.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:huginn_muninn_dispatch_failed, :huginn_muninn_router_dispatch, reason,
        command: command.__struct__
      )
end
