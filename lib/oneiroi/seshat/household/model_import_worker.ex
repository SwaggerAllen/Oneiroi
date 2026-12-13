defmodule Oneiroi.Seshat.Household.ModelImportWorker do
  @moduledoc """
  Imports one space into the read model (seshat#163) on the
  `seshat_house_model` queue, which runs one job at a time. Its args:
  `space_kind` (`household` or `workspace`) and `space_id`. Not built
  yet: a job is cancelled.
  """
  use Oneiroi.Worker, queue: :seshat_house_model

  def run(%{"space_kind" => _kind, "space_id" => _id}), do: {:cancel, :not_built}
end
