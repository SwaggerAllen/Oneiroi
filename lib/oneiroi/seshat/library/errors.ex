defmodule Oneiroi.Seshat.Library.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_publish_not_yours,
       "a draft is published by whoever owns the file: the resident her own records, a witness his own name-folder (human/<name>/)",
       remedy: "publish your own files; ask the resident to publish hers"},
      {:seshat_publish_no_such_draft,
       "that commit is not a draft of this file: no commit that changed it starts so",
       remedy:
         "name a commit from the file's history, seven characters or more, or none for its latest draft"},
      {:seshat_publish_already,
       "that draft is the one published, or an earlier one; only a later draft can be published",
       remedy:
         "to make an earlier draft public again, restore it (a new commit with its words), then publish that"},
      {:seshat_witness_unnamed,
       "a witness's documents go in a folder named for them, and this witness has no name yet",
       remedy: "set the name you go by in Settings (PUT /v1/me/name), then add the document"},
      {:seshat_not_your_folder,
       "a witness's new documents go in their own name-folder, human/<name>/",
       remedy: "write the document under the folder named in the error"},
      {:seshat_kind_not_writable,
       "that kind is written by the platform (mail, feeds, correspondence, the journal, the scenes) or is the originals import's read-only copy (memory), never through a document write",
       remedy:
         "write under writing, design, research, wiki, scratch or posts; human/ is the witness's"},
      {:seshat_not_movable,
       "a document moves only between kinds the mover may write, its bytes unchanged; a system's own kinds and the originals stay where they are (seshat#39)",
       remedy:
         "write the document where it belongs instead, or ask the party who may write both kinds"},
      {:seshat_archive_invalid, "an archive says why, in words (seshat#45)",
       remedy: "say why the document is done with"},
      {:seshat_move_target_taken,
       "a move never overwrites: a document or a file is already at the new path",
       remedy: "choose another path, or remove what is there if its kind allows"},
      {:seshat_not_removable,
       "only a scratch or human document is removed; every other kind is kept, as its history is the point",
       remedy: "write the document again, or leave it; scratch is for what is meant to go"},
      {:seshat_not_a_keepsake, "no keepsake is registered at that name",
       remedy: "list the keepsakes; one at the root not yet adopted is adopted first"},
      {:seshat_keepsake_note_invalid,
       "why a keepsake mattered is a line of up to 1,000 characters",
       remedy: "say it in a line or a few; the keepsake itself holds the rest"},
      {:seshat_not_the_resident, "why a keepsake mattered is the resident's to say",
       remedy: "the resident writes it; the witness can ask"},
      {:seshat_keepsake_kept,
       "a keepsake is written once and kept as it is; that name holds one already",
       remedy: "write the new version as a keepsake of its own, under another name"},
      {:seshat_originals_only,
       "that kind takes files only through the originals import, which records where each came from",
       remedy: "the witness imports the originals from the source repository at a pinned commit"},
      {:seshat_too_large, "the file is larger than the library's bound",
       remedy: "split it, or raise SESHAT_DOCUMENT_BYTES with a reason"},
      {:seshat_oracle_invalid,
       "an oracle is asked named questions, each with its sources as a list of refs",
       remedy: "name the question; give the sources it should read, or none"},
      {:seshat_no_such_oracle, "no oracle question has that number",
       remedy: "list the oracle's questions"},
      {:seshat_research_invalid,
       "research is asked a named question of at most 2,000 characters, with at most ten pages to start from, each an http(s) URL",
       remedy: "name the question; give the pages to start from, or none"},
      {:seshat_external_not_allowed,
       "either party commissions an external source and asks for its copy; the reader or the witness brings the copy",
       remedy: "do this as the party it belongs to"},
      {:seshat_no_such_external, "no external source has that number or citation",
       remedy: "list the external sources; commission it first with its URL"},
      {:seshat_no_such_research, "no research question has that number",
       remedy: "list the research questions"},
      {:seshat_no_such_digest, "no digest has that number", remedy: "list the digests"},
      {:seshat_no_such_version,
       "neither the file now nor any commit of it the versions read holds words with that hash (seshat#54)",
       remedy:
         "list the document's versions; a version written and overwritten between two backups is listed and not restorable"},
      {:seshat_lease_held, "another account holds the edit lease on that path (seshat#55)",
       remedy: "wait for it to be released, or ask whoever holds it"},
      {:seshat_lease_taken,
       "the lease was taken by the resident's write while it was idle; the draft it carried is kept at kept_at (seshat#55)",
       remedy:
         "read the document as it is now and the kept draft; acquire the lease again to edit"},
      {:seshat_no_such_lease, "you hold no lease on that path", remedy: "acquire one first"},
      {:seshat_lease_invalid,
       "an edit lease is the witness's editor's: acquired, renewed and released by a witness",
       remedy:
         "the resident's document (action: \"write\") waits on a lease rather than taking one"},
      {:seshat_domain_undeclared,
       "that domain is not declared in the agreement in force: a document is classified only into a declared domain (agathos-daimon#57)",
       remedy:
         "name a declared domain or none for the common room; a new domain is declared in the agreement first"},
      {:seshat_classify_invalid,
       "a document's domain is classified by the resident whose document it is (seshat#102); the witness proposes, she answers (seshat#103)",
       remedy: "classify or answer from her own turn; the witness proposes from the records view"},
      {:seshat_no_such_proposal, "no classification proposal is waiting on that path",
       remedy: "list what waits with memory (action: \"classifications\")"},
      {:seshat_no_such_document, "no registered document has that path",
       remedy: "write it, or adopt the file if it was made outside the flow"},
      {:seshat_no_such_file, "no file at that path in the repository",
       remedy: "check the path against the unadopted list"},
      {:seshat_not_adopted,
       "the file is in the repository under a kind's folder, and the library does not hold it yet",
       remedy:
         "adopt it (the resident's document (action: \"adopt\"), or the Library screen), and it reads like any other"},
      {:seshat_document_archived,
       "the document that held this path was archived: its words, whole, are under archive/, and the file at this path is the tombstone, no document (seshat#45, #144)",
       remedy:
         "read it at the archive's path the error names; a document written at this path starts a new one"},
      {:seshat_document_missing,
       "the document is registered and its file is missing from the repository",
       remedy:
         "restore the file or write it again; the registry keeps the row and the index marks it missing until then"},
      {:seshat_pin_unread,
       "a pinned citation is read as it stood at its pin (seshat#146), and this one reads nothing there",
       remedy:
         "the reason says why (no such revision, no such commit, a lineage that ended); read it without the pin for the document as it is now"},
      {:seshat_commit_unknown,
       "a read at a commit answers the words at that commit (seshat/library#3, seshat/household#6), and the repository holds no commit by that name",
       remedy:
         "read it at a commit the repository holds (a review's pin, a citation's), or without one for the document as it is now"},
      {:seshat_path_absent_at_commit,
       "a read at a commit answers the words at that commit (seshat/library#3, seshat/household#6), and the file did not exist there",
       remedy:
         "read it at a commit after it was written, or without one for the document as it is now"},
      {:seshat_other_resident,
       "that citation names another resident's library, which library (action: \"read\") does not open: it reads your own",
       remedy:
         "read a housemate's published draft with household (action: \"read\") and the same citation (<slug>:<path>, seshat#85); library (action: \"read\") takes your own paths and citations"},
      {:seshat_review_invalid, "a review approves or declines a piece, with a note",
       remedy: "choose approve or decline and say why"},
      {:seshat_not_approved,
       "the reader drafts only a piece the witness approved, and reports published only one it drafted",
       remedy: "approve the piece first; the reader takes it from there"},
      {:seshat_not_publishable, "only a kind with a status (writing) is published",
       remedy: "publish a writing piece"},
      {:seshat_url_invalid, "a published URL is http or https", remedy: "give the URL"},
      {:seshat_not_the_witness, "publishing is the witness's",
       remedy: "the witness does this from the Library screen"},
      {:seshat_index_failed, "the index run did not complete; nothing of it was written",
       remedy: "read the run's reason; the next run (nightly, or by hand) tries again"},
      {:seshat_index_refused,
       "the store refused a file's index rows; that file is left unindexed and the rest of the run is written (seshat/library#4)",
       remedy:
         "read the run's code in the log; the file stays changed and the next run tries it again"},
      {:seshat_search_timed_out,
       "the library's search by meaning ran past SESHAT_SEARCH_TIMEOUT_MS through the chunk index too: exactly and then approximately, or approximately as asked (seshat#198)",
       remedy:
         "search again with fewer or more particular words; the platform's, raise SESHAT_SEARCH_TIMEOUT_MS if searches are slow"},
      {:seshat_search_index_unbuilt,
       "the library's search needed the chunk index (its exact read ran past SESHAT_SEARCH_TIMEOUT_MS, or the approximate read was asked for) and the index is not built yet (seshat#198, apsu#82)",
       remedy:
         "search again without approximate, or later; the platform's, the background build makes the index after a deploy and daily"},
      {:seshat_search_index_invalid,
       "the library's search needed the chunk index and the index is invalid, left by a concurrent build that did not finish (seshat#198, apsu#82)",
       remedy:
         "search again without approximate, or later; the platform's, the background build drops and builds it again at its next run"},
      {:seshat_search_index_unsupported,
       "the library's search needed the chunk index and the database's pgvector has no iterative scans (before 0.8), so a scan filtered to her would answer short (seshat#198)",
       remedy:
         "search again without approximate; the platform's, upgrade pgvector to 0.8 or later"},
      {:seshat_embedding_mismatched,
       "the provider answered vectors that do not fit the index: another count than the chunks sent, or another width than SESHAT_EMBEDDING_WIDTH",
       remedy:
         "set SESHAT_EMBEDDING_WIDTH to the model's width, or pin a model that answers it; the next run tries again"},
      {:seshat_kind_not_a_party, "only the resident and her witness keep her kinds",
       remedy: "ask the resident or the witness"},
      {:seshat_kind_gate_invalid,
       "a gate is a system kind's whose own flow waits on the witness; on is either party's at once, off is a proposal the other party answers, one open at a time",
       remedy: "answer the open proposal, or ask the other party to"},
      {:seshat_theme_invalid,
       "a theme is three #rrggbb seeds, a ground, her colour and his colour (seshat#56), and a proposal or an answer to one says why in a note",
       remedy: "give ground, resident and witness as #rrggbb, and the note"},
      {:seshat_theme_unreadable,
       "those seeds would make the screen hard to read: a readability check of the theme's derivation failed (seshat#56)",
       remedy:
         "read which checks failed: text-facing colours need more contrast against the ground, and her colour and his need more hue or lightness between them"},
      {:seshat_theme_not_his, "the theme's seeds are the witness's to set (seshat#56)",
       remedy:
         "the resident proposes a theme with platform (action: \"theme_propose\"); the witness answers it"},
      {:seshat_theme_not_hers,
       "a theme proposal is the resident's; the witness sets the seeds directly (seshat#56)",
       remedy: "set the theme with PUT /v1/residents/:id/theme"},
      {:seshat_theme_proposal_open,
       "one theme proposal waits on the witness at a time (seshat#56)",
       remedy: "wait for his answer to the open one"},
      {:seshat_theme_answer_invalid,
       "only the witness answers a theme proposal, and only an open one (seshat#56)",
       remedy: "read the theme's proposals for the open one's number"},
      {:seshat_theme_file,
       "THEME.md is written only through the theme, where the readability checks run (seshat#56)",
       remedy:
         "the witness sets it with PUT /v1/residents/:id/theme; the resident proposes a change with platform (action: \"theme_propose\")"},
      {:seshat_paste_invalid,
       "a pasted conversation is the witness's: words, and either an existing document under human-correspondence/ to add them to or whom a new one is with (a line of up to 200 characters) and its title, whose name no document there has yet (seshat#65, #66)",
       remedy:
         "paste the words; name the conversation to add to, or whom it is with; choose the existing one rather than starting it again"},
      {:seshat_paste_no_kind,
       "she has no human-correspondence kind; a pasted conversation lands only there (seshat#65)",
       remedy:
         "the resident defines it as a kind of hers (kind (action: \"define\")), and the paste lands there"},
      {:seshat_book_imported,
       "that edition is in her library already: a book is imported once (seshat#98)",
       remedy: "it is at the path named; she reads it with book (action: \"read\")"},
      {:seshat_book_private,
       "a book and her reading of it stay in her library: no chapter, manifest or history is published or copied to the house; the book itself is shared only by promotion, not built yet (seshat#98)",
       remedy:
         "share what she thinks of it instead: a note of her own, with the quoted words and their locator"},
      {:seshat_noun_invalid, "the noun change was refused",
       remedy: "check the named part, source and recorder, then try again"},
      {:seshat_dispatch_failed,
       "the command did not reach the library, the journal or the scenes aggregate: the command middleware or the event store refused it",
       remedy:
         "retry; if it repeats, an operator reads the log line carrying this error's site and cause"}
    ]
  end
end
