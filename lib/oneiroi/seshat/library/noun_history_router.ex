defmodule Oneiroi.Seshat.Library.NounHistoryRouter do
  @moduledoc "Her noun history's rows (seshat/library#2): `noun-history-<resident_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Library.NounHistoryLedger",
    prefix: "noun-history-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching: ~w(RecordNounHistory),
    # A save's reader reads the rows next: a turn's later call, or the
    # next turn (apsu#41). The import waits on it too, a chunk at a time.
    awaiting: [{"RecordNounHistory", ["seshat_noun_history"]}]

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_noun_history_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_noun_history_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
