defmodule Oneiroi.Seshat.Tables do
  @moduledoc """
  The library's rows and their queries, under the resident's scope. The
  document rows are projected from the stream (their identity and
  provenance) and completed by the index (hash, title, status, the model
  they were embedded with); the chunks, references and runs are derived
  by the index alone (spec §3.2: neither store nor event; an index run
  over files).

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Tables.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.Seshat
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :tables

  alias Oneiroi.Seshat.Tables.Service

  @doc false
  defexport(admitted(vector, model, docs, paths, limit, approximate),
    do: Service.admitted(vector, model, docs, paths, limit, approximate)
  )

  @doc "A page of her document chunks nearest a vector, each with its document current in the model (kumbukumbu/retrieval#6)."
  defexport(document_chunk_page(vector, model, fetch, cursor),
    do: Service.document_chunk_page(vector, model, fetch, cursor)
  )

  @doc "The query of her listed documents at the paths or of the lineages, for recall's admission (kumbukumbu/retrieval#5)."
  defexport(documents_recall(resident_id, paths, lineages, registry),
    do: Service.documents_recall(resident_id, paths, lineages, registry)
  )

  @doc "The query of her listed documents' chunks at the `{path, ordinal}` pairs, for recall's admission (kumbukumbu/retrieval#6)."
  defexport(document_chunks_recall(resident_id, pairs, registry),
    do: Service.document_chunks_recall(resident_id, pairs, registry)
  )

  @doc "The nearest chunks of the admitted documents to a vector, at their admitted revisions and the model, nearest first, then by chunk and citation."
  defexport(admitted_chunks(vector, model, docs, limit),
    do: Service.admitted_chunks(vector, model, docs, limit)
  )

  @doc "Every journal row of the scope's resident, oldest first (the record sweep, seshat#149)."
  defexport(all_journal_entries(), do: Service.all_journal_entries())

  @doc "Every record occurrence of the scope's resident, for the owner's report."
  defexport(all_record_references(), do: Service.all_record_references())

  @doc "Every occurrence in her files, by file and ordinal: what the identity rebuild binds (seshat#149)."
  defexport(all_references(), do: Service.all_references())

  @doc "Every scene row of the scope's resident, oldest first (the record sweep, seshat#149)."
  defexport(all_scenes(), do: Service.all_scenes())

  @doc "Delegates to `Tables.Service.any_chunks?/0`."
  defexport(any_chunks?(), do: Service.any_chunks?())

  @doc "One book by its slug, or nil."
  defexport(book(slug), do: Service.book(slug))

  @doc "A book's history, oldest first: every chapter reached, read or peeked at, or marked unread again."
  defexport(book_reads(slug), do: Service.book_reads(slug))

  @doc "Each document's citations of the resident's own bookmarks, path => numbers (kumbukumbu#53)."
  defexport(bookmark_citations(slug), do: Service.bookmark_citations(slug))

  @doc "Her books, by title (seshat#98)."
  defexport(books(), do: Service.books())

  @doc "Delegates to `Tables.Service.cited_by/1`."
  defexport(cited_by(target), do: Service.cited_by(target))

  @doc "Her occurrences whose identity matches, by `match/1`'s clause, in citing order."
  defexport(cited_by_identity(match), do: Service.cited_by_identity(match))

  @doc "The documents with a classification proposal waiting (seshat#103), oldest first."
  defexport(classification_proposals(), do: Service.classification_proposals())

  @doc "The copy edges of a lineage in a scope, oldest first."
  defexport(copies(arg, lineage), do: Service.copies(arg, lineage))

  @doc "The copies made of a source lineage, in any scope."
  defexport(copies_of(arg, lineage), do: Service.copies_of(arg, lineage))

  @doc "Every chapter of hers not read yet, by path (seshat#98, the unread floor): what the index keeps out of every search until she reads it. A peek (an exposure row) leaves a chapter dark; only a read lights it, and marking it unread again darkens it (seshat#127): its latest read or unread row decides."
  defexport(dark_chapters(), do: Service.dark_chapters())

  @doc "Removes the lease on a path."
  defexport(delete_lease(path), do: Service.delete_lease(path))

  @doc "Deletes every edge minted from the kinds that never mint (spec §6.5), on every run."
  defexport(delete_references_of_kinds(kinds), do: Service.delete_references_of_kinds(kinds))

  @doc "One digest by number, or nil."
  defexport(digest(number), do: Service.digest(number))

  @doc "The digests, newest first; `status:` narrows."
  defexport(digests(), do: Service.digests())

  @doc "The digests, newest first; `status:` narrows."
  defexport(digests(opts), do: Service.digests(opts))

  @doc "Delegates to `Tables.Service.discussions/1`."
  defexport(discussions(path), do: Service.discussions(path))

  @doc "Delegates to `Tables.Service.document/1`."
  defexport(document(path), do: Service.document(path))

  @doc "Delegates to `Tables.Service.documents/0`."
  defexport(documents(), do: Service.documents())

  @doc "Delegates to `Tables.Service.external/1`."
  defexport(external(number), do: Service.external(number))

  @doc "Delegates to `Tables.Service.external_by_key/1`."
  defexport(external_by_key(key), do: Service.external_by_key(key))

  @doc "The external sources, newest first; `status:` narrows to asked, fetched or failed."
  defexport(externals(), do: Service.externals())

  @doc "The external sources, newest first; `status:` narrows to asked, fetched or failed."
  defexport(externals(opts), do: Service.externals(opts))

  @doc "Gives a document from before this build the lineage the identity rebuild derived (seshat#149); a row with one keeps it."
  defexport(fill_document_lineage(path, lineage),
    do: Service.fill_document_lineage(path, lineage)
  )

  @doc "The occurrences in the given houses' and workspaces' files whose identity matches, by `match/1`'s clause."
  defexport(house_cited_by(scopes, match), do: Service.house_cited_by(scopes, match))

  @doc "A lineage's rows in a house's or a workspace's path history, in commit order (seshat#147's follow by house lineage)."
  defexport(house_lineage_history(arg, lineage), do: Service.house_lineage_history(arg, lineage))

  @doc "A house's or a workspace's path history at a path, in commit order."
  defexport(house_path_history(arg, path), do: Service.house_path_history(arg, path))

  @doc "A house's occurrences in one of its files."
  defexport(house_references(arg, path), do: Service.house_references(arg, path))

  @doc "Every occurrence a house's or a workspace's files hold, by file and ordinal."
  defexport(house_scope_references(arg), do: Service.house_scope_references(arg))

  @doc "Records a copy edge, once a lineage and commit."
  defexport(insert_copy(row), do: Service.insert_copy(row))

  @doc "Inserts a house's path-history rows, each once."
  defexport(insert_house_path_history(rows), do: Service.insert_house_path_history(rows))

  @doc "Inserts path-history rows, each once: a row already there is left as it is, never updated."
  defexport(insert_path_history(rows), do: Service.insert_path_history(rows))

  @doc "Records rows inserted; one already there (the same record, the same ordinal) stays."
  defexport(insert_record_references(rows), do: Service.insert_record_references(rows))

  @doc "Delegates to `Tables.Service.insert_run/1`."
  defexport(insert_run(run), do: Service.insert_run(run))

  @doc "Per day, how many entries of each kind and how many todos are done, for the listed days in one statement."
  defexport(journal_counts(days), do: Service.journal_counts(days))

  @doc "Delegates to `Tables.Service.journal_entries/1`."
  defexport(journal_entries(day), do: Service.journal_entries(day))

  @doc "The journal rows at the given `{day, number}` pairs, in one statement."
  defexport(journal_entries_at(resident_id, pairs),
    do: Service.journal_entries_at(resident_id, pairs)
  )

  @doc "The query of her journal rows at the `{day, number}` pairs recall may show, for its admission (kumbukumbu/retrieval#5)."
  defexport(journal_recall(resident_id, pairs, today, locked),
    do: Service.journal_recall(resident_id, pairs, today, locked)
  )

  @doc "The entries written since an instant, oldest first."
  defexport(journal_entries_since(since), do: Service.journal_entries_since(since))

  @doc "The journal rows written in `[from, to)`, oldest first, their kept labels as written (kumbukumbu#101)."
  defexport(journal_written_between(from_at, to_at),
    do: Service.journal_written_between(from_at, to_at)
  )

  @doc "The gate proposals, newest first (seshat#51)."
  defexport(kind_gate_proposals(), do: Service.kind_gate_proposals())

  @doc "The system kinds' gates where they moved for the resident (seshat#51)."
  defexport(kind_gates(), do: Service.kind_gates())

  @doc "The lease on a path, held or taken (seshat#55); nil when none."
  defexport(lease(path), do: Service.lease(path))

  @doc "Every lease, by path."
  defexport(leases(), do: Service.leases())

  @doc "A lineage's rows in her scope, in order: every path it held and how it left each."
  defexport(lineage_history(lineage), do: Service.lineage_history(lineage))

  @doc "Marks a reference with what resolving it found now; `resolved_at` is kept from the first time it resolved."
  defexport(mark_reference(path, ordinal, arg3, label, reason, now),
    do: Service.mark_reference(path, ordinal, arg3, label, reason, now)
  )

  @doc "The nearest chunks to a vector, with their documents, nearest first, then by path and chunk: the library's search, which she asks for, so exact (seshat#198, apsu#83), ranked on the chunk table alone and joined after. With `approximate: true` (its fallback, run inside `Oneiroi.Apsu.Nearest.scanning/2`) the candidates are read in the chunk index's order, then put in order by their exact distances."
  defexport(nearest(vector, limit), do: Service.nearest(vector, limit))

  @doc "The nearest chunks to a vector, with their documents, nearest first, then by path and chunk: the library's search, which she asks for, so exact (seshat#198, apsu#83), ranked on the chunk table alone and joined after. With `approximate: true` (its fallback, run inside `Oneiroi.Apsu.Nearest.scanning/2`) the candidates are read in the chunk index's order, then put in order by their exact distances."
  defexport(nearest(vector, limit, opts), do: Service.nearest(vector, limit, opts))

  @doc "The nearest documents to a vector within a path filter, nearest first: `{:prefix, p}` keeps the paths under `p`, `{:except, [p]}` leaves out the paths under each `p`. One row a document, its nearest chunk, at most `limit` documents (seshat#53, the one search). A filter may come as `{:narrow, filter, narrow}` (kumbukumbu#69): `narrow` keeps to documents of the `:kinds` listed, of a `:status`, written by an `:author` (the actor kind of the last write), and with the `:date` field (`:created`, registration, or `:updated`, the last write) at or after `:from` and before `:to`."
  defexport(nearest_documents(vector, limit, filter),
    do: Service.nearest_documents(vector, limit, filter)
  )

  @doc "The nearest documents to a vector within a path filter, nearest first: `{:prefix, p}` keeps the paths under `p`, `{:except, [p]}` leaves out the paths under each `p`. One row a document, its nearest chunk, at most `limit` documents (seshat#53, the one search). A filter may come as `{:narrow, filter, narrow}` (kumbukumbu#69): `narrow` keeps to documents of the `:kinds` listed, of a `:status`, written by an `:author` (the actor kind of the last write), and with the `:date` field (`:created`, registration, or `:updated`, the last write) at or after `:from` and before `:to`."
  defexport(nearest_documents(vector, limit, filter, opts),
    do: Service.nearest_documents(vector, limit, filter, opts)
  )

  @doc "Every reference that resolved at least once, for the drift read."
  defexport(once_resolved(), do: Service.once_resolved())

  @doc "One oracle question by its number, or nil."
  defexport(oracle(number), do: Service.oracle(number))

  @doc "The oracle's questions, newest first, narrowed deliberately: `source:` one it read (a ref, exactly), `status:` open, answered or failed, `asked_by:` resident or witness, `q:` words in the question."
  defexport(oracles(opts), do: Service.oracles(opts))

  @doc "`path_history/1` for many paths in one statement, `path => rows` (a path with none absent)."
  defexport(path_histories(paths), do: Service.path_histories(paths))

  @doc "A path's history in her scope, in the order its acts were recorded."
  defexport(path_history(path), do: Service.path_history(path))

  @doc "Writes a lease row whole, the one there replaced."
  defexport(put_lease(lease), do: Service.put_lease(lease))

  @doc "Her records' occurrences whose identity matches (seshat#145, #148), in citing order."
  defexport(record_cited_by_identity(match), do: Service.record_cited_by_identity(match))

  @doc "Delegates to `Tables.Service.record_references_in/2`."
  defexport(record_references_in(kinds, ids), do: Service.record_references_in(kinds, ids))

  @doc "Delegates to `Tables.Service.record_references_naming/3`."
  defexport(record_references_naming(slug, kinds, identities),
    do: Service.record_references_naming(slug, kinds, identities)
  )

  @doc "Delegates to `Tables.Service.references_in/1`."
  defexport(references_in(paths), do: Service.references_in(paths))

  @doc "Delegates to `Tables.Service.references_naming/4`."
  defexport(references_naming(slug, kinds, identities, paths),
    do: Service.references_naming(slug, kinds, identities, paths)
  )

  @doc "One record's occurrences, its words' first and then each attached, in order."
  defexport(record_references(record_kind, record_id),
    do: Service.record_references(record_kind, record_id)
  )

  @doc "Delegates to `Tables.Service.references/1`."
  defexport(references(path), do: Service.references(path))

  @doc "Replaces a document's chunks: a delete and one insert, or the delete alone when there are none."
  defexport(replace_chunks(path, rows), do: Service.replace_chunks(path, rows))

  @doc "Replaces a document's chunks with the statements' options (a group's `timeout:`, seshat/library#4)."
  defexport(replace_chunks(path, rows, opts), do: Service.replace_chunks(path, rows, opts))

  @doc "A document's hash, its row held until the transaction ends (seshat/library#5): `{:ok, hash}` or `:absent`."
  defexport(document_hash_held(path), do: Service.document_hash_held(path))

  @doc "Replaces a house file's occurrences, a carried string keeping its binding, its moment and its identity (seshat#149)."
  defexport(replace_house_references(scope, path, rows),
    do: Service.replace_house_references(scope, path, rows)
  )

  @doc "Delegates to `Tables.Service.replace_references/2`."
  defexport(replace_references(path, rows), do: Service.replace_references(path, rows))

  @doc "One research question by number, or nil."
  defexport(research(number), do: Service.research(number))

  @doc "The research questions, newest first; `status:` narrows to open, answered or failed."
  defexport(researches(), do: Service.researches())

  @doc "The research questions, newest first; `status:` narrows to open, answered or failed."
  defexport(researches(opts), do: Service.researches(opts))

  @doc "Delegates to `Tables.Service.runs/1`."
  defexport(runs(limit), do: Service.runs(limit))

  @doc "How many scenes (never their corrections) each day in `[from, to]` holds."
  defexport(scene_counts(from, to), do: Service.scene_counts(from, to))

  @doc "A day's row, or nil."
  defexport(scene_day(day), do: Service.scene_day(day))

  @doc "The day rows in `[from, to]` (ISO dates, either nil for open), oldest first."
  defexport(scene_days(from, to), do: Service.scene_days(from, to))

  @doc "A day's scene rows in order."
  defexport(scenes(day), do: Service.scenes(day))

  @doc "The scene rows at the given `{day, number}` pairs, in one statement."
  defexport(scenes_at(resident_id, pairs), do: Service.scenes_at(resident_id, pairs))

  @doc "The query of her scenes at the `{day, number}` pairs up to a day, for recall's admission (kumbukumbu/retrieval#5)."
  defexport(scenes_recall(resident_id, pairs, today),
    do: Service.scenes_recall(resident_id, pairs, today)
  )

  @doc "The scene rows of the days in `[from, to]`, by day and number."
  defexport(scenes_between(from, to), do: Service.scenes_between(from, to))

  @doc "Her theme proposals, newest first (seshat#56)."
  defexport(theme_proposals(), do: Service.theme_proposals())

  @doc "The paths whose latest act archived the lineage there: tombstone files, no documents (seshat#45 as amended)."
  defexport(tombstone_paths(), do: Service.tombstone_paths())

  @doc "Completes a document row with what the index read of it."
  defexport(update_document(path, fields), do: Service.update_document(path, fields))

  @doc "Sets what the identity rebuild found of one house occurrence (seshat#149)."
  defexport(update_house_reference(arg, path, ordinal, fields),
    do: Service.update_house_reference(arg, path, ordinal, fields)
  )

  @doc "A record occurrence's binding, its moment and identity, written when the sweep binds it."
  defexport(update_record_reference(row), do: Service.update_record_reference(row))

  @doc "Sets what the identity rebuild found of one occurrence (seshat#149)."
  defexport(update_reference(path, ordinal, fields),
    do: Service.update_reference(path, ordinal, fields)
  )

  @doc "The resident's own kinds, oldest first (seshat#51)."
  defexport(user_kinds(), do: Service.user_kinds())

  @doc "A path's recorded versions, newest first (seshat#54)."
  defexport(versions(path), do: Service.versions(path))

  @doc "The written versions in `[from, to)`, oldest first (kumbukumbu#101's derivation)."
  defexport(written_between(from_at, to_at), do: Service.written_between(from_at, to_at))
end
