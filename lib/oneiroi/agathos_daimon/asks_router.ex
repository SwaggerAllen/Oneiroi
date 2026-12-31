defmodule Oneiroi.AgathosDaimon.AsksRouter do
  @moduledoc "The asks aggregate's router (agathos-daimon#35): `asks-<resident_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.AgathosDaimon.Asks",
    prefix: "asks-",
    commands: "Oneiroi.AgathosDaimon.Commands",
    dispatching: ~w(MakeAsk AnswerAsk)

  alias Oneiroi.AgathosDaimon.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:agathos_daimon_dispatch_failed, :agathos_daimon_asks_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(
        :agathos_daimon_recorded_late,
        :agathos_daimon_asks_router_late,
        :consistency_timeout,
        command: command.__struct__
      )
end
