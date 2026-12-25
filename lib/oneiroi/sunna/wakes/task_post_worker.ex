defmodule Oneiroi.Sunna.Wakes.TaskPostWorker do
  @moduledoc """
  One wake on a task delivered to one member (sunna#189's one
  destination, `TaskWakes.deliver/1`): a person's post, a platform line
  (sunna#190), or a resident's own post from her chat carried to her task
  session as context. Unique on the household, task, post or line and
  recipient, so each member is woken once an event.
  """
  use Oneiroi.Worker, queue: :sunna_work

  require Logger

  alias Oneiroi.Sunna.Wakes.TaskWakes

  def run(args) do
    case TaskWakes.deliver(args) do
      {:ok, _where} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "task ##{args["task"]} wake for #{args["recipient"]} not delivered: #{inspect(reason)}"
        )

        :ok
    end
  end
end
