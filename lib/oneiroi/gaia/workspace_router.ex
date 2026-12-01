defmodule Oneiroi.Gaia.WorkspaceRouter do
  @moduledoc "The workspace aggregate's router (gaia#61): `workspace-<id>`, a succession's repository and roster."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Workspace",
    prefix: "workspace-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching: ~w(OpenWorkspace AdmitWorkspaceMember LeaveWorkspaceMember CloseWorkspace)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_workspace_router_dispatch, reason,
        command: command.__struct__
      )
end
