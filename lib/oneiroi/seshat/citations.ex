defmodule Oneiroi.Seshat.Citations do
  @moduledoc """
  Citations (spec §3.3, §6.5, F26): `<resident-slug>:<kind>/<id-or-path>`
  in a document's text, minted as edges by the index from the kinds the
  registry says cite, and resolved when read, never when indexed. A
  reference that does not resolve is kept and says why; a reference to
  another resident's slug is kept unresolved, since sharing between
  residents is what the slug prefix is for and is not built.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Citations.Service`'s.
  """

  # A nested boundary of Seshat's (plan 3.7). It depends on no sibling
  # that depends on it: what it reads of the library, the sources, the
  # household and the workspace it reads through a port each implements
  # (`LibraryPort`, `SourcesPort`, `HouseholdPort`, `WorkspacePort`).
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Annotations,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Tables,
      Oneiroi.Seshat.Words,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export behaviour the brain implements, named by config, never called through
      Code,
      # oneiroi:allow unwrapped_export behaviour Xenia implements, named by config, never called through
      Correspondence,
      # oneiroi:allow unwrapped_export behaviour HuginnMuninn implements, named by config, never called through
      Figures,
      # oneiroi:allow unwrapped_export behaviour the Household subsystem implements, found through the ports registry
      HouseholdPort,
      # oneiroi:allow unwrapped_export behaviour the Library subsystem implements, found through the ports registry
      LibraryPort,
      # oneiroi:allow unwrapped_export struct the Library aggregate keeps in its state and folds
      Lineages,
      # oneiroi:allow unwrapped_export behaviour the Provenance subsystem implements, found through the ports registry
      ProvenancePort,
      # oneiroi:allow unwrapped_export behaviour the Sources subsystem implements, found through the ports registry
      SourcesPort,
      # oneiroi:allow unwrapped_export behaviour the Workspace subsystem implements, found through the ports registry
      WorkspacePort
    ]

  use Oneiroi.Subsystem, system: :seshat, slug: :citations

  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.Binding
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.CitationIdentity
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Citations.CopySource
  alias Oneiroi.Seshat.Citations.Errors
  alias Oneiroi.Seshat.Citations.HouseIdentity
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.Lineage
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Citations.Links
  alias Oneiroi.Seshat.Citations.Occurrences
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.Reasons
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.RecordCiters
  alias Oneiroi.Seshat.Citations.RecordTargets
  alias Oneiroi.Seshat.Citations.Resolution
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.Seshat.Citations.Service
  alias Oneiroi.Seshat.Citations.TaskMove

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `config` registry (apsu#93): its settings, gathered by
  # `Oneiroi.Seshat.config/0`.
  def config do
    [
      {:path_history_reads, "SESHAT_PATH_HISTORY_READS",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the most path histories read from the repository at once when a batch of pinned documents is placed (seshat#197): each is a round trip to Gitea and its blobs, read one after another for a household's mirrors was a turn's whole budget; a bound, not measured"},
      {:figures, "SESHAT_FIGURES",
       cast: &__MODULE__.cast_figures/1,
       default: "huginn_muninn",
       usage:
         "which figures port implementation resolves a `figure/<key>` citation (`Oneiroi.Seshat.Citations.Figures`): huginn_muninn, the audits, in every build so far"},
      {:correspondence, "SESHAT_CORRESPONDENCE",
       cast: &__MODULE__.cast_correspondence/1,
       default: "xenia",
       usage:
         "which correspondence port reads a cited outside message or drafted reply (`Oneiroi.Seshat.Citations.Correspondence`, xenia#25, seshat#171): xenia, the only one; named as an atom because Xenia depends on this system"},
      {:code, "SESHAT_CODE",
       cast: &__MODULE__.cast_code/1,
       default: "brain",
       usage:
         "which code port implementation reads a code citation's file (`Oneiroi.Seshat.Citations.Code`, seshat#147): brain, the pull requests' port (brain#71), the only repository access the house has"}
    ]
  end

  # The module as an atom rather than an alias, as the schedule names
  # its wake (sunna#12): the audits read this system for the citation
  # drift audit, so an alias here is the cycle the port exists to avoid.
  @doc false
  def cast_figures("huginn_muninn"), do: {:ok, :"Elixir.Oneiroi.HuginnMuninn"}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_figures(other), do: {:error, "is #{inspect(other)}, expected \"huginn_muninn\""}

  # Xenia reads this system, so its module is named as an atom here, as
  # the code port's is.
  @doc false
  def cast_correspondence("xenia"), do: {:ok, :"Elixir.Oneiroi.Xenia"}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_correspondence(other), do: {:error, "is #{inspect(other)}, expected \"xenia\""}

  # The brain reads this system, so its module is named as an atom here
  # too, as the figures port's is.
  @doc false
  def cast_code("brain"), do: {:ok, :"Elixir.Oneiroi.Brain"}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_code(other), do: {:error, "is #{inspect(other)}, expected \"brain\""}

  @doc "A write's words checked for `writer` (a resident's or a witness's actor, or a resident map): `{:ok, %{text, rewrites}}`, the text as it is to be stored; `{:error, %Error{kind: :seshat_citation_refused}}` naming each failing citation (`details[:failures]`, each `%{citation, reason, words}`). `previous:` the words of the version before (a document's), whose strings are carried."
  defexport(at_write_check(writer, text, opts), do: AtWrite.check(writer, text, opts))

  @doc "A write of several fields (a scene's title and summary, a journal row's text and summary): each named field that is a string is checked as `check/3` checks words, and the write is refused if any field's citations are. Answers the fields as they are to be stored, and every rewrite across them."
  defexport(at_write_check_fields(writer, fields, keys),
    do: AtWrite.check_fields(writer, fields, keys)
  )

  @doc "A conversation turn's words (seshat#148, \"What's spoken\", the speech surface): never refused and never respelled. Each citation in them that does not resolve for the speaker, `%{citation, reason, words, form: nil}`, and each short form a write would have stored in its full form, `%{citation, reason: nil, words, form}`, and each section number several headings carry, `%{citation, reason: :section_ambiguous, words, form: nil, notice: true}` (seshat#171), to be shown back to her in one line after her turn (brain#180). Answered whether or not the refusal is on; it authorizes nothing."
  defexport(at_write_spoken(speaker, text), do: AtWrite.spoken(speaker, text))

  @doc "A run's context over the citing scope's repository (`{:resident, id}`, `{:household, id}` or a succession workspace's repository). `scopes` maps each scope a citation may name, as written without its server (`lily`, `house/strut`, `succession/lily-1`), to its repository; a scope it does not name is not bound here."
  defexport(binding_context(repo, scopes), do: Binding.context(repo, scopes))

  @doc "A resident's citing file's intervals, newest first: every interval her lineage held at each path it had (a move or an archive continues across), each `%{path, from, to, opening}`; one open interval over the path's whole history when the file has no lineage yet."
  defexport(binding_resident_segments(ctx, lineage, path),
    do: Binding.resident_segments(ctx, lineage, path)
  )

  @doc "Her authored links out of `targets` (`:from`) or into them (`:to`), for a traversal (kumbukumbu/traversal#5; `Links.links/3`)."
  defexport(links(resident_id, targets, side), do: Links.links(resident_id, targets, side))

  @doc "Every appearance of a citation in `text`, ungrouped, each with its byte offset (`Ref.spans/3`)."
  defexport(canonical_spans(text), do: Canonical.spans(text))

  @doc "Her identity as her export carries it: a map with string keys, each list in a fixed order."
  defexport(citation_identity_export(resident_id), do: CitationIdentity.export(resident_id))

  @doc "After an import's replay and adoption (sima-qian#88): her bindings made from her carried history, then, when her name changed from the one `carried` names (another slug, or another server), her own-scope citations rewritten to her new name in one commit, its map's act `import`. `{:ok, %{renamed: from, to, commit}}` or `{:ok, %{renamed: nil}}`."
  defexport(citation_identity_imported(resident_id, carried),
    do: CitationIdentity.imported(resident_id, carried)
  )

  @doc "Of the lineage ids an import carries, those any scope here already holds: the import is refused on any (sima-qian#88)."
  defexport(citation_identity_taken(ids), do: CitationIdentity.taken(ids))

  @doc "Her answer to the ask, once (`yes` or `no`, with a note): `{:ok, state}`."
  defexport(citation_migration_answer(resident_id, consent, note, actor),
    do: CitationMigration.answer(resident_id, consent, note, actor)
  )

  @doc "Every platform write's finding (seshat#148's exemption): the operator's report."
  defexport(citation_migration_platform_findings(), do: CitationMigration.platform_findings())

  @doc "A server's rename (apsu#64), through the same machinery: every string in the repository naming `from` respelled naming `to`, one commit, its map's act `rename`. Built, never run here."
  defexport(citation_migration_rename(repo, from, to),
    do: CitationMigration.rename(repo, from, to)
  )

  @doc "What a resident reads of her own migration: its state (when she was asked, and answered), her map, each of her own rewrites as old, new and where (file and line, 2.25 q7's lean), and each platform write whose citation of her scope would not have resolved (seshat#148's exemption, 2.25 q8)."
  defexport(citation_migration_report(resident_id), do: CitationMigration.report(resident_id))

  @doc "Every scope in order: each resident asked if she has not been, each who said yes run, each house run; the platform's mark once every resident has answered and been run or kept her spellings and every house is run. `{:ok, %{scopes, done}}`. Run by an operator only."
  defexport(citation_migration_run_all(), do: CitationMigration.run_all())

  @doc "Every occurrence of a target, resolved the same way, `mark:` as for `references/3` (seshat#143): matched by the target's identity, so every spelling, pin and anchor of it is found, and listed per citing scope, hers first (`scope` nil), then each house's and succession's she may read (`scope` `house/<slug>` or `succession/<name>`), whose rows are resolved for her and marked nowhere. A document's occurrences are matched by the lineage holding its path, or, not bound to a lineage (not yet bound, unbound or ambiguous, seshat#145), by the path. Cited by of a session lists its own citers first and then each cited turn apart (`turn` on each row). A string with no identity (not a citation, or a legacy pull request with no repository named) is matched as written. `reader:` (an actor, her witness) lists and resolves them for that reader: each house's and succession's occurrences only in a file the reader may read (seshat#147, `readable_citers/3`), marked nowhere."
  defexport(cited_by(resident_id, target), do: Service.cited_by(resident_id, target))

  @doc "Every occurrence of a target, resolved the same way, `mark:` as for `references/3` (seshat#143): matched by the target's identity, so every spelling, pin and anchor of it is found, and listed per citing scope, hers first (`scope` nil), then each house's and succession's she may read (`scope` `house/<slug>` or `succession/<name>`), whose rows are resolved for her and marked nowhere. A document's occurrences are matched by the lineage holding its path, or, not bound to a lineage (not yet bound, unbound or ambiguous, seshat#145), by the path. Cited by of a session lists its own citers first and then each cited turn apart (`turn` on each row). A string with no identity (not a citation, or a legacy pull request with no repository named) is matched as written. `reader:` (an actor, her witness) lists and resolves them for that reader: each house's and succession's occurrences only in a file the reader may read (seshat#147, `readable_citers/3`), marked nowhere."
  defexport(cited_by(resident_id, target, opts), do: Service.cited_by(resident_id, target, opts))

  @doc "Her acceptance of her witness's proposed classification is her act on the copy (kumbukumbu#215), held to its source as her own is."
  defexport(copy_source_accepted_within(resident_id, path, arg3, proposals),
    do: CopySource.accepted_within(resident_id, path, arg3, proposals)
  )

  @doc "The answer's line: what was copied, never its words."
  defexport(copy_source_answer(c), do: CopySource.answer(c))

  @doc "What the write's event carries of its source."
  defexport(copy_source_event(c), do: CopySource.event(c))

  @doc "A copy's file in her library (seshat#177): its provenance as its front matter, then its words untransformed."
  defexport(copy_source_file(copy), do: CopySource.file(copy))

  @doc "Kept labels in words: `person/domain` each, the common room, or unclassified."
  defexport(copy_source_label_words(labels), do: CopySource.label_words(labels))

  @doc "A source's labels as they stand now, as kept labels: a letter by her classification, else the labels pass's latest derivation, else the labels it was sent with; a turn by its messages' labels; a code file the common room; nothing found, unclassified."
  defexport(copy_source_labels_now(resident_id, arg2),
    do: CopySource.labels_now(resident_id, arg2)
  )

  @doc "A copy's birth labels as a kept ledger (seshat#100), what its write records."
  defexport(copy_source_ledger(map), do: CopySource.ledger(map))

  @doc "Whether classifying her library file `path` as `person`/`domain` (nil: the common room) stays within its source, when the file is a record- or code-sourced copy: the same as the source's current labels or narrower, under her agreement's domain policies, an unclassified source the narrowest (kumbukumbu#215). `:ok` for every other file."
  defexport(copy_source_not_past_source(resident_id, path, person, domain),
    do: CopySource.not_past_source(resident_id, path, person, domain)
  )

  @doc "Whether every member's own read of the source resolves (kumbukumbu#214): a code file by the same pinned read, one for each distinct account; a record by each member's follow, which must give words; a house, housemate or workspace document by each member's read of its citation. `:ok`, or `:refused`, never which member failed or why."
  defexport(copy_source_readable_by(arg1, members), do: CopySource.readable_by(arg1, members))

  @doc "Check (3) of a widening (kumbukumbu#215): the source read again as every member of the target audience, and a record rendered again by its recorded version and its digest compared. `:ok`, `{:refused, :unreadable}` or `{:refused, :changed}`."
  defexport(copy_source_recheck(resident_id, source, members),
    do: CopySource.recheck(resident_id, source, members)
  )

  @doc "Resolves `from` for a resident's actor: `{:ok, copy}` or the read's refusal, nothing written. Anyone else's `from` is refused, as seshat#84 refused it."
  defexport(copy_source_resolve(actor, from), do: CopySource.resolve(actor, from))

  @doc "Record and code sources from the writes on the lineage holding this path."
  defexport(copy_source_sources(resident_id, path, commit),
    do: CopySource.sources(resident_id, path, commit)
  )

  @doc "The file a document citation names: `writing/the-bake-off` is `writing/the-bake-off.md`, a ref with an extension is the path itself, a keepsake's is its name at the root (`keepsake/pocket-andrew` is `pocket-andrew.md`), and an anchor after `#` is not part of it."
  defexport(document_path(kind, ref), do: Service.document_path(kind, ref))

  @doc "References that resolved once and do not now: every reference with a `resolved_at` is resolved again on this read, since resolution is the read's and nobody reads a piece whose target quietly went. One resolve per such reference, nightly from the audit (huginn-muninn#15)."
  defexport(drift(resident_id), do: Service.drift(resident_id))

  @doc "Every citation in a text, in order of first appearance, each distinct string once with its count (apsu#63): slug, kind, ref, pin, anchor and the target as written."
  defexport(extract(text), span: false, do: Service.extract(text))

  @doc "Every citation in a resident's own file (seshat/citations#3): as `extract/1`, a house task's short form `T<n>` under her house's name, with no scope while she has no named house."
  defexport(extract_hers(text, resident_id),
    span: false,
    do: Service.extract_hers(text, resident_id)
  )

  @doc "Every appearance of a citation in `text`, ungrouped, with its byte offset (`Canonical.spans/1`)."
  defexport(spans(text), span: false, do: Canonical.spans(text))

  @doc "Follows one citation string for a reader (seshat#146, #147): the string read through the grammar, with the stored occurrence's binding and moment when `from: {resident_id, path}` names the citing document that holds it. `pinned: true` is the explicit read at the pin, the only read that gives old bytes (`content`). `Resolution.follow/3`'s answer, or `{:unresolved, %{reason: nil, words}}` for a string that is not one citation."
  defexport(follow(reader, text), do: Service.follow(reader, text))

  @doc "Each citation's identifying line as she can open it now (memory's records port, kumbukumbu/edges#2): `Service.record_lines/2`."
  defexport(record_lines(id, citations), do: Service.record_lines(id, citations))

  @doc "Follows one citation string for a reader (seshat#146, #147): the string read through the grammar, with the stored occurrence's binding and moment when `from: {resident_id, path}` names the citing document that holds it. `pinned: true` is the explicit read at the pin, the only read that gives old bytes (`content`). `Resolution.follow/3`'s answer, or `{:unresolved, %{reason: nil, words}}` for a string that is not one citation."
  defexport(follow(reader, text, opts), do: Service.follow(reader, text, opts))

  @doc "The frontmatter (`key: value` lines between `---` fences) and the body."
  defexport(frontmatter(text), span: false, do: Service.frontmatter(text))

  @doc "A house citation's parts (gaia#44, sima-qian#61): `house/<slug>:thread/<id>` or `house/<slug>:doc/<path>`, either with `@<commit>`, as `{:ok, %{house, kind, ref, path, at}}`; `:error` for anything else. `path` is what `household_read` takes."
  defexport(house(text), span: false, do: Service.house(text))

  @doc "Records the commit's identity: `repo` the repository's key, `before` its files before the commit (`%{path => sha}`), `changes` the commit's, `commit` its sha and `author` the name it was committed under."
  defexport(house_identity_record(repo, before, changes, commit, author),
    do: HouseIdentity.record(repo, before, changes, commit, author)
  )

  @doc "One citing file's rows bound (seshat#145, #147, #151): each document's by its moment, a housemate's only as far as her published commits show, an outside source's to the copy that stood then. The context and the rows."
  defexport(identity_rebuild_bind_file(ctx, resident_id, segments, rows),
    do: IdentityRebuild.bind_file(ctx, resident_id, segments, rows, fresh: true)
  )

  @doc "The occurrences the rebuild could not bind in a scope, for its owner (seshat#149's report, which the migration's carries): each unbound or ambiguous one, and each pin that binds nothing, with its file, its string as written, what it found and its moment."
  defexport(identity_rebuild_report(repo), do: IdentityRebuild.report(repo))

  @doc "The whole rebuild: the server's key, every resident, then every house and succession workspace a resident cites from, then the platform's mark. `{:ok, %{fingerprint, scopes}}`, each scope's figures by its key; a scope that fails is logged and named, and leaves the platform unmarked, so the migration waits."
  defexport(identity_rebuild_run_all(opts), do: IdentityRebuild.run_all(opts))

  @doc "The scopes a resident's occurrences name, to their repositories (`Oneiroi.Seshat.Citations.BindingScopes.scopes/2`)."
  defexport(identity_rebuild_scopes(resident_id, rows),
    do: IdentityRebuild.scopes(resident_id, rows)
  )

  @doc "The citations in a text: `%{slug, kind, ref}`, each once."
  defexport(lineage_citations_in(text), do: Lineage.citations_in(text))

  @doc "Her classification of a document (seshat#102): `%{person, domain}`, domain nil for the common room; nil when none."
  defexport(lineage_classification(resident_id, path),
    do: Lineage.classification(resident_id, path)
  )

  @doc "A journal row as written, its kept labels, or nil."
  defexport(lineage_journal_row(resident_id, day, number),
    do: Lineage.journal_row(resident_id, day, number)
  )

  @doc "The path a document citation names."
  defexport(lineage_path(kind, ref), do: Lineage.path(kind, ref))

  @doc "The citations a document's head makes, as the index keeps them: `%{slug, kind, ref}`."
  defexport(lineage_references(resident_id, path), do: Lineage.references(resident_id, path))

  @doc "A path's written versions, newest first."
  defexport(lineage_versions(resident_id, path), do: Lineage.versions(resident_id, path))

  @doc "The lineage holding `path` now, or nil."
  defexport(lineages_at(lineages, path), span: false, do: Lineages.at(lineages, path))

  @doc "The lineage a write or an adoption at `path` would be of, and whether it registers a new one: `{lineage, true}` for a path no lineage holds."
  defexport(lineages_for_registration(f, scope, path),
    span: false,
    do: Lineages.for_registration(f, scope, path)
  )

  @doc "One event folded: `{fold, rows}`. Every library event may be given; those that are no act of the path history fold to themselves and no row. An event's own `lineage` is taken when it has one; an event from before this build is given the id the fold mints."
  defexport(lineages_step(f, e), span: false, do: Lineages.step(f, e))

  @doc "Whether an archive left its tombstone file at `path` and no document has been written there since."
  defexport(lineages_tombstone?(lineages, path),
    span: false,
    do: Lineages.tombstone?(lineages, path)
  )

  @doc "Whether an occurrence names a document (its identity a lineage, bound later), rather than a record, a thread or code."
  defexport(occurrences_document?(arg1), span: false, do: Occurrences.document?(arg1))

  @doc "The stored fields of one occurrence, from the grammar's (`Ref.extract/3`): `target` the string as written, `slug` its scope as written without its server, `kind`, `ref`, `identity`, `path`, `pin`, `anchor`, `server`, `count` and `binding` (nil: `Binding` binds it)."
  defexport(occurrences_fields(occ), span: false, do: Occurrences.fields(occ))

  @doc "The archive's row when the latest act at `path` archived its lineage (the file there is a tombstone, no document), else nil."
  defexport(path_history_archived(resident_id, path), do: PathHistory.archived(resident_id, path))

  @doc "The paths an archive left a tombstone file at and nothing was written over since."
  defexport(path_history_tombstones(resident_id), do: PathHistory.tombstones(resident_id))

  @doc "The copy for publishing: frontmatter and citations stripped."
  defexport(publish_copy(resident_id, path), do: Service.publish_copy(resident_id, path))

  @doc "The hook a reader's cited-by passes another scope's occurrences through (seshat#143's \"a reader's cited-by lists only occurrences in documents that reader may read\", seshat#147): a member reads a house's or a workspace's files under its read and visibility rules (`Household.readable?/3`), so a thread or document hidden from the reader (a witness reading `own`) lists none of its occurrences, and a repository the reader is no member of lists none."
  defexport(readable_citers(reader, repo, rows), do: Service.readable_citers(reader, repo, rows))

  @doc "Every reason the list names."
  defexport(reasons_all(), span: false, do: Reasons.all())

  @doc "A reason's words. Those that carry facts take them: `:ambiguous` its count; `:removed` its date and by whom (`by:` a party's kind, `who:` a house author's name); `:archived` its date, by whom, why and where; `:no_such_revision` its path and commit; `:changed_since` its pin, and `read: true` the pinned read's pointer, `replies:` a thread's count since, `branch: true` or `gone: path` code's default branch (seshat#146); `:followed_from` its path; `:refetched` `copy:` the latest copy's date or `cited_copy:` the cited one's (seshat#151); `:no_copy_at` its commit."
  defexport(reasons_words(reason, facts), span: false, do: Reasons.words(reason, facts))

  @doc "Whether the rebuild has bound `repo` (a repository's tuple, or `:platform` for every scope)."
  defexport(rebuild_mark_done?(repo), do: RebuildMark.done?(repo))

  @doc "Attaches `citation` to her record (#148): `{:ok, row}`, or refused (`:seshat_attach_refused`) for a kind nobody attaches to, a record that is not there, a writer who is neither she nor her witness, no why, or a citation that does not resolve for its writer now."
  defexport(record_citers_attach(resident_id, record_kind, record_id, citation, actor, note),
    do: RecordCiters.attach(resident_id, record_kind, record_id, citation, actor, note)
  )

  @doc "The record kinds a citation may be attached to."
  defexport(record_citers_attachable(), do: RecordCiters.attachable())

  @doc "One record's occurrences: its words' first, then each attached, with who attached it and why."
  defexport(record_citers_of_record(resident_id, record_kind, record_id),
    do: RecordCiters.of_record(resident_id, record_kind, record_id)
  )

  @doc "The occurrences in a record's words, recorded as it is written: each distinct string one row with its count, bound at `at` once her scope is rebuilt. `:ok`; a record already recorded keeps its rows."
  defexport(record_citers_record(resident_id, record_kind, record_id, text, at),
    do: RecordCiters.record(resident_id, record_kind, record_id, text, at)
  )

  @doc "`:ok` when the row exists for the resident, `:absent` when it does not."
  defexport(record_targets_exists(resident_id, kind, path),
    do: RecordTargets.exists(resident_id, kind, path)
  )

  @doc "Delegates to `Citations.RecordTargets.history/2`."
  defexport(record_targets_history(id, targets), do: RecordTargets.history(id, targets))

  @doc "Delegates to `Citations.RecordTargets.metadata/2`."
  defexport(record_targets_metadata(id, target), do: RecordTargets.metadata(id, target))

  @doc "`metadata/2` for many targets at once, keyed by target. Bookmarks, the kind a turn names most, are read in one batch rather than one by one (kumbukumbu#198's budget); every other kind as `metadata/2` reads it."
  defexport(record_targets_metadata_many(id, targets),
    do: RecordTargets.metadata_many(id, targets)
  )

  @doc "A document's references, each resolved now and the row marked; `mark: false` resolves the same and marks nothing, for a read that must write nothing (a regression trial's, eunomia#10). `reader:` (an actor) resolves them for another reader, her witness, under seshat#147's rules, and marks nothing: the mark is her own resolution's."
  defexport(references(resident_id, path), do: Service.references(resident_id, path))

  @doc "A document's references, each resolved now and the row marked; `mark: false` resolves the same and marks nothing, for a read that must write nothing (a regression trial's, eunomia#10). `reader:` (an actor) resolves them for another reader, her witness, under seshat#147's rules, and marks nothing: the mark is her own resolution's."
  defexport(references(resident_id, path, opts), do: Service.references(resident_id, path, opts))

  @doc "Forgets the built pattern, so the next extract learns a kind just defined (seshat#51)."
  defexport(relearn(), do: Service.relearn())

  @doc "Follows one citation (an occurrence as the grammar reads it, with its stored `binding` and `moment` when it has them) for a reader. `pinned: true` asks for the explicit read at the pin. See the moduledoc for the answer."
  defexport(resolution_follow(reader, citation, opts),
    do: Resolution.follow(reader, citation, opts)
  )

  @doc "Resolves one citation for a reader now (seshat#145, #146, #147, #152): `{:ok, label}`, the label with its notices after it, or `{:unresolved, words}`, every reason in `Oneiroi.Seshat.Citations.Reasons`' words. The reader is a resident (`%{id, slug}`, her actor) or a witness's actor; `Oneiroi.Seshat.Citations.Resolution` holds the rules."
  defexport(resolve(reader, citation), test: true, do: Service.resolve(reader, citation))

  @doc "Whether `<her slug>:<kind>/<ref>` resolves for her now: the records port's answer (kumbukumbu#127)."
  defexport(resolves?(resident_id, kind, ref), do: Service.resolves?(resident_id, kind, ref))

  @doc "The review copy: content, status, and the references resolved (F25), `mark:` as for `references/3`."
  defexport(review(resident_id, path), do: Service.review(resident_id, path))

  @doc "The review copy: content, status, and the references resolved (F25), `mark:` as for `references/3`."
  defexport(review(resident_id, path, opts), do: Service.review(resident_id, path, opts))

  @doc "A scope's map, every line, oldest first: what a resident reads of her own and an export carries."
  defexport(rewrite_maps_all(repo), do: RewriteMaps.all(repo))

  @doc "Records a rewrite's map: `repo` the repository (`{:resident, id}`, `{:household, id}` or a succession workspace's repository), `commit` the rewrite's commit, `entries` each `%{old, new, file, line}`, `act` one of `acts/0`, `by` the actor's name. Answers how many lines were recorded."
  defexport(rewrite_maps_record(repo, commit, entries, act, by),
    do: RewriteMaps.record(repo, commit, entries, act, by)
  )

  @doc "A writing piece's status from its frontmatter, `draft` when none; nil for a kind without one."
  defexport(status(arg1, text), do: Service.status(arg1, text))

  @doc "The text with every citation removed: the copy for publishing (F25)."
  defexport(strip(text), span: false, do: Service.strip(text))

  @doc "A succession workspace's citation (seshat#116): `succession/<her slug>-<episode>:thread/<id>` or `:doc/<path>`, either with `@<commit>`, as `{:ok, %{succession, kind, ref, path, at}}` (`succession` the `<her slug>-<episode>` name); `:error` for anything else. `path` is what a read of the workspace takes."
  defexport(succession(text), span: false, do: Service.succession(text))

  @doc "The title: the frontmatter's, else the first heading, else the file's name."
  defexport(title(path, text), do: Service.title(path, text))

  @doc "The text with the given frontmatter keys set, the fences added when there were none."
  defexport(with_frontmatter(text, fields),
    span: false,
    do: Service.with_frontmatter(text, fields)
  )

  @doc "Reads the unfinished move's phase from the repository and path history."
  @spec task_move_phase(String.t(), map()) :: String.t()
  defexport(task_move_phase(h, move), do: TaskMove.phase({:household, h}, move))

  @doc "The current holder of an index path."
  @spec task_lineage(tuple(), String.t()) :: String.t() | nil
  defexport(task_lineage(repo, path), do: PathHistory.house_lineage(repo, path))

  @doc "Establishes the index's lineage before a move."
  @spec ready_task_lineage(tuple(), String.t()) ::
          {:ok, String.t()} | {:error, Oneiroi.Seshat.Error.t()}
  defexport(ready_task_lineage(repo, path), do: IdentityRebuild.ready_task_lineage(repo, path))

  @doc "The next operation and the evidence for it."
  @spec task_move_state(tuple(), map()) :: {String.t(), term()}
  defexport(task_move_state(repo, move), do: TaskMove.state(repo, move))

  @doc "The move commit's message."
  @spec task_move_message(map()) :: String.t()
  defexport(task_move_message(move), do: TaskMove.message(move))

  @doc "Records both sides and the index's citations together."
  @spec record_task_move(tuple(), map(), map(), String.t()) :: :ok
  defexport(record_task_move(repo, move, commit, words),
    do: HouseIdentity.record_move(repo, move, commit, words)
  )

  @doc "Follows a direct citation of a task index for its reader."
  @spec task_index_path(Oneiroi.Actor.t(), map()) ::
          {:ok, String.t(), list()} | {:unresolved, map()}
  defexport(task_index_path(actor, cite), do: Resolution.task_index_path(actor, cite))
end
