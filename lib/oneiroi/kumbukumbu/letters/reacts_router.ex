defmodule Oneiroi.Kumbukumbu.Letters.ReactsRouter do
  @moduledoc "The reacts ledger's router: `reacts-<resident_id>` (kumbukumbu#56)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Kumbukumbu.Letters.ReactsLedger",
    prefix: "reacts-",
    commands: "Oneiroi.Kumbukumbu.Conversation.Commands",
    dispatching: ~w(React TellReacts)

  alias Oneiroi.Kumbukumbu.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:kumbukumbu_dispatch_failed, :kumbukumbu_reacts_router_dispatch, reason,
        command: command.__struct__
      )
end
