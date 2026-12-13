defmodule Oneiroi.Seshat.Household.ModelImport do
  @moduledoc """
  A space's one-time import into the read model (seshat#163), one space
  at a time on the `seshat_house_model` queue, off the boot path and off
  every request.

  - `import_space/1`, under the house's lock, reads the repository's tree
    at its head and its blobs once (bounded as sima-qian#90 bounds them)
    and records each file as a `HouseFileWritten` event and the import's
    close as `HouseImported`, which the projection folds like any other.
  - `enqueue_unimported/0` queues an import for every house and open
    succession workspace with none. An import runs once per space, ever:
    the rows persist, and a space imported is never queued again.

  Never by replaying a log (apsu#39). Not built yet: each answers
  `:not_built`, which the build drops from its spec.
  """

  alias Oneiroi.Seshat.Workspace

  @doc "Imports a space's files at its head as events, once (seshat#163)."
  @spec import_space(Workspace.t()) :: :ok | {:error, term()} | :not_built
  def import_space(%Workspace{}), do: :not_built

  @doc "Queues an import for every house and open succession workspace not yet imported, one at a time (seshat#163)."
  @spec enqueue_unimported() :: :ok | {:error, term()} | :not_built
  def enqueue_unimported, do: :not_built
end
