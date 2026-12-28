defmodule Oneiroi.Sunna.Wakes.TaskRoundWorker do
  @moduledoc """
  The sweep of task rounds a restart stranded (seshat/turns#2,
  `TaskRounds.recover/0`): at boot (the crontab's `@reboot`) and every
  minute, since a turn whose node stopped is known lost only once Lifeline
  or the sweep's own bound says its job is gone, which can be well after
  the boot.
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Wakes.TaskRounds

  def run(_args) do
    _moved = TaskRounds.recover()
    :ok
  end
end
