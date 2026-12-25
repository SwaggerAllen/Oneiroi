defmodule Oneiroi.Sunna.Queue.Moves do
  @moduledoc """
  The household lock shared by task moves, wait setting and Apply
  (sunna#127, sunna#247). Dispatch includes the strong queue projection.
  """

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.TaskRouter

  # These exemptions cannot close, archive or reopen a member.
  # In particular ClearTaskWait must run while the
  # move that released it is still waiting for the release manager.
  @unlocked [
    C.TakeActivity,
    C.HandOffActivity,
    C.NoteTask,
    C.BlockActivity,
    C.BlockForLimit,
    C.RestStep,
    C.LiftRest,
    C.SettleBinding,
    C.EndListen,
    C.AddQuestion,
    C.NoticeWitness,
    C.ClearTaskWait,
    # A delegated session's own counts and records (sunna#267, brain#225).
    C.CountSessionTurn,
    C.RecordSessionCall,
    C.RecordSessionLetter
  ]

  # SetTaskWait locks before reading waits and OpenTask before numbering,
  # since a saved rule can claim the new task immediately.
  def dispatch_move(%type{} = command)
      when type in @unlocked or type in [C.SetTaskWait, C.OpenTask],
      do: TaskRouter.dispatch_sited(command)

  def dispatch_move(command),
    do: locked(command.id, fn -> TaskRouter.dispatch_sited(command) end)

  # Four randomized backoffs, before the multi-second retries.
  @retries 4
  def locked(id, fun) do
    # Keep the existing resource name across rolling deploys. This is
    # a lock identifier, independent of the module calling us.
    key = {{:"Elixir.Oneiroi.Sunna.Queue.Service", :waits, id}, self()}

    # A check-in can dispatch several moves under one household lock.
    # A nested :global.trans would release the outer lock on return.
    if Process.get(key), do: fun.(), else: acquire(key, fun)
  end

  defp acquire(key, fun) do
    run = fn ->
      Process.put(key, true)

      try do
        fun.()
      after
        Process.delete(key)
      end
    end

    case :global.trans(key, run, [node() | Node.list()], @retries) do
      :aborted -> {:error, Error.new(:sunna_queue_lock_busy, :sunna_queue_household_lock)}
      result -> result
    end
  end
end
