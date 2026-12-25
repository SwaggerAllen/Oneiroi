defmodule Oneiroi.Brain.Succession do
  @moduledoc """
  Her succession tools, a succession's wake and trial, and the house's
  tools in a succession's workspace (`systems/brain/succession.md`). This
  module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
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
end
