defmodule Oneiroi.Seshat.Workspace.ModelImportWorker do
  @moduledoc """
  The read model's one-time imports (seshat#163) on the
  `seshat_house_model` queue, which runs one job at a time.

  - With `space_kind` (`household` or `workspace`) and `space_id`: imports
    that space, once; a space already imported, or a workspace removed
    or gone, is done.
  - With neither, the queue's sweep: queues an import for every space
    with none (`ModelImport.enqueue_unimported/0`), off the boot path,
    so a new house or workspace is imported too.
  """
  use Oneiroi.Worker, queue: :seshat_house_model

  alias Oneiroi.Seshat.Workspace.ModelImport

  def run(%{"space_kind" => kind, "space_id" => id}) when kind in ["household", "workspace"] do
    case ModelImport.workspace(kind, id) do
      nil -> :ok
      w -> ModelImport.import_space(w)
    end
  end

  def run(args) when map_size(args) == 0, do: ModelImport.enqueue_unimported()
end
