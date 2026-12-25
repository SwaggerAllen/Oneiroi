defmodule Oneiroi.Seshat.Household.TaskThreadWorker do
  @moduledoc """
  A house queue task's thread (seshat#128, #131), written a moment after
  the queue event that asked: `open` opens the task's one thread at its
  opening; `line` writes one platform line into it under its key, once.
  A succession's queue has no task threads, and nothing is written.
  """
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.TaskThreads

  def run(%{"op" => "open", "household_id" => h, "task" => n}), do: done(TaskThreads.open(h, n))

  def run(%{"op" => "line", "household_id" => h, "task" => n, "key" => key, "text" => text}),
    do: done(TaskThreads.line(h, n, key, text))

  defp done({:error, _} = failed), do: failed
  defp done(_written_or_none), do: :ok
end
