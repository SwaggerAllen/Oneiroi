defmodule Oneiroi.Sunna.Work.TaskTurnWorker do
  @moduledoc """
  One conversation turn of a resident's task session (`TaskTurns.run/1`,
  sunna/work#3): a round's or a mention's, on the `sunna_work` queue. A
  held turn snoozes, the same job, never a second one. A turn that raises
  still tells its round it ended, unposted, and raises on so the failure
  is kept where the operator reads it.
  """
  use Oneiroi.Worker, queue: :sunna_work, max_attempts: 1

  alias Oneiroi.Sunna.Work.TaskTurns

  def run(args) do
    TaskTurns.run(args)
  rescue
    e ->
      _ = TaskTurns.failed(args)
      reraise e, __STACKTRACE__
  end
end
