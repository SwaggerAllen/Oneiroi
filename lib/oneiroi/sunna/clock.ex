defmodule Oneiroi.Sunna.Clock do
  @moduledoc """
  Her local time, pure (systems/sunna/clock.md).
  """
  use Boundary,
    deps: [],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :clock
end
