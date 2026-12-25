defmodule Oneiroi.Brain.Bookmarks do
  @moduledoc """
  Her memory tools (`systems/brain/bookmarks.md`): bookmarks, revisions,
  positions, seeds, habits, nouns, traversal, the door, feedback,
  citations, conversations read back and the night passes' notes. This
  module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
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

  use Oneiroi.Subsystem, system: :brain, slug: :bookmarks

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def errors,
    do: [
      {:brain_intention_position_absent,
       "a change intention aimed at a position names one of hers that exists, by number (brain#176); that one does not, and nothing was written",
       remedy: "position_list names her positions and their numbers"},
      {:brain_intention_position_change_absent,
       "an intention on a position closes as acted by naming the position that replaced it since the intention was recorded (brain#176); none such is found",
       remedy:
         "replace the position with position_replace first and name the new one, or close the intention as dropped with a note"}
    ]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Bookmarks.Judgement, 1},
      {Oneiroi.Brain.Bookmarks.Conversations, 2},
      {Oneiroi.Brain.Bookmarks.Practice, 3},
      {Oneiroi.Brain.Bookmarks.Bookmarks, 4},
      {Oneiroi.Brain.Bookmarks.Traversal, 5},
      {Oneiroi.Brain.Bookmarks.Domains, 6},
      {Oneiroi.Brain.Bookmarks.Nouns, 8},
      {Oneiroi.Brain.Bookmarks.Seeds, 9},
      {Oneiroi.Brain.Bookmarks.Schedule, 12},
      {Oneiroi.Brain.Bookmarks.MemoryReports, 16}
    ]
end
