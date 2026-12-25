defmodule Oneiroi.Sunna.Backlog do
  @moduledoc """
  The backlog (systems/sunna/backlog.md): the house queue's one order, batches by hand or rule, and the dependency sort.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Rules
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :backlog

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Backlog.Errors.all()
end
