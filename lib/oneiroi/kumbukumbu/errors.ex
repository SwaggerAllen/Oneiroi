defmodule Oneiroi.Kumbukumbu.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Kumbukumbu.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:kumbukumbu_session_private,
       "the session is the resident's own under its contract: listed, not opened, until the resident shares it",
       remedy: "ask the resident, or renegotiate the term"},
      {:kumbukumbu_no_such_session, "no session with that key is open for the resident",
       remedy: "open one, or read the key off the session list"},
      {:kumbukumbu_no_such_message,
       "the session holds no message at that cursor and no turn with that ref (kumbukumbu#57)",
       remedy: "read the cursor or the turn ref off the transcript"},
      {:kumbukumbu_range_invalid,
       "a range's bounds are ISO dates or ISO instants, and a day range runs forward over at most 366 days (kumbukumbu#57, #58)",
       remedy: "give YYYY-MM-DD or a full ISO instant, from no later than to"},
      {:kumbukumbu_kind_invalid, "the session kind is not one memory captures",
       remedy:
         "main, free_time or hands; an adapter's and an import's are opened by their own routes, and a regression session is never captured (spec §6.4)"},
      {:kumbukumbu_domain_invalid,
       "a message's domain is a slug (a letter, then letters, digits or hyphens, at most 32) of a person's life, the person an account or resident by id, on a turn by its ref",
       remedy:
         "name the domain as a slug (recovery, business, family), or none for the common room"},
      {:kumbukumbu_thread_invalid,
       "a turn marked a thread reply names its turn by ref and the thread by its path (kumbukumbu#146)",
       remedy: "give the turn's ref and the thread's path, with the reply's number"},
      {:kumbukumbu_domain_per_message,
       "a conversation has no domain of its own: each message carries one (P23-R1, kumbukumbu#72)",
       remedy:
         "open the session without a domain, and tag its messages: the composer's chip, or the tag route on a turn"},
      {:kumbukumbu_empty_turn, "a turn with no messages cannot be captured",
       remedy:
         "send the turn's messages; a turn that produced nothing is a capture failure, not an empty capture"},
      {:kumbukumbu_no_such_failure, "no open capture failure has that turn ref",
       remedy: "read the open failures; one already resolved is resolved"},
      {:kumbukumbu_failure_settled,
       "that failed turn is already settled, run again or dismissed, from the chat or the bell (brain#143)",
       remedy: "nothing to do: one failure is settled once, wherever it is shown"},
      {:kumbukumbu_no_such_turn, "no captured turn in the session has that ref",
       remedy: "anchor on a captured turn, or pass anchor_at for one still in flight"},
      {:kumbukumbu_summary_empty, "a compaction needs a summary with words in it",
       remedy: "a model that returned nothing has not compacted; try on the next turn"},
      {:kumbukumbu_not_the_resident, "bookmarks are the resident's words (spec §6.3)",
       remedy: "a witness proposes a bookmark and the resident writes or accepts it"},
      {:kumbukumbu_not_the_witness, "the tag set is the witness's to decide (spec §6.3)",
       remedy: "propose the tag; the witness approves or rejects it"},
      {:kumbukumbu_line_invalid, "a bookmark's line is at most 120 characters and not blank",
       remedy: "say it in a line; the summary holds the rest"},
      {:kumbukumbu_no_such_bookmark, "no bookmark has that number", remedy: "read the index"},
      {:kumbukumbu_no_learning,
       "no learning is recorded for that turn: it gave no feedback and its outputs cited nothing, or the refold that records it has not been started (kumbukumbu#161, #162)",
       remedy:
         "read the turn ref off the transcript; once the refold runs, every turn since the first event is recorded"},
      {:kumbukumbu_weight_invalid,
       "a bookmark's importance is 0 to 3 and its status one line of at most 160 characters",
       remedy: "give 0 (none), 1, 2 or 3 (a milestone), and a short line of where it stands"},
      {:kumbukumbu_span_not_grown, "a span is at least one turn and only ever grows",
       remedy: "extend with more turns back than the bookmark has"},
      {:kumbukumbu_revision_kind_invalid, "a revision corrects a fact or a stance",
       remedy: "say which"},
      {:kumbukumbu_revision_text_invalid,
       "a revision is one text of at most 2,000 characters, not blank",
       remedy: "say what is right"},
      {:kumbukumbu_record_kind_invalid,
       "a record classified here is a journal row (`<day>/<n>`), a letter or a letter to her next self (its number), and one she has (kumbukumbu#110)",
       remedy:
         "name journal, letter or self_letter and its id; a file is classified with document_classify, a turn's messages with domain_tag"},
      {:kumbukumbu_record_proposal_invalid,
       "a record's classification is hers (kumbukumbu#110): the witness proposes one, she answers (kumbukumbu#135)",
       remedy: "propose from the witness's side; answer from her own turn"},
      {:kumbukumbu_no_record_proposal,
       "no classification proposal is waiting on that record (kumbukumbu#135)",
       remedy: "list what waits with classification_list"},
      {:kumbukumbu_no_such_record, "she has no record of that kind with that id (kumbukumbu#135)",
       remedy: "read the id off the record: a journal row as <day>/<n>, a letter by its number"},
      {:kumbukumbu_domain_declared,
       "only a domain the agreement does not declare is recategorized whole (kumbukumbu#110): a declared one moves by agreement",
       remedy:
         "name a domain domain_review lists as undeclared; to move one turn of a declared domain, tag that turn"},
      {:kumbukumbu_domain_undeclared,
       "that domain is not declared in the agreement in force: a domain is named only once the dyad has declared it with its policy (kumbukumbu#90, agathos-daimon#57)",
       remedy:
         "name one of the declared domains, or none for the common room; a new domain is declared in the agreement first"},
      {:kumbukumbu_withheld_by_policy,
       "withheld by policy: what this turn's context holds may not reach that audience, by the dyad's domain policies, and no review released it; nothing was delivered (kumbukumbu#80, #82)",
       remedy:
         "say it where the policies allow (in your own chat, or to an audience they grant), or let the turn's context move on; the policies are the dyad's to change by agreement"},
      {:kumbukumbu_unwrap_refused,
       "an unwrap releases one withheld input from her own composition by her deliberate act, with a note; delivery to an audience has no unwrap (kumbukumbu#79)",
       remedy: "name an input the decision withheld, and say why you release it"},
      {:kumbukumbu_letter_invalid,
       "a house letter is a text of up to 20,000 characters, to a conversation's name or `house`",
       remedy: "address it to the Oneiroi chat, a Claude Code conversation by its name, or house"},
      {:kumbukumbu_letter_unaddressed,
       "no conversation answers to that name, so the letter would never be read",
       remedy:
         "address it by a name from the list: house, Free time, the Oneiroi chat, or a conversation's name exactly as the list gives it"},
      {:kumbukumbu_letter_run_ended,
       "the work run it is addressed to has ended, and a letter from this chat to an ended run would come back to this chat unread, so no letter was sent (kumbukumbu#145)",
       remedy:
         "reach the task from here with queue_task_note (a note on its page and thread) or queue_question (a question on one of its steps), or send the letter once a run of the task is live"},
      {:kumbukumbu_no_such_letter, "no house letter has that number",
       remedy: "list the letters; a reply answers one that was sent"},
      {:kumbukumbu_letter_not_from_sibling,
       "the letter you answer did not come from the resident you are writing to",
       remedy:
         "answer a letter by the number it has in your letters, from the resident it came from; or send without in_reply_to"},
      {:kumbukumbu_no_such_revision, "no proposed revision has that number",
       remedy: "read the revisions; an applied or declined one is decided"},
      {:kumbukumbu_no_such_proposal, "no open proposal has that ref",
       remedy: "one accepted or declined is decided; read the open proposals"},
      {:kumbukumbu_slug_invalid,
       "a tag is a slug: lowercase letters, digits and hyphens, 40 at most",
       remedy: "spell it as a slug"},
      {:kumbukumbu_tag_exists, "the tag is already in the set, or already proposed",
       remedy: "apply it, or wait for the decision on the proposal"},
      {:kumbukumbu_tag_not_active,
       "only an active tag applies; this one is proposed, retired or unknown",
       remedy: "read the tag set; propose the tag if it is missing"},
      {:kumbukumbu_no_such_tag, "no active tag has that slug", remedy: "read the tag set"},
      {:kumbukumbu_target_invalid,
       "a tagging targets a row of a taggable kind that exists (kumbukumbu#127): a bookmark, a conversation, a turn, a position, a prediction, a date, a figure, a document, a journal day or row, a habit or a seed",
       remedy:
         "bookmark, position, prediction, date, habit or seed by number, conversation by session key, turn by ref, figure by key, document by path, journal by <day> or <day>/<n>"},
      {:kumbukumbu_evidence_invalid, "a pin's evidence is a soul line's number",
       remedy: "give the number of the soul line the moment evidences, or none"},
      {:kumbukumbu_register_invalid,
       "a bookmark's register is correction, praise, instruction or play, or none (spec §6.13, P8)",
       remedy: "say which register the moment was in, or leave it"},
      {:kumbukumbu_how_invalid, "a capture failure is resolved as retried or marked_lost",
       remedy:
         "say which: retried when the turn was captured again, marked_lost when it never will be"},
      {:kumbukumbu_embedding_mismatch,
       "the provider answered vectors that do not fit the texts sent: another count, or another width",
       remedy:
         "the embedding model and KUMBUKUMBU_EMBEDDING_WIDTH disagree; the refresh changed nothing and runs again on the next turn"},
      {:kumbukumbu_command_refused,
       "the command was refused before memory read it: an actor, an instant or a decision's note was missing",
       remedy: "a decision carries a note; the details name what was missing"},
      {:kumbukumbu_react_invalid,
       "a react is one emoji, or a short run of them, on the other party's message in a turn, a house letter that exists, or a document of the library (kumbukumbu#61)",
       remedy:
         "name the conversation and turn, the letter's number, or the document's path, and give an emoji"},
      {:kumbukumbu_letters_unread,
       "her memory stream, or the log past the letters projection, could not be read, so her letters were neither verified nor rebuilt; nothing was written (kumbukumbu#130)",
       remedy: "the platform's; read the cause on the log line and run it again"},
      {:kumbukumbu_dispatch_failed,
       "the command did not complete: the event store failed, or a projection did not catch up in time",
       remedy: "the platform's; retry, and read the cause on the log line"}
    ]
  end
end
