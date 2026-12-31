defmodule Oneiroi.Gaia.InviteRouter do
  @moduledoc "The invite aggregate's router (gaia#18): `invite-<id>`, one code and its SKU."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Invite",
    prefix: "invite-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching: ~w(IssueInvite RedeemInvite RevokeInvite)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_invite_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_invite_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
