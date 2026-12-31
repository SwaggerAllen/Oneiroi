defmodule Oneiroi.Gaia.Router do
  @moduledoc "The account aggregate's router; strong consistency and the actor middleware come with `Oneiroi.Router`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Account",
    prefix: "account-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching:
      ~w(CreateAccount EnrollSecondFactor OpenSession CloseSession IssueToken RevokeToken
         StoreKey RevokeKey StoreGithubToken RevokeGithubToken NameWitness StartWitnessing EndWitnessing SubscribePush UnsubscribePush
         DeclinePush RecordNeedsYouPush MarkSeen)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed({:refused, problems} = refusal, _command),
    do: Error.caught(:gaia_command_refused, :gaia_router_refused, refusal, problems: problems)

  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
