defmodule Oneiroi.Seshat.Workspace.ModelImportWorker do
  @moduledoc """
  The read model's one-time imports (seshat#163) on the
  `seshat_house_model` queue, which runs one job at a time.

  - With `space_kind` (`household` or `workspace`) and `space_id`: imports
    that space, once; a space already imported, or a workspace removed
    or gone, is done.
  - With `refold`, a house's id: its units folded again from its rows
    (`ModelImport.refold_units/1`, seshat/household#5).
  - With none, the queue's sweep: queues an import for every space
    with none, and a refold for every house whose units were never
    folded whole (`ModelImport.enqueue_unimported/0`), off the boot
    path, so a new house or workspace is imported too.
  """
  use Oneiroi.Worker, queue: :seshat_house_model

  alias Oneiroi.Seshat.Workspace.ModelImport

  def run(%{"space_kind" => kind, "space_id" => id}) when kind in ["household", "workspace"] do
    case ModelImport.workspace(kind, id) do
      nil -> :ok
      w -> ModelImport.import_space(w)
    end
  end

  def run(%{"refold" => id}), do: ModelImport.refold_units(id)

  def run(args) when map_size(args) == 0, do: ModelImport.enqueue_unimported()
end
