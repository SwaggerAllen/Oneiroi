defmodule Oneiroi.Sunna.Rules do
  @moduledoc """
  Pure decisions on the queue's and the work line's shapes (systems/sunna/rules.md): no store, no clock, no effects.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :rules

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Rules.Errors.all()
end
