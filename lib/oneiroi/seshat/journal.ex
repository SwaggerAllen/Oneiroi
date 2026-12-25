defmodule Oneiroi.Seshat.Journal do
  @moduledoc """
  The journal and the scenes (spec §6.5, F29): her days' entries and
  todos, their renders, and the journal aggregate on
  `journal-<resident_id>` (`Journal.Aggregate`). Siblings and the
  system's own facade call it here (apsu#93).
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Annotations,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Tables,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :journal
end
