defmodule Oneiroi.Seshat.MemoryReports.MemoryReportsRouter do
  @moduledoc "The memory door's router (seshat#134): `memory-reports-<resident_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.MemoryReports.MemoryReportLedger",
    prefix: "memory-reports-",
    commands: "Oneiroi.Seshat.MemoryReports.Commands",
    dispatching:
      ~w(ChangeMemoryConsent MoveMemoryEffect FileMemory ProposeMemoryCorrection AcceptMemoryProposal DeclineMemoryProposal OpenMemoryNotice NoticeWitnessWrite),
    # Each waits on the eventual `seshat_memory_reports` projection by
    # name (apsu#41): the caller reads the filing or the notice back
    # next, and a projection new to the log is never strong
    # (conventions §16).
    awaiting:
      for(
        name <-
          ~w(ChangeMemoryConsent MoveMemoryEffect FileMemory ProposeMemoryCorrection AcceptMemoryProposal DeclineMemoryProposal OpenMemoryNotice NoticeWitnessWrite),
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

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(
        :seshat_recorded_late,
        :seshat_memory_reports_router_late,
        :consistency_timeout,
        command: command.__struct__
      )
end
