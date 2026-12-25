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
      Oneiroi.Brain.Tools,
      Oneiroi.Brain.Turn,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Janus,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba
    ],
    exports: []

  use Oneiroi.Subsystem, system: :brain, slug: :succession

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Succession.SuccessionTools, 27}
    ]

  alias Oneiroi.Brain.Succession.SuccessionWake

  @doc "See `Oneiroi.Brain.Succession.SuccessionWake.wake/2`."
  defexport(wake(resident_id, note), do: SuccessionWake.wake(resident_id, note))

  @doc "See `Oneiroi.Brain.Succession.SuccessionWake.wake/3`."
  defexport(wake(resident_id, note, session), do: SuccessionWake.wake(resident_id, note, session))

  @doc "See `Oneiroi.Brain.Succession.SuccessionWake.wake/4`."
  defexport(wake(resident_id, note, session, opts),
    do: SuccessionWake.wake(resident_id, note, session, opts)
  )
end
