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
end
