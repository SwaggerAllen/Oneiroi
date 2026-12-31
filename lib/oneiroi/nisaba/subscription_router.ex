defmodule Oneiroi.Nisaba.SubscriptionRouter do
  @moduledoc "The subscription router: `subscription-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Nisaba.Subscription",
    prefix: "subscription-",
    commands: "Oneiroi.Nisaba.SubscriptionCommands",
    dispatching:
      ~w(Start Renew ChangePlan Lapse Cancel SetPolicy Prepay RecordLapseTold LinkBilling)

  alias Oneiroi.Nisaba.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:nisaba_dispatch_failed, :nisaba_subscription_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:nisaba_recorded_late, :nisaba_subscription_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
