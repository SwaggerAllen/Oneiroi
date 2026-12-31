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

  alias Oneiroi.Seshat.Journal.Errors
  alias Oneiroi.Seshat.Journal.Journals
  alias Oneiroi.Seshat.Journal.Scenes
  alias Oneiroi.Seshat.Journal.Scenes.Ranges

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `oban_queues` registry (apsu#93): a day's render after a
  # row recorded late (seshat/journal#3).
  def oban_queues, do: [{:seshat_journal, []}]

  @doc false
  # The system's `children` registry (apsu#93): its projectors, gathered by
  # `Oneiroi.Seshat.children/0`.
  def children,
    do: [Oneiroi.Seshat.Journal.Projectors.Journal, Oneiroi.Seshat.Journal.Projectors.Scenes]

  @doc "Adds an entry to a day (today in the resident's zone when nil); opens the day row if the schedule has not; renders the day's file."
  defexport(journals_add(resident_id, day, kind, text, actor),
    do: Journals.add(resident_id, day, kind, text, actor)
  )

  @doc "Adds an entry with its register (correction, praise, instruction, play or nil; spec §6.13, P8) and, in `opts`, a `summary:` of at most 2,000 characters for an entry longer than the turn's view shows (seshat#30)."
  defexport(journals_add(resident_id, day, kind, text, register, actor),
    do: Journals.add(resident_id, day, kind, text, register, actor)
  )

  @doc "Adds an entry with its register (correction, praise, instruction, play or nil; spec §6.13, P8) and, in `opts`, a `summary:` of at most 2,000 characters for an entry longer than the turn's view shows (seshat#30)."
  defexport(journals_add(resident_id, day, kind, text, register, actor, opts),
    do: Journals.add(resident_id, day, kind, text, register, actor, opts)
  )

  @doc "A day: its row, its entries in order, and the delta; nil when the schedule never opened it."
  defexport(journals_day(resident_id, day), do: Journals.day(resident_id, day))

  @doc "A day's file words with the rows `held` names replaced in place (janus#109): `held` maps a row's number to the words that stand for it, every other row as the day's file renders it."
  defexport(journals_day_held_out(resident_id, day, held),
    do: Journals.day_held_out(resident_id, day, held)
  )

  @doc "A day's rows with their labels as they stand (kumbukumbu#101, #111), for a check made row by row (janus#109): `[%{number, labels}]`, nil labels where a row kept none."
  defexport(journals_day_labels(resident_id, day), do: Journals.day_labels(resident_id, day))

  @doc "A day file's labels as a kept ledger (kumbukumbu#134): the union of its rows' labels as they stand (her classification, else the labels pass's, else as kept), read at the check, so a row reclassified reclassifies its day; a row with none is unclassified, and an empty day the common room. The file holds their words, so it holds theirs."
  defexport(journals_day_ledger(resident_id, day), do: Journals.day_ledger(resident_id, day))

  @doc "The day a journal day file (or one of its parts) holds, `{:ok, day}`, or `:error` for any other path."
  defexport(journals_day_of(path), do: Journals.day_of(path))

  @doc "The latest days with their deltas, newest first."
  defexport(journals_days(resident_id, limit), do: Journals.days(resident_id, limit))

  @doc "The plan-versus-actuals delta of a day's entries: how many of each kind, how many todos are done, and whether the day was planned and never wrapped, which is what the audit counts (huginn-muninn#15)."
  defexport(journals_delta(entries), do: Journals.delta(entries))

  @doc "Marks a todo done; renders the day's file."
  defexport(journals_done(resident_id, day, number, actor),
    do: Journals.done(resident_id, day, number, actor)
  )

  @doc "The entries written since an instant, oldest first."
  defexport(journals_entries_since(resident_id, since),
    do: Journals.entries_since(resident_id, since)
  )

  @doc "The query of her journal rows at the `{day, number}` pairs recall may show (kumbukumbu/retrieval#5)."
  defexport(journals_recall(resident_id, pairs, today, locked),
    do: Journals.recall(resident_id, pairs, today, locked)
  )

  @doc "The query of her scenes at the `{day, number}` pairs up to a day (kumbukumbu/retrieval#5)."
  defexport(journals_scenes_recall(resident_id, pairs, today),
    do: Journals.scenes_recall(resident_id, pairs, today)
  )

  @doc "Delegates to `Journal.Journals.file_parts/3`."
  defexport(journals_file_parts(resident_id, day, path),
    do: Journals.file_parts(resident_id, day, path)
  )

  @doc "Adds entries an import carried from another platform's notes (seshat #26): each `%{day, kind, text}` in order, held to its shape and not the length limit, then each day's file rendered once, so a day of two hundred notes is one write and one index rather than two hundred. Returns how many were added."
  defexport(journals_import_entries(resident_id, entries, actor),
    do: Journals.import_entries(resident_id, entries, actor)
  )

  @doc "Today's journal as the timeline reads it (brain#67): the day and each row as an event line, its number, kind, instant, opening line and whether a todo is done; never the whole row."
  defexport(journals_lines(resident_id), do: Journals.lines(resident_id))

  @doc "The marks of the listed days she wrote in (sunna#48): day to its delta, counted in one statement; a day with no entry is left out. Counts only, never words."
  defexport(journals_marks(resident_id, days), do: Journals.marks(resident_id, days))

  @doc "Row boundaries from the same renderer as the day file, including split days."
  defexport(journals_parts(resident_id, day, entries),
    do: Journals.parts(resident_id, day, entries)
  )

  @doc "Where a day's file is: `journal/<day>.md`, its first part when it is split."
  defexport(journals_path(day), do: Journals.path(day))

  @doc "A day's narrative as its file reads, each corrected row with its annotations beneath it (seshat#22, #136)."
  defexport(journals_render_annotated(resident_id, day, entries),
    do: Journals.render_annotated(resident_id, day, entries)
  )

  @doc "Renders a day's file again from its rows and their annotations (seshat#22, #136)."
  defexport(journals_rerender(resident_id, day, actor),
    do: Journals.rerender(resident_id, day, actor)
  )

  @doc "Today's journal as the section the brain reads; empty when the day has no entry."
  defexport(journals_text(resident_id), do: Journals.text(resident_id))

  @doc "Today's journal as the brain reads it, with its rows as pieces (kumbukumbu/domains#12): `{text, [%{ref, labels, text}]}`, each piece's words the exact line the row renders to, its labels the row's as they stand."
  defexport(journals_text_pieces(resident_id), do: Journals.text_pieces(resident_id))

  @doc "Days before today, among the last `days` opened, that were planned and never wrapped: the delta the audit reads."
  defexport(journals_unwrapped_days(resident_id, days),
    do: Journals.unwrapped_days(resident_id, days)
  )

  @doc "The written versions and journal rows in `[from, to)`, as kept (kumbukumbu#101's derivation)."
  defexport(journals_written_between(resident_id, from_at, to_at),
    do: Journals.written_between(resident_id, from_at, to_at)
  )

  @doc "The ranges of the scenes named by owner; an owner with no row is left out."
  defexport(ranges_for_owners(resident, owners), do: Ranges.for_owners(resident, owners))

  @doc "The next page of ranges after `cursor` (`[day, number]`, or nil for the first)."
  defexport(ranges_page(resident, cursor, limit), do: Ranges.page(resident, cursor, limit))

  @doc "Reads the days written as prose before the rows into rows, best-effort: each `scenes/<day>.md` in her repository whose day has no rows yet is parsed (`parse/3`); a day that parses cleanly becomes its scenes, closed, and its file is rendered from them; a day that does not stays as prose, untouched, with no rows. With `dry_run: true` nothing is written. Returns `%{rows: [{day, count}], prose: [{day, why}], skipped: [day]}`."
  defexport(scenes_backfill(resident_id, actor, opts),
    do: Scenes.backfill(resident_id, actor, opts)
  )

  @doc "How many scenes each day in `[from, to]` holds, corrections not counted."
  defexport(scenes_counts(resident_id, from, to), do: Scenes.counts(resident_id, from, to))

  @doc "The days with scenes in `[from, to]` (ISO dates, either nil for open), oldest first, each `%{day, complete, closed_at, scenes}` with every row of the day in order: scenes and the corrections of their summaries."
  defexport(scenes_days(resident_id, from, to), do: Scenes.days(resident_id, from, to))

  @doc "The exact day file grouped by owner row, including appended corrections."
  defexport(scenes_file_parts(resident_id, day), do: Scenes.file_parts(resident_id, day))

  @doc "Where a day's scenes are read: `scenes/<day>.md`."
  defexport(scenes_path(day), do: Scenes.path(day))

  @doc "Renders a day's scenes again from its rows and their annotations (seshat#52, #136)."
  defexport(scenes_rerender(resident_id, day, actor),
    do: Scenes.rerender(resident_id, day, actor)
  )

  @doc "What one `scene_write` call does, from its arguments (text keys):"
  defexport(scenes_write(resident_id, args, actor), do: Scenes.write(resident_id, args, actor))
end
