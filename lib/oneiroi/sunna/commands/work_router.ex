defmodule Oneiroi.Sunna.Commands.WorkRouter do
  @moduledoc "The work line aggregate's router (sunna#33, #102): `work-<resident_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Sunna.Work.Line",
    prefix: "work-",
    commands: "Oneiroi.Sunna.Commands",
    dispatching:
      ~w(RestWork ResetWorkRuns ResetActivityRuns RenewActivityRuns SkipCareWait ResumeWork ChangeCheckinRun ChangeStepRun StartActivityRun EndActivityRun TurnActivityRun EndActivityRunTurn HoldActivityRun CheckActivityRunTurn SetWorkParallel SetClaudeCodeCaps RecordCoderNotice HoldRunStep LiftRunHold OpenWorkSession ReleaseWorkSession EndWorkSessionTurn AgreeWorkReads)

  alias Oneiroi.Sunna.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  # A bounded field over its bound (the command's own check), named,
  # never read as a stream fault (sunna#36, platform report #7).
  defp failed({:refused, problems}, _command) when is_list(problems),
    do: Error.new(:sunna_work_invalid, :sunna_work_router_refused)

  defp failed(reason, command),
    do:
      Error.caught(:sunna_dispatch_failed, :sunna_work_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:sunna_recorded_late, :sunna_work_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
