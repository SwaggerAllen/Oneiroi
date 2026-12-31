defmodule Oneiroi.Sunna.Queue.ProjectMoveHandler do
  @moduledoc "A project change that moves the index starts its one durable job (sunna/queue#104)."
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_task_project_moves",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Sunna.Events.Queue.TaskProjectChanged
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%TaskProjectChanged{} = e, _) when e.old_path != e.new_path do
    with {:ok, _} <- ProjectMoveWorker.enqueue(e.id, e.move_id, :start), do: :ok
  end

  def handle(_, _), do: :ok
end
