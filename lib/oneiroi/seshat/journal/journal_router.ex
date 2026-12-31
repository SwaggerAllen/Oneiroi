defmodule Oneiroi.Seshat.Journal.JournalRouter do
  @moduledoc "The journal router: `journal-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Journal.Aggregate",
    prefix: "journal-",
    commands: "Oneiroi.Seshat.Journal.Commands",
    dispatching: ~w(AddJournalEntry MarkTodoDone)

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_journal_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_journal_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
