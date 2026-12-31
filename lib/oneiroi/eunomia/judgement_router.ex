defmodule Oneiroi.Eunomia.JudgementRouter do
  @moduledoc "The judgement router: `judgement-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Eunomia.Judgement",
    prefix: "judgement-",
    commands: "Oneiroi.Eunomia.JudgementCommands",
    dispatching:
      ~w(TakePosition ReplacePosition CheckDispute SettleDispute RecordNight FailNight LogPrediction ResolvePrediction SetJudgeModel RunAudit FailAudit RaiseAuditFlag ApproveAuditFlag DeleteAuditFlag RunWash FailWash RaiseWashFlag ResolveWashFlag)

  alias Oneiroi.Eunomia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:eunomia_dispatch_failed, :eunomia_judgement_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:eunomia_recorded_late, :eunomia_judgement_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
