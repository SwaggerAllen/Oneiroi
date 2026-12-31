defmodule Oneiroi.Xenia.Router do
  @moduledoc "The correspondence aggregate's router: `xenia-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Xenia.Correspondence",
    prefix: "xenia-",
    commands: "Oneiroi.Xenia.Commands",
    dispatching:
      ~w(ReceiveMessage BlockCorrespondent UnblockCorrespondent MarkMessages DraftReply DecideReply MarkReplySent SetReaderSites)

  alias Oneiroi.Xenia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:xenia_dispatch_failed, :xenia_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:xenia_recorded_late, :xenia_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
