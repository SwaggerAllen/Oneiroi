defmodule Oneiroi.Sunna.Backlog.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_queue_sort_changed, "the dependency preview is stale",
       remedy: "Recompute the batch order."}
    ]
  end
end
