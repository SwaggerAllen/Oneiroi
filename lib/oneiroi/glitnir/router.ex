defmodule Oneiroi.Glitnir.Router do
  @moduledoc "The governance router: `governance-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Glitnir.Reports",
    prefix: "governance-",
    commands: "Oneiroi.Glitnir.Commands",
    dispatching: ~w(FileReport RecordStep ResolveReport)

  alias Oneiroi.Glitnir.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:glitnir_dispatch_failed, :glitnir_router_dispatch, reason,
        command: command.__struct__
      )
end
