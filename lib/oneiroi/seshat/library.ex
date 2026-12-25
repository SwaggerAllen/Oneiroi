defmodule Oneiroi.Seshat.Library do
  @moduledoc """
  The library (spec §6.5): her documents, their index, versions and
  leases, the pieces and the theme, and the library aggregate on
  `library-<resident_id>` (`Library.Aggregate`). Siblings and the
  system's own facade call it here (apsu#93).
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Annotations,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Tables,
      Oneiroi.SimaQian
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :library
end
