defmodule Oneiroi.Brain.Bookmarks do
  @moduledoc """
  Her memory tools (`systems/brain/bookmarks.md`): bookmarks, revisions,
  positions, seeds, habits, nouns, traversal, the door, feedback,
  citations, conversations read back and the night passes' notes. This
  module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Gaia,
      Oneiroi.HuginnMuninn,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna,
      Oneiroi.Xenia
    ],
    exports: [
      BackfillNotes,
      Bookmarks,
      ContextCitations,
      FreeTime,
      HouseDelivery,
      LabelPropagation,
      NightPasses,
      Nouns
    ]
end
