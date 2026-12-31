defmodule Oneiroi.Sunna.Commands.ScheduleRouter do
  @moduledoc "The schedule aggregate's router: `schedule-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Sunna.Schedules.Schedule",
    prefix: "schedule-",
    commands: "Oneiroi.Sunna.Commands",
    dispatching:
      ~w(CutOverCheckins ConvertCheckins SetCheckin DeleteCheckin FireCheckin MissCheckin DeferWake OpenDay SetFreeTime AddFreeTimeOnce RecordFreeTime RestFreeTime RecordFreeTimeMissed StartRound RecordRound SetRounds PlanFreeTime RecordPlanningTurn SetQuietHours SetWorkInQuietHours SetDate RemoveDate MarkHour WakeForLetters SetHousePrompt ManifestWake ReadWake FailWake FailLettersWake)

  alias Oneiroi.Sunna.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:sunna_dispatch_failed, :sunna_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:sunna_recorded_late, :sunna_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
