defmodule Oneiroi.Seshat.MemoryReportsRouter do
  @moduledoc "The memory door's router (seshat#134): `memory-reports-<resident_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.MemoryReportLedger",
    prefix: "memory-reports-",
    commands: "Oneiroi.Seshat.MemoryReportCommands",
    dispatching:
      ~w(FileMemory ProposeMemoryCorrection AcceptMemoryProposal DeclineMemoryProposal OpenMemoryNotice NoticeWitnessWrite SetReportConsent),
    # Each waits on the eventual `seshat_memory_reports` projection by
    # name (apsu#41): the caller reads the filing, the notice or the
    # consent back next, and a projection new to the log is never strong
    # (conventions §16).
    awaiting:
      for(
        name <-
          ~w(FileMemory ProposeMemoryCorrection AcceptMemoryProposal DeclineMemoryProposal OpenMemoryNotice NoticeWitnessWrite SetReportConsent),
        do: {name, ["seshat_memory_reports"]}
      )

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_memory_reports_router_dispatch, reason,
        command: command.__struct__
      )
end
