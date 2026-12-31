defmodule Oneiroi.Gaia.WorkspaceRouter do
  @moduledoc "The workspace aggregate's router (gaia#61): `workspace-<id>`, a succession's repository and roster."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Workspace",
    prefix: "workspace-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching: ~w(OpenWorkspace AdmitWorkspaceMember LeaveWorkspaceMember CloseWorkspace),
    # Each waits on the eventual `gaia_workspace` projection by name
    # (gaia#62, apsu#41): its caller, the Janus roster handler, reads the
    # rows next (an admit reads the workspace open), and a dispatch
    # awaiting that handler must find them folded once it has answered.
    awaiting:
      for(
        name <- ~w(OpenWorkspace AdmitWorkspaceMember LeaveWorkspaceMember CloseWorkspace),
        do: {name, ["gaia_workspace"]}
      )

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_workspace_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_workspace_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
