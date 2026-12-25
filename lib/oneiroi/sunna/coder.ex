defmodule Oneiroi.Sunna.Coder do
  @moduledoc """
  Her coder (systems/sunna/coder.md): the coding role, primary and secondary, bindings to the primary's conversations, handoffs, slots and caps, and delegated runs.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu
    ],
    exports: [Bells, Bindings, Coders, Delegations, Slots, Sweeps]
end
