defmodule Oneiroi.Truss.Router do
  @moduledoc "The permission router: `truss-permission-<request_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Truss.Permission",
    prefix: "truss-permission-",
    commands: "Oneiroi.Truss.Commands",
    dispatching: ~w(RequestPermission AnswerPermission SettlePermission)

  alias Oneiroi.Truss.Error

  defp failed(reason, command),
    do:
      Error.caught(:truss_dispatch_failed, :truss_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:truss_recorded_late, :truss_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
