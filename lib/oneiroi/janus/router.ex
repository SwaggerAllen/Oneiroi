defmodule Oneiroi.Janus.Router do
  @moduledoc "The succession's router: `succession-<resident_id>` (janus#3)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Janus.Succession",
    prefix: "succession-",
    commands: "Oneiroi.Janus.Commands",
    dispatching:
      ~w(ProposeSuccession OpenSuccession DeclineSuccession WithdrawSuccession StopSuccession ClearSuccession RecordFork FailFork RetryFork SetBackup SetAudience SetEnvelope AddToPool RemoveFromPool RequestCheck RecordCheck AddQuestion ProposeQuestion AnswerQuestion RemoveQuestion SelectC0 ProposeC0 AnswerC0 RemoveC0 SetDayShape MarkReady WaiveSeat OpenQuestions ReopenQuestions RemoveJudge RemarkInStep SkipInStep GiveTurn FreezeC0 UnfreezeC0 WritePacket FinishStep SetTag RetireTag InviteJudge JoinPanel LeavePanel StartScreening RecordRun RecordBaseline RetryAnswers RetryStops JudgeRun MarkResultsReady ApplyTag OpenDeliberation StartRound RoomAct EndRoomTurn DraftRecommendation Endorse CallClose CloseRoom RecordServing AskPanel AnswerPanel Nominate NomineeAnswer SayInEncounter EndEncounter Consent SetFarewell GoodbyeDone AskFinal FinalAnswer FinalLapse ChooseNext RecordCutover FailCutover RetryCutover RecordDiscard)

  alias Oneiroi.Janus.Error

  # The command edge's refusal (`Oneiroi.Commanded.Middleware.Actor`): a
  # decision without its note, an actor or an instant missing, a name too
  # long. A refusal of the command's own fields, named as one, never the
  # store's fault (Lily, letters #2276/#2278: a remove with no note read
  # "not recorded on its stream", and invited a retry that could not work).
  defp failed({:refused, problems} = refusal, command) when is_list(problems),
    do:
      Error.caught(:janus_command_refused, :janus_router_refused, refusal,
        command: command.__struct__,
        problems: problems,
        named: Enum.map_join(problems, "; ", &problem_words/1)
      )

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:janus_dispatch_failed, :janus_router_dispatch, reason,
        command: command.__struct__
      )

  defp problem_words(:note_required), do: "this decision carries your note, and none was given"
  defp problem_words(:actor_required), do: "the command named no one acting"
  defp problem_words(:at_required), do: "the command carried no instant"
  defp problem_words(other), do: "the command was refused: #{other}"
end
