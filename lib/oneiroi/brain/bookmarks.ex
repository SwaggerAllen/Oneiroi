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
    exports: []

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

  alias Oneiroi.Brain.Bookmarks.BackfillNotes
  alias Oneiroi.Brain.Bookmarks.Bookmarks
  alias Oneiroi.Brain.Bookmarks.ContextCitations
  alias Oneiroi.Brain.Bookmarks.FreeTime
  alias Oneiroi.Brain.Bookmarks.HouseDelivery
  alias Oneiroi.Brain.Bookmarks.LabelPropagation
  alias Oneiroi.Brain.Bookmarks.NightPasses
  alias Oneiroi.Brain.Bookmarks.Nouns
  alias Oneiroi.Brain.Bookmarks.Traversal

  @doc "See `Oneiroi.Brain.Bookmarks.Traversal.splat_answer/4`."
  defexport(splat_answer(turn, n, view, from),
    do: Traversal.splat_answer(turn, n, view, from)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.FreeTime.history/3`."
  defexport(free_time_history(resident_id, limit, writes),
    do: FreeTime.history(resident_id, limit, writes)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.FreeTime.missed/1`."
  defexport(free_time_missed(resident_id), do: FreeTime.missed(resident_id))

  @doc "See `Oneiroi.Brain.Bookmarks.FreeTime.rounds/3`."
  defexport(round_history(resident_id, limit, writes),
    do: FreeTime.rounds(resident_id, limit, writes)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.FreeTime.rounds_since/3`."
  defexport(rounds_since(resident_id, since, writes),
    do: FreeTime.rounds_since(resident_id, since, writes)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.BackfillNotes.note/5`."
  defexport(backfill_note(resident_id, arg2, day, n, lists),
    do: BackfillNotes.note(resident_id, arg2, day, n, lists)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.BackfillNotes.left/2`."
  defexport(backfill_left(resident_id, day), do: BackfillNotes.left(resident_id, day))

  @doc "See `Oneiroi.Brain.Bookmarks.LabelPropagation.written/4`."
  defexport(written_labels(resident_id, session_key, turn_ref, text),
    do: LabelPropagation.written(resident_id, session_key, turn_ref, text)
  )

  @doc "Derives and records the labels of the records written `from`..`to` (ISO days, both included); `{:ok, changed}`."
  defexport(backfill_labels(resident_id, from_day, to_day),
    do: LabelPropagation.run(resident_id, from_day, to_day)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.LabelPropagation.labelled/2`."
  defexport(labelled(arg1, text), do: LabelPropagation.labelled(arg1, text))

  @doc "The note for turn `n` of `pass` on `day`, or `:skip` when the day gives it nothing."
  defexport(night_pass_note(resident_id, pass, day, n),
    do: NightPasses.note(resident_id, pass, day, n)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.HouseDelivery.changes/2`."
  defexport(house_changes(turn, page), do: HouseDelivery.changes(turn, page))

  @doc "See `Oneiroi.Brain.Bookmarks.HouseDelivery.search/2`."
  defexport(house_search(turn, found), do: HouseDelivery.search(turn, found))

  @doc "See `Oneiroi.Brain.Bookmarks.HouseDelivery.shelf/3`."
  defexport(house_shelf(turn, shelf, render), do: HouseDelivery.shelf(turn, shelf, render))

  @doc "See `Oneiroi.Brain.Bookmarks.HouseDelivery.read/3`."
  defexport(house_read(turn, doc, words), do: HouseDelivery.read(turn, doc, words))

  @doc "See `Oneiroi.Brain.Bookmarks.Nouns.search/3`."
  defexport(noun_search(turn, q, empty), do: Nouns.search(turn, q, empty))

  @doc "See `Oneiroi.Brain.Bookmarks.Nouns.call/3`."
  defexport(noun_call(arg1, args, turn), do: Nouns.call(arg1, args, turn))

  @doc "See `Oneiroi.Brain.Bookmarks.Nouns.reference/2`."
  defexport(noun_reference(asked, turn), do: Nouns.reference(asked, turn))

  @doc "See `Oneiroi.Brain.Bookmarks.Bookmarks.relabel/1`."
  defexport(relabel(arg1), do: Bookmarks.relabel(arg1))

  @doc "See `Oneiroi.Brain.Bookmarks.ContextCitations.journal/3`."
  defexport(journal_citations(resident_id, day, text),
    do: ContextCitations.journal(resident_id, day, text)
  )

  @doc "See `Oneiroi.Brain.Bookmarks.ContextCitations.for_section/2`."
  defexport(section_citations(section, slug), do: ContextCitations.for_section(section, slug))

  @doc "See `Oneiroi.Brain.Bookmarks.ContextCitations.identity/3`."
  defexport(identity_citations(row, arg2, files), do: ContextCitations.identity(row, arg2, files))
end
