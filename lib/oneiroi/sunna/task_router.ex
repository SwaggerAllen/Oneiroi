defmodule Oneiroi.Sunna.TaskRouter do
  @moduledoc """
  A house queue task's router (sunna#124): `task-<household_id>-<task>`,
  one stream for each task, named by the household and the task's number
  (`identity/1`).
  """
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Sunna.QueueTask",
    prefix: "task-",
    by: :identity,
    # A task wait's clearing is the release manager's (sunna#125, #144):
    # it waits for the queue's projection alone, never for the manager
    # dispatching it.
    consistency_of: [{"ClearTaskWait", ["sunna_queue"]}],
    commands: "Oneiroi.Sunna.QueueCommands",
    dispatching:
      ~w(OpenTask TakeActivity FinishActivity SkipActivity BlockActivity ReopenActivity HandOffActivity SettleMerge FailActivity AssignActivity DecideReview DropTask ArchiveTask FillSlot AttachDocument DetachDocument EditLayers MoveToOwnLayer AttachPr SetTaskWait ClearTaskWait AddQuestion RouteQuestion SettleRelease NoteTask SettleAutoMerge HoldAutoMerge StandWaiver WithdrawWaiver NoticeWitness)

  alias Oneiroi.Sunna.Error

  @doc "A task's stream, after its prefix: `<household_id>-<task>`."
  @spec identity(map()) :: String.t() | nil
  def identity(%{id: household_id, task: n}) when is_binary(household_id) and is_integer(n),
    do: "#{household_id}-#{n}"

  def identity(_command), do: nil

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:sunna_queue_dispatch_failed, :sunna_task_router_dispatch, reason,
        command: command.__struct__
      )
end
