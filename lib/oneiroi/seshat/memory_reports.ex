defmodule Oneiroi.Seshat.MemoryReports do
  @moduledoc """
  The memory door (seshat#134 to #141, gaia#67, #68, kumbukumbu#147,
  brain#177): one door for what went wrong with her memory, a correction
  or a not-found. Every filing is one private part for the dyad and one
  platform report that describes it without the words; nobody chooses an
  audience.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `MemoryReports.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Annotations,
      Oneiroi.Seshat.Journal,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Provenance,
      Oneiroi.SimaQian
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :memory_reports

  alias Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker
  alias Oneiroi.Seshat.MemoryReports.Consent
  alias Oneiroi.Seshat.MemoryReports.Errors
  alias Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker
  alias Oneiroi.Seshat.MemoryReports.Notices
  alias Oneiroi.Seshat.MemoryReports.ReportMatches
  alias Oneiroi.Seshat.MemoryReports.Service

  @doc "Preview or answer one filing’s consent (seshat/memory_reports#8)."
  defexport(consent(id, attrs, actor, turn), do: Consent.decide(id, attrs, actor, turn))

  @doc "The consent decisions for a filing’s reading copy."
  defexport(consent_history(id, number), do: Consent.history(id, number))

  @doc "The dyad’s consent readback."
  defexport(consent_state(filing, viewer), do: Consent.state(filing, viewer))

  @doc "Unanswered asks for one party (brain/needs_you#2)."
  defexport(consent_asks(id, party), do: Consent.asks(id, party))

  @doc "Whether the triage list should mention a consented part."
  defexport(consented?(key), do: Consent.visible?(key))

  @doc "The operator’s consent panel, filtered at read time (gaia#91)."
  defexport(operator_consent(key), do: Consent.operator(key))

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `children` registry (apsu#93): its projector, gathered by
  # `Oneiroi.Seshat.children/0`.
  def children,
    do: [
      # The memory door's filings, proposals and notices
      # (seshat#134 to #141): eventual, from the log's current end.
      Oneiroi.Seshat.MemoryReports.Projectors.MemoryReports
    ]

  @doc false
  # The system's `oban_queues` registry (apsu#93): its queues and crons, gathered by
  # `Oneiroi.Seshat.oban_queues/0`.
  def oban_queues,
    do: [
      {:seshat_nightly,
       cron: [{"@reboot", Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker}]},
      # The memory door's recovery: a filing's report the platform did
      # not send before it stopped (seshat#134).
      {:seshat_memory_reports,
       cron: [{"*/5 * * * *", Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker}]}
    ]

  @doc false
  # The system's `ports` registry (apsu#93): the ports this subsystem
  # implements for a sibling, found by `Citations.Ports` at run time.
  def ports,
    do: [{Oneiroi.Seshat.Library.WitnessWritePort, Oneiroi.Seshat.MemoryReports.Notices}]

  @doc "Delegates to `MemoryReports.AnnotationRefreshWorker.run/1`."
  defexport(annotation_refresh_worker_run(arg1), do: AnnotationRefreshWorker.run(arg1))

  @doc "The corrections beside a record (seshat#136, #141), oldest first."
  defexport(annotations(resident_id, subject), do: Service.annotations(resident_id, subject))

  @doc "Her answer to his correction (seshat#137): accepted, it lands as hers with him its proposer, after its base is checked again (#135), and makes his notice and the report; declined, with her note, nothing."
  defexport(answer(resident_id, number, accept, note, actor),
    do: Service.answer(resident_id, number, accept, note, actor)
  )

  @doc "Her answer to his correction (seshat#137): accepted, it lands as hers with him its proposer, after its base is checked again (#135), and makes his notice and the report; declined, with her note, nothing."
  defexport(answer(resident_id, number, accept, note, actor, turn),
    do: Service.answer(resident_id, number, accept, note, actor, turn)
  )

  @doc "Files a correction or a not-found, or answers its preview (gaia#67)."
  defexport(file(resident_id, attrs, actor), do: Service.file(resident_id, attrs, actor))

  @doc "Files a correction or a not-found, or answers its preview (gaia#67)."
  defexport(file(resident_id, attrs, actor, turn),
    do: Service.file(resident_id, attrs, actor, turn)
  )

  @doc "One filing whole (seshat#141): both parts, the report as it was sent, its status as the platform moved it, and for a correction its notice and whether it is read. The notice's recipient reading it opens it (seshat#139); the sender's reading marks nothing."
  defexport(get(resident_id, number, actor, turn),
    do: Service.get(resident_id, number, actor, turn)
  )

  @doc "Ends lapsed each of her event effects that what she has since recorded overtakes (seshat/memory_reports#6)."
  defexport(overtaken(resident_id), do: Service.overtaken(resident_id))

  @doc "Ends resolved each occurrence-miscomputed effect whose report the platform resolved (seshat/memory_reports#6)."
  defexport(resolve_handled(), do: Service.resolve_handled())

  @doc "Her filings, newest first: the dyad's alone."
  defexport(list(resident_id), do: Service.list(resident_id))

  @doc "Delegates to `MemoryReports.MemoryReportSweepWorker.run/1`."
  defexport(memory_report_sweep_worker_run(args), do: MemoryReportSweepWorker.run(args))

  @doc "Checks a requested move before dispatch, and again against the stream in the ledger."
  defexport(move(id, attrs, actor, turn), do: Service.move(id, attrs, actor, turn))

  @doc "The notices for `to` (`witness` or `resident`), unread first and then newest first; listing marks nothing read."
  defexport(notices(resident_id, to), do: Service.notices(resident_id, to))

  @doc "Records the notice for a write of his to `path` with `content`; `:ok` whatever the store says, as a write has landed."
  defexport(notices_witness_wrote(resident_id, path, content, actor),
    do: Notices.witness_wrote(resident_id, path, content, actor)
  )

  @doc "Opens a notice (seshat#139), its recipient's act alone: `filing:<n>` or `write:<n>`. Opening it again is nothing."
  defexport(open_notice(resident_id, notice, actor),
    do: Service.open_notice(resident_id, notice, actor)
  )

  @doc "The report as the filer is shown it before it goes (gaia#67): the report, its text and its code."
  defexport(preview(report), do: Service.preview(report))

  @doc "His correction proposals, newest first."
  defexport(proposals(resident_id), do: Service.proposals(resident_id))

  @doc "A filing as the readback shows it: the row, the report as sent with its status, and the notice."
  defexport(readback(resident_id, f, turn), do: Service.readback(resident_id, f, turn))

  @doc "The reasons each kind takes (seshat#138)."
  defexport(reasons(), do: Service.reasons())

  @doc "Sends every filing's platform report that is not yet sent (seshat#134): a filing whose landing outran its report, the platform stopping between the two or the report's dispatch failing. Read across every resident under the platform scope, filings older than `grace_seconds` alone (a filing under way sends its own); each is sent with its reporter, keyed by the filing, so a report already sent, by a retry or a sweep beside this one, is never sent twice. Returns the keys sent."
  defexport(recover(), do: Service.recover())

  @doc "Sends every filing's platform report that is not yet sent (seshat#134): a filing whose landing outran its report, the platform stopping between the two or the report's dispatch failing. Read across every resident under the platform scope, filings older than `grace_seconds` alone (a filing under way sends its own); each is sent with its reporter, keyed by the filing, so a report already sent, by a retry or a sweep beside this one, is never sent twice. Returns the keys sent."
  defexport(recover(grace_seconds), do: Service.recover(grace_seconds))

  @doc "Delegates to `MemoryReports.ReportMatches.bookmarks/6`."
  defexport(report_matches_bookmarks(id, current, vector, floor, mode, numbers),
    do: ReportMatches.bookmarks(id, current, vector, floor, mode, numbers)
  )

  @doc "`bookmarks/6` for each of a turn's paragraph vectors (nil for none), the filings read and their faces embedded once for them all."
  defexport(report_matches_bookmarks_many(id, current, vectors, floor, mode, numbers),
    do: ReportMatches.bookmarks_many(id, current, vectors, floor, mode, numbers)
  )

  @doc "Delegates to `MemoryReports.ReportMatches.library/8`."
  defexport(report_matches_library(id, turn, vector, model, actor, purpose, hits, limit),
    do: ReportMatches.library(id, turn, vector, model, actor, purpose, hits, limit)
  )

  @doc "Delegates to `MemoryReports.ReportMatches.room/1`."
  defexport(report_matches_room(turn), do: ReportMatches.room(turn))

  @doc "Delegates to `MemoryReports.ReportMatches.transcripts/1`."
  defexport(report_matches_transcripts(turn), do: ReportMatches.transcripts(turn))

  @doc "Delegates to `MemoryReports.ReportMatches.visible?/2`."
  defexport(report_matches_visible?(f, room), do: ReportMatches.visible?(f, room))

  @doc "The version a correction of `subject` binds to now (seshat#135), for a route to show beside the record it offers to correct: `{:ok, version}`, or the refusal a correction of it would meet."
  defexport(subject_version(resident_id, subject),
    do: Service.subject_version(resident_id, subject)
  )
end
