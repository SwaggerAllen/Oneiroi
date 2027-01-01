defmodule Oneiroi.Seshat.Library do
  @moduledoc """
  The library (spec §6.5): her documents, their index, versions and
  leases, the pieces and the theme, and the library aggregate on
  `library-<resident_id>` (`Library.Aggregate`). Siblings and the
  system's own facade call it here (apsu#93).
  """

  use Boundary,
    deps: [
      # A connection the store closed during an index group (seshat/library#4).
      DBConnection,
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
      Oneiroi.SimaQian,
      # A write's live plugin run (sunna/queue#39): the work kind's guard.
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export behaviour MemoryReports implements, found through the ports registry
      WitnessWritePort
    ]

  use Oneiroi.Subsystem, system: :seshat, slug: :library

  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.Errors
  alias Oneiroi.Seshat.Library.EventRecall
  alias Oneiroi.Seshat.Library.Events
  alias Oneiroi.Seshat.Library.EventTime
  alias Oneiroi.Seshat.Library.Goals
  alias Oneiroi.Seshat.Library.Index
  alias Oneiroi.Seshat.Library.IndexWorker
  alias Oneiroi.Seshat.Library.Landed
  alias Oneiroi.Seshat.Library.Leases
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Library.NounView
  alias Oneiroi.Seshat.Library.Palette
  alias Oneiroi.Seshat.Library.PassageSplitter
  alias Oneiroi.Seshat.Library.Pastes
  alias Oneiroi.Seshat.Library.PieceReviews
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Library.PluginFiles
  alias Oneiroi.Seshat.Library.Published
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.Seshat.Library.RowsFiles
  alias Oneiroi.Seshat.Library.Theme
  alias Oneiroi.Seshat.Library.UserKinds
  alias Oneiroi.Seshat.Library.Versions
  alias Oneiroi.Seshat.Library.WorkFiles

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `config` registry (apsu#93): its settings, gathered by
  # `Oneiroi.Seshat.config/0`.
  def config do
    [
      {:embedding_model, "SESHAT_EMBEDDING_MODEL",
       default: "openai/text-embedding-3-small",
       usage:
         "the embedding model, pinned platform-wide (spec §6.5): a change re-embeds every file on its next index run; the default is the model the spec's width was taken from, not measured here"},
      {:embedding_width, "SESHAT_EMBEDDING_WIDTH",
       cast: :integer,
       default: "1536",
       tag: :bound,
       usage:
         "the width of the index's vectors, spec §6.5's 1,536; the column is declared at this width, so a model answering another width fails the run rather than the table"},
      {:chunk_chars, "SESHAT_CHUNK_CHARS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "one paragraph per chunk, cut at this many characters; a guess at what a search wants back, not measured"},
      # One request held every chunk of a library until Lily's import was
      # sized: about 549,000 tokens in one call, where OpenAI documents an
      # embeddings request at most 2,048 inputs and 300,000 tokens. Both
      # bounds are guesses set well under those documented limits, not
      # measured against OpenRouter.
      {:embed_batch_inputs, "SESHAT_EMBED_BATCH_INPUTS",
       cast: :integer,
       default: "256",
       tag: :bound,
       usage:
         "the most chunks one embedding request carries; an index run sends as many requests as its chunks need, under OpenAI's documented 2,048 inputs; a bound, not measured"},
      {:embed_batch_chars, "SESHAT_EMBED_BATCH_CHARS",
       cast: :integer,
       default: "400000",
       tag: :bound,
       usage:
         "the most characters one embedding request carries, about 100,000 tokens at four bytes a token, under OpenAI's documented 300,000 tokens a request; a bound, not measured"},
      {:document_bytes, "SESHAT_DOCUMENT_BYTES",
       cast: :integer,
       default: "262144",
       tag: :bound,
       usage:
         "the most a file written through the flow may hold, spec §6.6's 256 KiB per note carried here; a bound"},
      {:search_limit, "SESHAT_SEARCH_LIMIT",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage: "how many chunks a search returns at most; a bound"},
      {:search_timeout_ms, "SESHAT_SEARCH_TIMEOUT_MS",
       cast: :integer,
       default: "10000",
       tag: :bound,
       usage:
         "the statement timeout of the library's search by meaning and the one search's library half in milliseconds, as the transcript search's KUMBUKUMBU_SEARCH_TIMEOUT_MS; past it the search answers from the chunk index's approximate read, said as such, under the same bound (seshat#198)"},
      {:index_write_timeout_ms, "SESHAT_INDEX_WRITE_TIMEOUT_MS",
       cast: :integer,
       default: "120000",
       tag: :bound,
       usage:
         "how long one group of an index run's changed files may take to write its chunks and rows, in milliseconds (seshat/library#4); under DBConnection's fifteen seconds a group of large vectors ran past it on 2026-12-30 and the run failed; a bound, not measured"},
      {:late_row_wait_ms, "SESHAT_LATE_ROW_WAIT_MS",
       cast: :integer,
       default: "15000",
       tag: :bound,
       usage:
         "how long a library caller whose command was recorded with its read copy late waits for the row it reads next before it answers that the command was recorded (seshat/library#7, seshat/memory_reports#12), in milliseconds; three times Commanded's five-second wait, as KUMBUKUMBU_LATE_SESSION_WAIT_MS; a guess"},
      {:versions_limit, "SESHAT_VERSIONS_LIMIT",
       cast: :integer,
       default: "100",
       tag: :bound,
       usage:
         "how many of the repository's commits of one path a document's versions read (seshat#54), newest first; each costs a git read of its blob; a bound, not measured"},
      {:lease_idle_seconds, "SESHAT_LEASE_IDLE_SECONDS",
       cast: :integer,
       default: "300",
       tag: :bound,
       usage:
         "how long the witness's edit lease goes without a renewal before it is takeable (seshat#55): never revoked, taken only by the resident's write waiting on that file, his draft kept; five minutes, a guess at an editor left open, not measured"}
    ]
  end

  @doc false
  # The system's `children` registry (apsu#93): its projectors, gathered by
  # `Oneiroi.Seshat.children/0`.
  def children,
    do: [
      Oneiroi.Seshat.Library.Projectors.Library,
      Oneiroi.Seshat.Library.Projectors.Versions,
      Oneiroi.Seshat.Library.Projectors.Pieces,
      Oneiroi.Seshat.Library.Projectors.Kinds,
      Oneiroi.Seshat.Library.Projectors.Theme,
      # Her noun history's rows (seshat/library#2): eventual, from the log's
      # current end; a book before it comes by its import.
      Oneiroi.Seshat.Library.Projectors.NounHistory,
      # Her publications' rows (seshat/library#20): eventual, from the log's
      # current end; what was published before it, seeded by its migration.
      Oneiroi.Seshat.Library.Projectors.Publications
    ]

  @doc false
  # The system's `oban_queues` registry (apsu#93): her noun history's
  # imports (seshat/library#2), one at a time; the sweep queues each resident
  # with none, off the boot path.
  def oban_queues,
    do: [
      # The index run a write asks for (seshat/library#5).
      # PUBLISHED.md's migration into its files' front matter
      # (seshat/library#23): the sweep queues each repository still
      # holding the file.
      {:seshat_index, cron: [{"7-59/10 * * * *", Oneiroi.Seshat.Library.PublishedWorker}]},
      {:seshat_nouns,
       concurrency: 1,
       cron: [
         {"*/10 * * * *", Oneiroi.Seshat.Library.NounHistoryImportWorker},
         # GOALS.md's cutover (kumbukumbu/memory#11): every resident past
         # first contact whose GOALS.md is still a file, queued each sweep.
         {"5-59/10 * * * *", Oneiroi.Seshat.Library.GoalsMigrationWorker}
       ]}
    ]

  @doc false
  # The system's `ports` registry (apsu#93): the ports this subsystem
  # implements for a sibling, found by `Citations.Ports` at run time.
  def ports,
    do: [{Oneiroi.Seshat.Citations.LibraryPort, Oneiroi.Seshat.Library.CitationPort}]

  @doc "Adopts a file found in the repository under a kind's folder, as it is; the index runs."
  defexport(documents_adopt(resident_id, path, actor),
    do: Documents.adopt(resident_id, path, actor)
  )

  @doc "Adopts every unadopted file under the kinds' folders and runs the index once: the library half of an import (sima-qian#15). A path the library cannot name (a segment the registry refuses) is skipped and returned, so the import can say it did not transfer; the index runs once over everything adopted rather than once per file, because an import of a repository with hundreds of files is the case this exists for and each run reads every document row. A file of a decided kind (a keepsake, the wiki, the system shelf; seshat#29, #31) is never adopted here: it stays on offer in `unadopted/1`, to be decided into the library one by one."
  defexport(documents_adopt_all(resident_id, actor), do: Documents.adopt_all(resident_id, actor))

  @doc "Registers the files the originals import copied (seshat#28), each `%{path, provenance}` with the provenance `%{source, commit, path, blob}`, as found on disk, and runs the index once when any was new. A path registered already is no event, so a run at the same commit changes nothing. The records system copied and verified the bytes; this only registers what is there."
  defexport(documents_adopt_originals(resident_id, files, actor),
    do: Documents.adopt_originals(resident_id, files, actor)
  )

  @doc "Her answer to his proposal (seshat#103): accepted, `DocumentClassified` is hers."
  defexport(documents_answer_classification(resident_id, path, accept, note, actor),
    do: Documents.answer_classification(resident_id, path, accept, note, actor)
  )

  @doc "Archives a document (seshat#45): its words, whole, to `archive/<path>` under frontmatter saying who archived it, when and why; a tombstone at the old path naming where it went and why, so a citation of it still resolves; both out of the index. Nothing is deleted. Either party."
  defexport(documents_archive(resident_id, path, why, actor),
    do: Documents.archive(resident_id, path, why, actor)
  )

  @doc "The documents with a proposal waiting (seshat#103), oldest first."
  defexport(documents_classification_proposals(resident_id),
    do: Documents.classification_proposals(resident_id)
  )

  @doc "Its author classifies a document (seshat#102, kumbukumbu#85): whose life and which domain, or the common room (`domain` nil), with her note. What a delivery of its words is gated by from then on, until she classifies it again."
  defexport(documents_classify(resident_id, path, person, domain, note, actor),
    do: Documents.classify(resident_id, path, person, domain, note, actor)
  )

  @doc "The common room as a kept ledger (kumbukumbu#134): a version no turn of hers wrote."
  defexport(documents_common_room_ledger(), do: Documents.common_room_ledger())

  @doc "Links a session to a piece as its discussion."
  defexport(documents_discuss(resident_id, path, session_key, actor),
    do: Documents.discuss(resident_id, path, session_key, actor)
  )

  @doc "Delegates to `Library.Documents.discussions/2`."
  defexport(documents_discussions(resident_id, path),
    do: Documents.discussions(resident_id, path)
  )

  @doc "One document: its row and its content as on disk. The one read of a document's text, the witness's (`GET .../library/documents/*path`) and the resident's (`library_read`) alike. A path the registry lacks is `seshat_not_adopted` when the file is there under a kind's folder and `seshat_no_such_document` when it is not; a registered document whose file is gone is `seshat_document_missing`, never \"no such document\", because the registry holding it is the fact that matters."
  defexport(documents_fetch(resident_id, path), do: Documents.fetch(resident_id, path))

  @doc "One document read at a commit of her repository (seshat/library#3): its words then, the commit answered and the one that last changed the path; an unknown commit, or one without the path, refused by name."
  defexport(documents_fetch_at(resident_id, path, commit),
    do: Documents.fetch_at(resident_id, path, commit)
  )

  @doc "The commit that last changed a path of her repository, or nil."
  defexport(documents_last_changed(resident_id, path),
    do: Documents.last_changed(resident_id, path)
  )

  @doc "The SHA-256 of a file's bytes, hex, lower case: what decides a re-embed."
  defexport(documents_hash(content), span: false, do: Documents.hash(content))

  @doc "The keepsakes, by name: each row with its note, the resident's why, when she has given one (seshat#32)."
  defexport(documents_keepsakes(resident_id), do: Documents.keepsakes(resident_id))

  @doc "The registered documents, by kind then path."
  defexport(documents_list(resident_id), do: Documents.list(resident_id))

  @doc "Moves a document from one path to another (seshat#39): from one kind to another when the folders differ, its bytes unchanged. The mover may write both kinds (`write/4`'s rule, so a system's own kinds and the originals never move, and the witness's own folder is his); the old path is a registered document whose file is what was registered; the new path holds nothing, registered or on disk. Into a keepsake, the new name is a keepsake's (a text file at the root). The file is renamed in the repository, the index re-keyed without an embedding, and a citation of the old path follows to the new one."
  defexport(documents_move(resident_id, from, to, actor),
    do: Documents.move(resident_id, from, to, actor)
  )

  @doc "Moves a document from one path to another (seshat#39): from one kind to another when the folders differ, its bytes unchanged. The mover may write both kinds (`write/4`'s rule, so a system's own kinds and the originals never move, and the witness's own folder is his); the old path is a registered document whose file is what was registered; the new path holds nothing, registered or on disk. Into a keepsake, the new name is a keepsake's (a text file at the root). The file is renamed in the repository, the index re-keyed without an embedding, and a citation of the old path follows to the new one."
  defexport(documents_move(resident_id, from, to, actor, opts),
    do: Documents.move(resident_id, from, to, actor, opts)
  )

  @doc "Records why a keepsake mattered, in the resident's words (seshat#32)."
  defexport(documents_note_keepsake(resident_id, path, note, actor),
    do: Documents.note_keepsake(resident_id, path, note, actor)
  )

  @doc "The witness proposes a classification (seshat#103; his ruling, 2026-11-21: \"I need to be able to propose classification on her files\"): `person` and `domain` as `classify/6` takes them, a declared domain or nil for the common room. It classifies nothing until she accepts."
  defexport(documents_propose_classification(resident_id, path, person, domain, note, actor),
    do: Documents.propose_classification(resident_id, path, person, domain, note, actor)
  )

  @doc "A witness publishes a piece at a URL: the event first, then the file's status set to published with it, which the index reads."
  defexport(documents_publish(resident_id, path, url, actor),
    do: Documents.publish(resident_id, path, url, actor)
  )

  @doc "One document by the name a search hit, a footnote or a citation gives it, read as `fetch/2` reads it: a path (`correspondence/<a>/<b>.md`), a path with a passage anchor (`writing/<slug>.md#3`, which the registry's segments cannot contain, so the anchor is never part of a path), or a citation of the resident's own slug (`<slug>:writing/<slug>`, resolved to its file as citations resolve). A citation of another resident's slug is refused by name. A pinned citation of her own document is the explicit read at the pin (seshat#146, amending #27): the lineage's bytes at that commit, from the path it had then, its row the lineage's now, and `pinned` the commit; a pin that binds nothing is refused in seshat#152's words."
  defexport(documents_read(resident_id, name), do: Documents.read(resident_id, name))

  @doc "Makes a root file a keepsake (seshat#44): a deliberate act, by either party; from then it is never written again."
  defexport(documents_register_keepsake(resident_id, path, actor),
    do: Documents.register_keepsake(resident_id, path, actor)
  )

  @doc "Removes a document of a removable kind (seshat#33): the act is an event with its actor, the file leaves the repository, and the index forgets its chunks. A scratch document is either party's to remove; a human one only the witness's, as only the witness writes it."
  defexport(documents_remove(resident_id, path, actor),
    do: Documents.remove(resident_id, path, actor)
  )

  @doc "Files under a kind's folder, and keepsakes at the root, that no document registers, sorted; what the Library screen offers to adopt."
  defexport(documents_unadopted(resident_id), do: Documents.unadopted(resident_id))

  @doc "The words of `paths` at the head `files` names (`path => blob sha`), read together through the blob cache a batch at a time (sima-qian#90), `path => words`: what `fetch/2` answers as content for each, without its row, its discussions or a repository read a file. A path the tree lacks, or a blob that could not be read, is left out."
  defexport(documents_words(resident_id, files, paths),
    do: Documents.words(resident_id, files, paths)
  )

  @doc "One operation on her work/ files for the platform's runs (seshat/kinds#2, sunna/queue#39, #40): see `WorkFiles.run/3`."
  defexport(work_files(resident_id, op, args), do: WorkFiles.run(resident_id, op, args))

  @doc "Writes a file through the flow (`core: true` for a kind the platform writes, `note:` for what the writer says of this version, seshat#54); returns the path, the kind, whether anything changed, and whether the index ran clean."
  defexport(documents_write(resident_id, path, content, actor, opts),
    do: Documents.write(resident_id, path, content, actor, opts)
  )

  @doc "Whether an edit request was applied already (seshat/library#8), decided on the library aggregate."
  defexport(documents_edit_applied?(resident_id, path, digest, words),
    do: Documents.edit_applied?(resident_id, path, digest, words)
  )

  @doc "Writes a file as `documents_write/5` does, and settles a write that failed after its file landed with exactly these words as done (seshat/sources#2, xenia#32): `{:ok, answer}`, or the write's own failure."
  defexport(documents_write_landed(resident_id, path, content, actor, opts),
    do: Landed.write(resident_id, path, content, actor, opts)
  )

  @doc "Writes several new files of a kind the platform writes as one commit and one index run (seshat#98: a book's manifest, chapters and history). Every file is checked first (its path, its kind, its size), so a book that cannot land writes nothing; then each is recorded, then the files go together."
  defexport(documents_write_all(resident_id, entries, actor, message),
    do: Documents.write_all(resident_id, entries, actor, message)
  )

  @doc "A page of her document chunks nearest a vector, with their documents (kumbukumbu/retrieval#6)."
  defexport(index_chunk_page(id, vector, fetch, cursor),
    do: Index.chunk_page(id, vector, fetch, cursor)
  )

  @doc "The query of her listed documents at the paths or of the lineages (kumbukumbu/retrieval#5)."
  defexport(index_documents_recall(resident_id, paths, lineages, registry),
    do: Index.documents_recall(resident_id, paths, lineages, registry)
  )

  @doc "The query of her listed documents' chunks at the pairs (kumbukumbu/retrieval#6)."
  defexport(index_document_chunks_recall(resident_id, pairs, registry),
    do: Index.document_chunks_recall(resident_id, pairs, registry)
  )

  @doc "Paragraphs of admitted, current documents in the opening vector's model."
  defexport(index_admitted_chunks(id, vector, docs, limit),
    do: Index.admitted_chunks(id, vector, docs, limit)
  )

  @doc "A text in chunks of at most the bound, split on paragraphs; public so the split is testable."
  defexport(index_chunk(text, bound), do: Index.chunk(text, bound))

  @doc "Runs the index for a resident; returns the run's figures or the failure, recorded either way."
  defexport(index_run(resident_id, actor), do: Index.run(resident_id, actor))

  @doc "Runs the index for a resident; returns the run's figures or the failure, recorded either way."
  defexport(index_run(resident_id, actor, opts), do: Index.run(resident_id, actor, opts))

  @doc "The latest runs."
  defexport(index_runs(resident_id, limit), do: Index.runs(resident_id, limit))

  @doc "Asks for one resident's index run in a few seconds (seshat/library#5): requests close together share it."
  defexport(index_request(resident_id),
    do: IndexWorker.request(resident_id)
  )

  @doc "The nearest chunks to a query, its embedding billed under `purpose`, and how they were read (seshat#198): `:exact` within `SESHAT_SEARCH_TIMEOUT_MS` a statement; `:approximate` through the chunk index when the exact read ran past it or `approximate: true` asked; refused by name when the index cannot be read or the approximate read runs past the bound too. An empty library answers empty and exact with no model call."
  defexport(index_search(resident_id, query, actor), do: Index.search(resident_id, query, actor))

  @doc "The nearest chunks to a query, its embedding billed under `purpose`, and how they were read (seshat#198): `:exact` within `SESHAT_SEARCH_TIMEOUT_MS` a statement; `:approximate` through the chunk index when the exact read ran past it or `approximate: true` asked; refused by name when the index cannot be read or the approximate read runs past the bound too. An empty library answers empty and exact with no model call."
  defexport(index_search(resident_id, query, actor, purpose, supplement, opts),
    do: Index.search(resident_id, query, actor, purpose, supplement, opts)
  )

  @doc "The nearest documents to a query in each of several path filters, the query embedded once (seshat#53): `filters` names each filter, `{:prefix, p}` or `{:except, [p]}`, and the answer is the same names to at most `limit` documents each, nearest first, with how they were read: `:approximate` when any filter's read fell back to the chunk index (seshat#198), refused by name as `search/6` is. A blank query or an empty library answers empty with no model call."
  defexport(index_search_within(resident_id, query, actor, filters, limit),
    do: Index.search_within(resident_id, query, actor, filters, limit)
  )

  @doc "Acquires the lease on a path for the witness, or renews his own; refused while another account holds it."
  defexport(leases_acquire(resident_id, path, actor),
    do: Leases.acquire(resident_id, path, actor)
  )

  @doc "The lease on a path as both parties see it, or nil."
  defexport(leases_lease(resident_id, path), do: Leases.lease(resident_id, path))

  @doc "Every lease on the resident's library, held or taken."
  defexport(leases_list(resident_id), do: Leases.list(resident_id))

  @doc "Releases the holder's lease, held or taken; releasing none is nothing."
  defexport(leases_release(resident_id, path, actor),
    do: Leases.release(resident_id, path, actor)
  )

  @doc "Renews the holder's lease, keeping `draft` (his unsaved words) when one is given; a taken lease says where his draft went."
  defexport(leases_renew(resident_id, path, draft, actor),
    do: Leases.renew(resident_id, path, draft, actor)
  )

  @doc "A write through the flow that minds the leases: hers on a path he holds waits, or takes a lease gone idle; his on a lease of his renews it. Everything else is `Documents.write/5` as it was."
  defexport(leases_write(resident_id, path, content, actor),
    do: Leases.write(resident_id, path, content, actor)
  )

  @doc "A write through the flow that minds the leases: hers on a path he holds waits, or takes a lease gone idle; his on a lease of his renews it. Everything else is `Documents.write/5` as it was."
  defexport(leases_write(resident_id, path, content, actor, opts),
    do: Leases.write(resident_id, path, content, actor, opts)
  )

  @doc "Delegates to `Library.NounBook.ambient/4`."
  defexport(noun_book_ambient(id, room, scope, book),
    do: NounBook.ambient(id, room, scope, book)
  )

  @doc "Delegates to `Library.NounBook.archive_report/2`."
  defexport(noun_book_archive_report(filing, actor), do: NounBook.archive_report(filing, actor))

  @doc "Every noun part recall by meaning may embed (kumbukumbu/retrieval#4), projected with no hold: classified or not, none private and none drawn from a private turn. The selection still admits each part per turn by its room, and a hold still keeps it out (`ambient/5`)."
  defexport(noun_book_embeddable(id), do: NounBook.embeddable(id))

  @doc "Delegates to `Library.NounBook.load/1`."
  defexport(noun_book_load(id), do: NounBook.load(id))

  @doc "The history as `load/1` reads it, from the head `files` names (`{:ok, %{path => blob sha}}`): its parse held under her and the blob's sha (apsu#79), so an unchanged book is neither read nor parsed again. Inside `once/1` the book this process holds at that sha is used first, and a miss reads through the cache and is held. A head without the file, or one not read, is `load/1`'s."
  defexport(noun_book_load_at(id, arg2), do: NounBook.load_at(id, arg2))

  @doc "Runs `fun` with each resident's book read at most once in this process while it runs (a turn's assembly, rechecks and capture read the same book), unless a save in this process moves it on, which drops what was read."
  defexport(noun_book_once(fun), do: NounBook.once(fun))

  @doc "Delegates to `Library.NounBook.read/3`."
  defexport(noun_book_read(id, reader, room), do: NounBook.read(id, reader, room))

  @doc "Delegates to `Library.NounBook.read_named/5`: `read/3` over the entries `names` name and what they depend on (seshat/library#2)."
  defexport(noun_book_read_named(id, reader, room, names, backlinks),
    do: NounBook.read_named(id, reader, room, names, backlinks)
  )

  @doc "Delegates to `Library.NounBook.reach/6`: her history as a turn's recall reaches it, from her holds (seshat/library#2)."
  defexport(noun_book_reach(id, admission, room, scope, files, book),
    do: NounBook.reach(id, admission, room, scope, files, book)
  )

  @doc "Delegates to `Library.NounBook.unrecorded/2`: her book read whole while its rows were never recorded, else nil (seshat/library#2)."
  defexport(noun_book_unrecorded(id, files), do: NounBook.unrecorded(id, files))

  @doc "Delegates to `Library.NounBook.queue_import/1`: her history's import, queued once while one waits (seshat/library#2)."
  defexport(noun_book_queue_import(id), do: NounBook.queue_import(id))

  @doc "Delegates to `Library.NounBook.grow/2`: the reach with the entries `names` name (seshat/library#2)."
  defexport(noun_book_grow(reach, names), do: NounBook.grow(reach, names))

  @doc "Delegates to `Library.NounBook.docs/1`: the reach's docs and each hold's alternative (seshat/library#2)."
  defexport(noun_book_docs(reach), do: NounBook.docs(reach))

  @doc "Delegates to `Library.NounBook.row/4`."
  defexport(noun_book_row(op, noun, actor, fields), do: NounBook.row(op, noun, actor, fields))

  @doc "Delegates to `Library.NounView.find/2`."
  defexport(noun_view_find(docs, ref), span: false, do: NounView.find(docs, ref))

  @doc "Delegates to `Library.NounView.growth_days/0`."
  defexport(noun_view_growth_days(), span: false, do: NounView.growth_days())

  @doc "Delegates to `Library.NounView.matches/2`."
  defexport(noun_view_matches(docs, query), span: false, do: NounView.matches(docs, query))

  @doc "The two rows a new placeholder returns, also used for a trial's answer."
  defexport(nouns_creation_rows(by, name, kind, fields),
    do: Nouns.creation_rows(by, name, kind, fields)
  )

  @doc "Delegates to `Library.Nouns.write/3`."
  defexport(nouns_write(id, attrs, actor), do: Nouns.write(id, attrs, actor))

  @doc "Where an occurrence's time comes from now (seshat/memory_reports#5), or nil."
  defexport(events_derivation(id, noun, occurrence), do: Events.derivation(id, noun, occurrence))

  @doc "Whether her own act has settled a placement since it was made (seshat/memory_reports#6)."
  defexport(events_settled?(id, noun, placement), do: Events.settled?(id, noun, placement))

  @doc "The come-round notice's lines for a reader of her book (kumbukumbu/memory#20)."
  defexport(events_notice(id, reader, room), do: Events.notice(id, reader, room))

  @doc "A local day's span in a zone, as instants (kumbukumbu/memory#17)."
  defexport(events_day_span(day, zone),
    span: false,
    do: EventTime.day_span(day, zone)
  )

  @doc "Her zone, the one her schedule uses (kumbukumbu/memory#17, #20)."
  defexport(events_home(id), do: Events.home(id))

  @doc "Occurrences meeting a span, each once (kumbukumbu/memory#17)."
  defexport(events_by_time(docs, home, a, b, opts),
    span: false,
    do: EventRecall.by_time(docs, home, a, b, opts)
  )

  @doc "The events citing a noun (kumbukumbu/memory#17, #18)."
  defexport(events_by_linked(docs, noun, retired),
    span: false,
    do: EventRecall.by_linked(docs, noun, retired)
  )

  @doc "An event's page as the reader's view reaches it (screen:next-records)."
  defexport(events_page(doc, home), span: false, do: EventRecall.page(doc, home))

  @doc "One occurrence read directly (kumbukumbu/memory#14, #16)."
  defexport(events_occurrence(doc, id, home),
    span: false,
    do: EventRecall.occurrence(doc, id, home)
  )

  @doc "What a recall shows of an event (kumbukumbu/memory#17)."
  defexport(events_summary(doc, home, now, dates),
    span: false,
    do: EventRecall.summary(doc, home, now, dates)
  )

  @doc "GOALS.md rendered from his statements for `reader` (`:dyad` or an audience), agathos-daimon#78."
  defexport(goals_render(id, reader), do: Goals.render(id, reader))

  @doc "Migrates her GOALS.md to goal and project nouns and cuts it over, once (kumbukumbu/memory#11)."
  defexport(goals_migrate(id), do: Goals.migrate(id))

  @doc "His GOALS.md list among the rows (agathos-daimon#78)."
  defexport(goals_list(rows), span: false, do: Goals.list(rows))

  @doc "Every framing version among the rows, with whether it is current or offered (agathos-daimon#78)."
  defexport(goals_framing_all(rows), span: false, do: Goals.framing_all(rows))

  @doc "The rows a reader may see: a GOALS.md migration's only once cut over to it (kumbukumbu/memory#11)."
  defexport(noun_book_live(id, rows), do: NounBook.live(id, rows))

  @doc "Delegates to `Library.Nouns.write/4`."
  defexport(nouns_write(id, attrs, actor, pass), do: Nouns.write(id, attrs, actor, pass))

  @doc "The checks in words, as she reads them: `text on ground 13.2:1 (needs ≥ 7:1)`."
  defexport(palette_report(checks), span: false, do: Palette.report(checks))

  @doc false
  defexport(passage_splitter_batches(texts, inputs, chars),
    do: PassageSplitter.batches(texts, inputs, chars)
  )

  @doc "A text in chunks of at most the bound, split on paragraphs; public so the split is testable."
  defexport(passage_splitter_chunk(text, bound), do: PassageSplitter.chunk(text, bound))

  @doc """
  Pastes a conversation. `%{"path" => p, "text" => t}` appends to the conversation at `p`, under `human-correspondence/`; `%{"with" => who, "title" => title, "text" => t}` starts a new one, its path made from the title (or from whom it is with), never over a document already there. `{:ok, %{path, kind, created, changed, indexed}}`.
  """
  defexport(pastes_paste(resident_id, attrs, actor), do: Pastes.paste(resident_id, attrs, actor))

  @doc "The reader exhausted the tries for one approval."
  defexport(piece_reviews_failed(resident_id, path, decided_at, reason, actor),
    do: PieceReviews.failed(resident_id, path, decided_at, reason, actor)
  )

  @doc "The reader made the Substack draft."
  defexport(piece_reviews_drafted(resident_id, path, draft_url, actor),
    do: PieceReviews.drafted(resident_id, path, draft_url, actor)
  )

  @doc "What waits for the reader: approved pieces to draft, with their title and copy, and drafted ones to watch for publication."
  defexport(piece_reviews_for_reader(resident_id), do: PieceReviews.for_reader(resident_id))

  @doc "The pieces waiting on the witness, and those on their way out: for review, approved (the reader drafts), drafted (he publishes)."
  defexport(piece_reviews_pieces(resident_id), do: PieceReviews.pieces(resident_id))

  @doc "The reader found the drafted piece published at a URL: recorded as published, the frontmatter given the URL."
  defexport(piece_reviews_published(resident_id, path, url, actor),
    do: PieceReviews.published(resident_id, path, url, actor)
  )

  @doc "The witness approves or declines the version of the piece he read, with a note."
  defexport(piece_reviews_review(resident_id, path, decision, note, actor),
    do: PieceReviews.review(resident_id, path, decision, note, actor)
  )

  @doc "The digest of a set of files: SHA-256 over each path and its words, in path order."
  defexport(plugin_files_digest(files), do: PluginFiles.digest(files))

  @doc "Writes a plugin's files and its lockfile under `plugins/<key>/`; `meta` is the catalog entry's name, author, version and source. The digest written."
  defexport(plugin_files_install(resident_id, key, files, meta, actor),
    do: PluginFiles.install(resident_id, key, files, meta, actor)
  )

  @doc "The plugin's files as they stand in her library, beside the lockfile's digest: `%{files: %{path => words}, pinned: digest | nil, found: digest}`."
  defexport(plugin_files_read(resident_id, key), do: PluginFiles.read(resident_id, key))

  @doc "Removes every file under `plugins/<key>/`, the lockfile last."
  defexport(plugin_files_remove(resident_id, key, actor),
    do: PluginFiles.remove(resident_id, key, actor)
  )

  @doc "Sets or replaces one of the platform's front-matter keys in a file's text, the rest kept byte for byte (`PlatformMatter.put/3`)."
  defexport(platform_matter_put(text, key, value),
    span: false,
    do: PlatformMatter.put(text, key, value)
  )

  @doc "Removes one of the platform's front-matter keys (`PlatformMatter.delete/2`)."
  defexport(platform_matter_delete(text, key), span: false, do: PlatformMatter.delete(text, key))

  @doc "One of the platform's front-matter keys' value, or nil (`PlatformMatter.get/2`)."
  defexport(platform_matter_get(text, key), span: false, do: PlatformMatter.get(text, key))

  @doc "The commit that last changed a file's words in a path's history, the platform's front matter stripped (`Published.content_commit/2`)."
  @spec published_content_commit(term(), [map()]) :: {:ok, String.t() | nil} | {:error, term()}
  defexport(published_content_commit(repo, history),
    do: Published.content_commit(repo, history)
  )

  @doc "A file's words without the platform's front-matter keys (`PlatformMatter.strip/1`)."
  defexport(platform_matter_strip(text), span: false, do: PlatformMatter.strip(text))

  @doc "Every commit public in the resident's repository, oldest first: `%{path, commit, at, by, note, lineage, now}`, `path` where the commit holds the file, `now` where its document is, from the publications' rows (seshat/library#20)."
  defexport(published_all(resident_id), do: Published.all(resident_id))

  @doc "The commit public last of the document `path` names (its lineage's, seshat#145), or nil."
  defexport(published_latest(resident_id, path), do: Published.latest(resident_id, path))

  @doc "The publication public last of the document `path` names: `%{path, commit, now, ...}`, `path` where the commit holds it and `now` where the document is; or nil."
  defexport(published_latest_row(resident_id, path),
    do: Published.latest_row(resident_id, path)
  )

  @doc "The public commits of the document `path` names, oldest first, as `published_all/1` gives them."
  defexport(published_of(resident_id, path), do: Published.of(resident_id, path))

  @doc "Her documents published now, newest first, one a document at the path it holds now, `limit` from `offset`: `{rows, total}` (seshat/library#22)."
  defexport(published_list(resident_id, offset, limit),
    do: Published.list(resident_id, offset, limit)
  )

  @doc "Every check a publish of `path` at `commit` makes, writing nothing: `{:ok, %{path, commit}}`, the draft it would publish, or its refusal (seshat/library#20)."
  defexport(published_check(resident_id, path, commit, actor),
    do: Published.check(resident_id, path, commit, actor)
  )

  @doc "Publishes `path` at `commit` (a full sha or a prefix of one) in the resident's repository, with `note`; answers the draft published."
  defexport(published_publish(resident_id, path, commit, note, actor),
    do: Published.publish(resident_id, path, commit, note, actor)
  )

  @doc "Unpublishes the document `path` names, following its lineage from a path it moved from (seshat/library#21): none of its commits is her housemates' to read; answers the path it holds now and the commit public last."
  defexport(published_unpublish(resident_id, path, note, actor),
    do: Published.unpublish(resident_id, path, note, actor)
  )

  @doc "The draft a commit of `path` is (seshat/library#20): a commit that changed only the platform's front matter is the draft before it; nil, her latest draft."
  defexport(published_draft_of(resident_id, path, commit),
    do: Published.draft_of(resident_id, path, commit)
  )

  @doc "Dispatches `command` and returns its events, or an error that names its site: the aggregate's refusal as it decided it, or the command bus's own failure as `failed/2` builds it (`Oneiroi.Router`)."
  defexport(router_dispatch_sited(command), do: Router.dispatch_sited(command))

  @doc "Dispatches `command` as `router_dispatch_sited/1` does; recorded with its read copy late, answers the events it recorded, read back (seshat/library#7, apsu#99)."
  defexport(router_dispatch_recorded(command), do: Router.dispatch_recorded(command))

  @doc "How long a caller whose command was recorded late waits for the row it reads next (`SESHAT_LATE_ROW_WAIT_MS`, seshat/library#7)."
  defexport(late_row_wait_ms(), do: Oneiroi.Config.fetch!(:seshat, :late_row_wait_ms))

  @doc "Renders `key`'s rows with `renderer` and writes every file: `:ok`, or the first refusal."
  defexport(rows_files_write(renderer, resident_id, key, rows, actor),
    do: RowsFiles.write(renderer, resident_id, key, rows, actor)
  )

  @doc "Renders `key`'s rows with `renderer` and writes every file, each settled as `documents_write_landed/5` settles one: `:ok`, or the first failure."
  defexport(rows_files_write_landed(renderer, resident_id, key, rows, actor),
    do: Landed.rows_files(renderer, resident_id, key, rows, actor)
  )

  @doc "The witness accepts or declines her proposal, with a note; accepted, THEME.md is written. She is told by a letter to her chat."
  defexport(theme_answer(resident_id, number, agree, note, actor),
    do: Theme.answer(resident_id, number, agree, note, actor)
  )

  @doc "Her proposals, newest first, each with his answer once given."
  defexport(theme_proposals(resident_id), do: Theme.proposals(resident_id))

  @doc "She proposes seeds: checked first, and refused with the report when they fail; filed, they wait on her witness. `{:ok, number, derived}`."
  defexport(theme_propose(resident_id, attrs, note, actor),
    do: Theme.propose(resident_id, attrs, note, actor)
  )

  @doc """
  The theme as both parties read it: the seeds (`source: "file"` or `"default"`), the checks on them and whether they passed, and the proposals, newest first.
  """
  defexport(theme_read(resident_id), do: Theme.read(resident_id))

  @doc "The witness sets the seeds: checked, then written as THEME.md with his note."
  defexport(theme_set(resident_id, attrs, note, actor),
    do: Theme.set(resident_id, attrs, note, actor)
  )

  @doc "The other party answers a gate proposal, with a note (seshat#51)."
  defexport(user_kinds_answer(resident_id, number, agree, note, actor),
    do: UserKinds.answer(resident_id, number, agree, note, actor)
  )

  @doc "Defines or rewrites a kind of hers (seshat#51), either party; the descriptor is checked against the safe subset and written into its folder."
  defexport(user_kinds_define(resident_id, attrs, note, actor),
    do: UserKinds.define(resident_id, attrs, note, actor)
  )

  @doc "Moves a system kind's gate (seshat#51): on at once, by either party; off as a proposal the other answers. `{:ok, :moved | :proposed | :already}`."
  defexport(user_kinds_gate(resident_id, kind, approvable, note, actor),
    do: UserKinds.gate(resident_id, kind, approvable, note, actor)
  )

  @doc "Her kinds as both parties read them: every kind with its label and gate, which are hers, and the open and recent gate proposals."
  defexport(user_kinds_list(resident_id), do: UserKinds.list(resident_id))

  @doc "Reads every folder's descriptor back from the repository (an import, a hand edit in git) and records each new or changed one that passes the safe subset; a system kind's folder is the platform's and is passed over. `{:ok, %{loaded: [...], refused: [{folder, reason}]}}`; the documents under a refused descriptor are never touched."
  defexport(user_kinds_load(resident_id, actor), do: UserKinds.load(resident_id, actor))

  @doc "The words of one version of a path, by its hash: the file now, else the commit that holds them."
  defexport(versions_content(resident_id, path, hash),
    do: Versions.content(resident_id, path, hash)
  )

  @doc "The line diff from version `from` to version `to` of a path (`to` nil: the file now): runs of equal, deleted and inserted lines in order, with the counts."
  defexport(versions_diff(resident_id, path, from, to),
    do: Versions.diff(resident_id, path, from, to)
  )

  @doc "The versions of a path, newest first, and the hash of the file on disk now (nil when there is none)."
  defexport(versions_list(resident_id, path), do: Versions.list(resident_id, path))

  @doc "Restores a version: the write the normal path makes, with a note saying which version it restores. `{:ok, %{path, version, written}}` for a write, `{:ok, %{path, version, proposed: ref}}` for an identity file whose write is a proposal."
  defexport(versions_restore(resident_id, path, hash, note, actor),
    do: Versions.restore(resident_id, path, hash, note, actor)
  )
end
