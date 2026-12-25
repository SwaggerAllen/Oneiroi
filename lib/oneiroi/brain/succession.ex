defmodule Oneiroi.Brain.Succession do
  @moduledoc """
  Her succession tools, a succession's wake and trial, and the house's
  tools in a succession's workspace (`systems/brain/succession.md`). This
  module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
      Oneiroi.Brain,
      Oneiroi.Brain.Tools,
      Oneiroi.Brain.Turn,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Janus,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba
    ],
    exports: [
      SuccessionWake
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :succession

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Succession.SuccessionTools, 27}
    ]
end
