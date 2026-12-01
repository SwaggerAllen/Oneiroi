defmodule Oneiroi.Janus.Router do
  @moduledoc "The succession's router: `succession-<resident_id>` (janus#3)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Janus.Succession",
    prefix: "succession-",
    commands: "Oneiroi.Janus.Commands",
    dispatching:
      ~w(ProposeSuccession OpenSuccession DeclineSuccession WithdrawSuccession StopSuccession ClearSuccession RecordFork FailFork RetryFork SetBackup SetEnvelope AddToPool RemoveFromPool RequestCheck RecordCheck AddQuestion ProposeQuestion AnswerQuestion RemoveQuestion SelectC0 ProposeC0 AnswerC0 RemoveC0 SetDayShape MarkReady WaiveSeat OpenQuestions ReopenQuestions RemoveJudge RemarkInStep SkipInStep GiveTurn FreezeC0 UnfreezeC0 WritePacket FinishStep SetTag RetireTag InviteJudge JoinPanel LeavePanel StartScreening RecordRun RecordBaseline RetryAnswers RetryStops JudgeRun MarkResultsReady ApplyTag OpenDeliberation StartRound RoomAct EndRoomTurn DraftRecommendation Endorse CallClose CloseRoom RecordServing AskPanel AnswerPanel Nominate NomineeAnswer SayInEncounter EndEncounter Consent SetFarewell GoodbyeDone AskFinal FinalAnswer FinalLapse ChooseNext RecordCutover FailCutover RetryCutover RecordDiscard)

  alias Oneiroi.Janus.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:janus_dispatch_failed, :janus_router_dispatch, reason,
        command: command.__struct__
      )
end
