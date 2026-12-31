defmodule Oneiroi.Sunna.Commands.TaskRouter do
  @moduledoc """
  A house queue task's router (sunna#124): `task-<household_id>-<task>`,
  one stream for each task, named by the household and the task's number
  (`identity/1`).
  """
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Sunna.Queue.Task",
    prefix: "task-",
    by: :identity,
    # A task wait's clearing is the release manager's (sunna#125, #144):
    # it waits for the queue's projection alone, never for the manager
    # dispatching it.
    consistency_of: [{"ClearTaskWait", ["sunna_queue"]}],
    commands: "Oneiroi.Sunna.Commands.Queue",
    dispatching:
      ~w(ChangeMark OpenTask TakeActivity FinishActivity SkipActivity SkipNothingToDo BlockActivity ReopenActivity HandOffActivity EndBinding ResumeBinding MoveBinding SettleBinding BlockForLimit SettleMerge FailActivity AssignActivity DecideReview DropTask RestoreTask ArchiveTask FillSlot AttachDocument DetachDocument EditLayers ChangeGate MoveToOwnLayer AttachPr RespellArtifacts SetTaskWait ClearTaskWait AddQuestion AnswerQuestion WithdrawQuestion RouteQuestion SettleRelease NoteTask SettleAutoMerge HoldAutoMerge StandWaiver WithdrawWaiver NoticeWitness ReturnPr HoldMergePass RecordRerun LapseApprovals ResetTask ListenActivity EndListen RestStep LiftRest RecordSessionCall CountSessionTurn RecordSessionLetter HoldStep ReleaseHold UnattachFiling WithdrawHeldClose TakeHeldClose DecideTriage SortTask FoldIn)

  require Logger

  alias Oneiroi.Sunna.Error

  @doc "A task's stream, after its prefix: `<household_id>-<task>`."
  @spec identity(map()) :: String.t() | nil
  def identity(%{id: household_id, task: n}) when is_binary(household_id) and is_integer(n),
    do: "#{household_id}-#{n}"

  def identity(_command), do: nil

  # The command edge's refusal (`Oneiroi.Commanded.Middleware.Actor`): a
  # decision without its note, an actor or an instant missing, a name too
  # long. Named as a refusal of the command's own fields, never the
  # store's fault: a review decided without its note read "not recorded,
  # try again", and the reviewer retried a call that could never succeed
  # (task #54, platform reports #58 and #59).
  defp failed({:refused, problems} = refusal, command) when is_list(problems),
    do:
      Error.caught(:sunna_queue_command_refused, :sunna_task_router_refused, refusal,
        command: command.__struct__,
        problems: problems,
        named: Enum.map_join(problems, "; ", &problem_words/1)
      )

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  # Logged with its cause's class (task #54, report #62: an approval
  # with its note and pin came back "not recorded" twice, and nothing
  # anywhere said why), so a repeat names what failed.
  defp failed(reason, command) do
    error =
      Error.caught(:sunna_queue_dispatch_failed, :sunna_task_router_dispatch, reason,
        command: command.__struct__
      )

    Logger.error(
      "sunna: a task's command failed on the command bus and may have been recorded " <>
        "(#{inspect(command.__struct__)})",
      [component: "sunna"] ++ Oneiroi.Error.metadata(error)
    )

    error
  end

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:sunna_recorded_late, :sunna_task_router_late, :consistency_timeout,
        command: command.__struct__
      )

  defp problem_words(:note_required), do: "this decision carries your note, and none was given"
  defp problem_words(:actor_required), do: "the command named no one acting"
  defp problem_words(:at_required), do: "the command carried no instant"
  defp problem_words(other), do: "the command was refused: #{other}"
end
