defmodule Oneiroi.Kumbukumbu.Memory do
  @moduledoc """
  Memory's bookmarks, tags, revisions, letters and wakes, as the brain and
  the witness read and write them (spec §6.3): the facade of the memory
  subsystem, whose stream is `Oneiroi.Kumbukumbu.MemoryStream`.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu.Domains,
      Oneiroi.Kumbukumbu.Coders,
      Oneiroi.Kumbukumbu.Conversations,
      Oneiroi.Kumbukumbu.Edges,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.Letters,
      Oneiroi.Kumbukumbu.MemoryStream,
      Oneiroi.Kumbukumbu.Retrieval,
      Oneiroi.Kumbukumbu.Sessions,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.RetrievalStore,
      Oneiroi.Kumbukumbu.Traversal,
      Oneiroi.Kumbukumbu.Error
    ],
    exports: [
      # oneiroi:allow unwrapped_export a behaviour Ethos implements: a module, not a call
      Tree,
      # oneiroi:allow unwrapped_export a behaviour Seshat implements: a module, not a call
      Records
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :memory

  alias Oneiroi.Kumbukumbu.Memory.LetterRepair
  alias Oneiroi.Kumbukumbu.Memory.Memories
  alias Oneiroi.Kumbukumbu.MemoryStore

  defexport(accept_revision(arg1, arg2, arg3, arg4),
    do: Memories.accept_revision(arg1, arg2, arg3, arg4)
  )

  defexport(add_bookmark(arg1, arg2, arg3), do: Memories.add_bookmark(arg1, arg2, arg3))

  defexport(add_bookmark(arg1, arg2, arg3, arg4),
    do: Memories.add_bookmark(arg1, arg2, arg3, arg4)
  )

  defexport(addresses(arg1), do: Memories.addresses(arg1))

  defexport(answer_record_classification(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.answer_record_classification(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(append_doors(arg1, arg2, arg3), do: Memories.append_doors(arg1, arg2, arg3))

  defexport(apply_tag(arg1, arg2, arg3, arg4, arg5),
    do: Memories.apply_tag(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(approve_tag(arg1, arg2, arg3, arg4), do: Memories.approve_tag(arg1, arg2, arg3, arg4))
  defexport(bookmark(arg1, arg2), do: Memories.bookmark(arg1, arg2))
  defexport(bookmark_identities(arg1, arg2), do: Memories.bookmark_identities(arg1, arg2))
  defexport(bookmarks(arg1), do: Memories.bookmarks(arg1))

  defexport(bookmarks_page(arg1, arg2, arg3, arg4, arg5),
    do: Memories.bookmarks_page(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(change_bookmark_citation(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.change_bookmark_citation(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(splat(arg1, arg2, arg3, arg4), do: Memories.splat(arg1, arg2, arg3, arg4))
  defexport(splat_record_lines(arg1, arg2), do: Memories.splat_record_lines(arg1, arg2))
  defexport(splat_decide(arg1, arg2, arg3), do: Memories.splat_decide(arg1, arg2, arg3))

  defexport(classified_labels(arg1, arg2, arg3), do: Memories.classified_labels(arg1, arg2, arg3))

  defexport(classify_record(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.classify_record(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(clear_undeclared_domains(arg1, arg2),
    do: Memories.clear_undeclared_domains(arg1, arg2)
  )

  defexport(closing_message(arg1), do: Memories.closing_message(arg1))
  defexport(coder_conversation?(arg1, arg2), do: Memories.coder_conversation?(arg1, arg2))

  defexport(recall_index(arg1, arg2, arg3, arg4, arg5),
    do: Memories.recall_index(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(bookmarks_numbered(arg1, arg2), do: Memories.numbered(arg1, arg2))

  defexport(create_tag(arg1, arg2, arg3), do: Memories.create_tag(arg1, arg2, arg3))
  defexport(cutover_record(arg1), do: Memories.cutover_record(arg1))

  defexport(decline_proposal(arg1, arg2, arg3, arg4),
    do: Memories.decline_proposal(arg1, arg2, arg3, arg4)
  )

  defexport(decline_revision(arg1, arg2, arg3, arg4),
    do: Memories.decline_revision(arg1, arg2, arg3, arg4)
  )

  defexport(derive_labels(arg1, arg2, arg3, arg4),
    do: Memories.derive_labels(arg1, arg2, arg3, arg4)
  )

  defexport(derived_labels(arg1, arg2, arg3), do: Memories.derived_labels(arg1, arg2, arg3))
  defexport(domain_pairs(arg1), do: Memories.domain_pairs(arg1))
  defexport(envelopes(arg1), do: Memories.envelopes(arg1))

  defexport(extend_bookmark(arg1, arg2, arg3, arg4),
    do: Memories.extend_bookmark(arg1, arg2, arg3, arg4)
  )

  defexport(face_matches_many(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.face_matches_many(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(feedback_given?(arg1, arg2), do: Memories.feedback_given?(arg1, arg2))
  defexport(feedback_used(arg1, arg2), do: Memories.feedback_used(arg1, arg2))
  defexport(for_witness(arg1, arg2), do: Memories.for_witness(arg1, arg2))
  defexport(from_sibling?(arg1), do: Memories.from_sibling?(arg1))
  defexport(household_sender, do: Memories.household_sender())
  defexport(inbox(arg1, arg2), do: Memories.inbox(arg1, arg2))
  defexport(index(arg1), do: Memories.index(arg1))
  defexport(index(arg1, arg2), do: Memories.index(arg1, arg2))
  defexport(recency_index(arg1, arg2, arg3), do: Memories.recency_index(arg1, arg2, arg3))
  defexport(recall_recency_index(arg1, arg2), do: Memories.recall_recency_index(arg1, arg2))
  defexport(index_footer(arg1), do: Memories.index_footer(arg1))
  defexport(index_now(arg1), do: Memories.index_now(arg1))
  defexport(late?(arg1, arg2), do: Memories.late?(arg1, arg2))
  defexport(late_answers(arg1, arg2), do: Memories.late_answers(arg1, arg2))
  defexport(letter(arg1, arg2), do: Memories.letter(arg1, arg2))
  defexport(letter_envelopes(arg1, arg2), do: Memories.letter_envelopes(arg1, arg2))
  defexport(letter_for(arg1, arg2), do: Memories.letter_for(arg1, arg2))
  defexport(letter_labels(arg1, arg2), do: Memories.letter_labels(arg1, arg2))
  defexport(letter_repair_rebuild(arg1), do: LetterRepair.rebuild(arg1))
  defexport(letter_repair_verify(arg1), do: LetterRepair.verify(arg1))

  defexport(letter_to_session(arg1, arg2, arg3, arg4),
    do: Memories.letter_to_session(arg1, arg2, arg3, arg4)
  )

  defexport(letter_to_session(arg1, arg2, arg3, arg4, arg5),
    do: Memories.letter_to_session(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(letter_turns(arg1, arg2), do: Memories.letter_turns(arg1, arg2))
  defexport(letter_view(arg1, arg2), do: Memories.letter_view(arg1, arg2))
  defexport(letters(arg1), do: Memories.letters(arg1))
  defexport(letters_labels(arg1, arg2), do: Memories.letters_labels(arg1, arg2))
  defexport(letters_numbered(arg1, arg2), do: Memories.letters_numbered(arg1, arg2))

  defexport(letters_recall_query(arg1, arg2, arg3),
    do: MemoryStore.house_letters_recall(arg1, arg2, arg3)
  )

  defexport(locked_sessions(arg1), do: Memories.locked_sessions(arg1))
  defexport(madeleine(arg1, arg2, arg3), do: Memories.madeleine(arg1, arg2, arg3))
  defexport(madeleine(arg1, arg2, arg3, arg4), do: Memories.madeleine(arg1, arg2, arg3, arg4))

  defexport(madeleine(arg1, arg2, arg3, arg4, arg5),
    do: Memories.madeleine(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(madeleine_near(arg1, arg2, arg3), do: Memories.madeleine_near(arg1, arg2, arg3))

  defexport(madeleine_near(arg1, arg2, arg3, arg4),
    do: Memories.madeleine_near(arg1, arg2, arg3, arg4)
  )

  defexport(max_bookmark_number(arg1), do: Memories.max_bookmark_number(arg1))
  defexport(meant_for(arg1), do: Memories.meant_for(arg1))
  defexport(memory_query(arg1, arg2, arg3), do: Memories.memory_query(arg1, arg2, arg3))

  defexport(memory_query(arg1, arg2, arg3, arg4),
    do: Memories.memory_query(arg1, arg2, arg3, arg4)
  )

  defexport(name_of(arg1, arg2), do: Memories.name_of(arg1, arg2))
  defexport(origin(arg1), do: Memories.origin(arg1))
  defexport(output_targets(arg1, arg2, arg3), do: Memories.output_targets(arg1, arg2, arg3))
  defexport(outputs_targets(arg1, arg2), do: Memories.outputs_targets(arg1, arg2))
  defexport(page(arg1, arg2), do: Memories.page(arg1, arg2))
  defexport(page(arg1, arg2, arg3), do: Memories.page(arg1, arg2, arg3))

  defexport(pin_bookmark(arg1, arg2, arg3, arg4),
    do: Memories.pin_bookmark(arg1, arg2, arg3, arg4)
  )

  defexport(pins(arg1, arg2), do: Memories.pins(arg1, arg2))
  defexport(proposals(arg1), do: Memories.proposals(arg1))
  defexport(proposals(arg1, arg2), do: Memories.proposals(arg1, arg2))

  defexport(propose_bookmark(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.propose_bookmark(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(propose_record_classification(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.propose_record_classification(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(propose_tag(arg1, arg2, arg3, arg4), do: Memories.propose_tag(arg1, arg2, arg3, arg4))
  defexport(ranked_index(arg1, arg2, arg3), do: Memories.ranked_index(arg1, arg2, arg3))

  defexport(ranked_index(arg1, arg2, arg3, arg4),
    do: Memories.ranked_index(arg1, arg2, arg3, arg4)
  )

  defexport(ranked_index(arg1, arg2, arg3, arg4, arg5),
    do: Memories.ranked_index(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(ranked_index(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memories.ranked_index(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(read_letters(arg1, arg2, arg3, arg4),
    do: Memories.read_letters(arg1, arg2, arg3, arg4)
  )

  defexport(recategorize_domain(arg1, arg2, arg3, arg4, arg5),
    do: Memories.recategorize_domain(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(record_citations(arg1, arg2, arg3), do: Memories.record_citations(arg1, arg2, arg3))
  defexport(record_proposals(arg1), do: Memories.record_proposals(arg1))
  defexport(reject_tag(arg1, arg2, arg3, arg4), do: Memories.reject_tag(arg1, arg2, arg3, arg4))

  defexport(remove_tagging(arg1, arg2, arg3, arg4, arg5),
    do: Memories.remove_tagging(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(retire_tag(arg1, arg2, arg3), do: Memories.retire_tag(arg1, arg2, arg3))
  defexport(revise(arg1, arg2, arg3), do: Memories.revise(arg1, arg2, arg3))
  defexport(revisions(arg1), do: Memories.revisions(arg1))
  defexport(revisions_of(arg1, arg2, arg3), do: Memories.revisions_of(arg1, arg2, arg3))
  defexport(run_named(arg1), do: Memories.run_named(arg1))
  defexport(said_after(arg1, arg2, arg3), do: Memories.said_after(arg1, arg2, arg3))
  defexport(send_letter(arg1, arg2, arg3, arg4), do: Memories.send_letter(arg1, arg2, arg3, arg4))

  defexport(send_sibling_letter(arg1, arg2, arg3, arg4, arg5),
    do: Memories.send_sibling_letter(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(sent_by?(arg1, arg2), do: Memories.sent_by?(arg1, arg2))
  defexport(sent_to_sibling?(arg1), do: Memories.sent_to_sibling?(arg1))
  defexport(shown(arg1, arg2), do: Memories.shown(arg1, arg2))

  defexport(tag_points_of(arg1, arg2, arg3, arg4),
    do: Memories.tag_points_of(arg1, arg2, arg3, arg4)
  )

  defexport(tagged(arg1, arg2), do: Memories.tagged(arg1, arg2))
  defexport(taggings(arg1, arg2, arg3), do: Memories.taggings(arg1, arg2, arg3))
  defexport(tags(arg1), do: Memories.tags(arg1))
  defexport(threads_sender, do: Memories.threads_sender())

  defexport(timeline_bookmarks(arg1, arg2, arg3),
    do: Memories.timeline_bookmarks(arg1, arg2, arg3)
  )

  defexport(tool_call_counts(arg1, arg2, arg3, arg4),
    do: Memories.tool_call_counts(arg1, arg2, arg3, arg4)
  )

  defexport(tool_calls_after(arg1, arg2, arg3, arg4),
    do: Memories.tool_calls_after(arg1, arg2, arg3, arg4)
  )

  defexport(tool_rows(arg1, arg2, arg3), do: Memories.tool_rows(arg1, arg2, arg3))
  defexport(turn_learning(arg1, arg2, arg3), do: Memories.turn_learning(arg1, arg2, arg3))
  defexport(turn_messages(arg1, arg2), do: Memories.turn_messages(arg1, arg2))
  defexport(unpin_bookmark(arg1, arg2, arg3), do: Memories.unpin_bookmark(arg1, arg2, arg3))
  defexport(unread_by_addressee?(arg1), do: Memories.unread_by_addressee?(arg1))
  defexport(waiting_answers(arg1, arg2), do: Memories.waiting_answers(arg1, arg2))

  defexport(weigh_bookmark(arg1, arg2, arg3, arg4, arg5),
    do: Memories.weigh_bookmark(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(with_derived(arg1, arg2, arg3, arg4),
    do: Memories.with_derived(arg1, arg2, arg3, arg4)
  )

  defexport(with_domains(arg1), do: Memories.with_domains(arg1))
  defexport(pinned_numbers(arg1), do: Memories.pinned_numbers(arg1))
  defexport(witness_bookmark(arg1, arg2), do: Memories.witness_bookmark(arg1, arg2))
  defexport(witness_bookmarks(arg1), do: Memories.witness_bookmarks(arg1))

  defexport(witness_bookmarks_page(arg1, arg2, arg3, arg4, arg5),
    do: Memories.witness_bookmarks_page(arg1, arg2, arg3, arg4, arg5)
  )

  # A system registry (apsu#93): its projector, gathered by
  # `Oneiroi.Kumbukumbu`.
  @doc false
  def children, do: [Oneiroi.Kumbukumbu.Memory.Projectors.Memory]

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_splat_failed,
       "a read of the splat's spread raised or exited: the anchors stood and the room said the spread failed (kumbukumbu/retrieval#11)",
       remedy: "nothing to do in the turn; the next turn's splat reads again"},
      {:kumbukumbu_no_such_turn, "no captured turn in the session has that ref",
       remedy: "anchor on a captured turn, or pass anchor_at for one still in flight"},
      {:kumbukumbu_not_the_witness, "the tag set is the witness's to decide (spec §6.3)",
       remedy: "propose the tag; the witness approves or rejects it"},
      {:kumbukumbu_no_learning,
       "no learning is recorded for that turn: it gave no feedback and its outputs cited nothing, or the refold that records it has not been started (kumbukumbu#161, #162)",
       remedy:
         "read the turn ref off the transcript; once the refold runs, every turn since the first event is recorded"},
      {:kumbukumbu_no_such_record, "she has no record of that kind with that id (kumbukumbu#135)",
       remedy: "read the id off the record: a journal row as <day>/<n>, a letter by its number"},
      {:kumbukumbu_domain_declared,
       "only a domain the agreement does not declare is recategorized whole (kumbukumbu#110): a declared one moves by agreement",
       remedy:
         "name a domain memory (action: \"domain_review\") lists as undeclared; to move one turn of a declared domain, tag that turn"},
      {:kumbukumbu_letter_unaddressed,
       "no conversation answers to that name, so the letter would never be read",
       remedy:
         "address it by a name from the list: house, Free time, the Oneiroi chat, or a conversation's name exactly as the list gives it"},
      {:kumbukumbu_letter_step_missing,
       "a letter to coder cites no step: it goes to the conversation a step is bound to (kumbukumbu#169), and without a step no conversation would ever read it, so no letter was sent",
       remedy:
         "name the step it is about, <task>.<act> (\"123.8\"), or address it to a conversation by its name"},
      {:kumbukumbu_letter_run_ended,
       "the work run it is addressed to has ended, and a letter from this chat to an ended run would come back to this chat unread, so no letter was sent (kumbukumbu#145)",
       remedy:
         "reach the task from here with queue (action: \"task_note\") (a note on its page and thread) or queue (action: \"question\") (a question on one of its steps), or send the letter once a run of the task is live"},
      {:kumbukumbu_letter_not_from_sibling,
       "the letter you answer did not come from the resident you are writing to",
       remedy:
         "answer a letter by the number it has in your letters, from the resident it came from; or send without in_reply_to"},
      {:kumbukumbu_letters_unread,
       "her memory stream, or the log past the letters projection, could not be read, so her letters were neither verified nor rebuilt; nothing was written (kumbukumbu#130)",
       remedy: "the platform's; read the cause on the log line and run it again"},
      {:kumbukumbu_not_the_resident, "bookmarks are the resident's words (spec §6.3)",
       remedy: "a witness proposes a bookmark and the resident writes or accepts it"},
      {:kumbukumbu_citation_control_refused,
       "the citation control could not change that occurrence",
       remedy: "in your own bookmark, name an eligible occurrence or its target and give a note"},
      {:kumbukumbu_domain_undeclared,
       "that domain is not declared in the agreement in force: a domain is named only once the dyad has declared it with its policy (kumbukumbu#90, agathos-daimon#57)",
       remedy:
         "name one of the declared domains, or none for the common room; a new domain is declared in the agreement first"},
      {:kumbukumbu_target_invalid,
       "a tagging targets a row of a taggable kind that exists (kumbukumbu#127): a bookmark, a conversation, a turn, a position, a prediction, a date, a figure, a document, a journal day or row, a habit or a seed",
       remedy:
         "bookmark, position, prediction, date, habit or seed by number, conversation by session key, turn by ref, figure by key, document by path, journal by <day> or <day>/<n>"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:citation_lines, "KUMBUKUMBU_CITATION_LINES",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the line cap for default context's citation arrivals (kumbukumbu#181); an initial guess"},
      {:citation_tokens, "KUMBUKUMBU_CITATION_TOKENS",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "the token allowance for default context's citation arrivals (kumbukumbu#181); an initial guess"},
      {:citation_per_source, "KUMBUKUMBU_CITATION_PER_SOURCE",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many new citation arrivals one source can place (kumbukumbu#181); an initial guess"},
      {:index_seeds, "KUMBUKUMBU_INDEX_SEEDS",
       cast: :integer,
       default: "5",
       tag: :bound,
       usage:
         "how many of the nearest are the turn's seed, what it is about: the edges read from them and learned from them; a guess"},
      {:report_face_similarity, "KUMBUKUMBU_REPORT_FACE_SIMILARITY",
       cast: &__MODULE__.cast_similarity/1,
       tag: :bound,
       required: false,
       usage:
         "minimum cosine similarity for a bookmark face, set by the witness. Unset disables all faces."},
      {:index_min_similarity_percent, "KUMBUKUMBU_INDEX_MIN_SIMILARITY_PERCENT",
       cast: :integer,
       default: "0",
       tag: :bound,
       usage:
         "the reject line, as a percent of cosine similarity plus edges; 0 until the first week's scores are read (each rejected one's score is recorded with its reason), then set from them"},
      {:page_bookmarks, "KUMBUKUMBU_PAGE_BOOKMARKS",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many bookmarks one bookmark_list page holds (kumbukumbu#39); a guess at a page the brain reads whole, never measured"},
      {:tree, "KUMBUKUMBU_TREE",
       cast: &__MODULE__.cast_tree/1,
       default: "ethos",
       usage:
         "which tree port implementation names the tree nodes citing a moment (`Oneiroi.Kumbukumbu.Memory.Tree`): ethos, the character layer, in every build so far"},
      {:work_runs, "KUMBUKUMBU_WORK_RUNS",
       cast: &__MODULE__.cast_work_runs/1,
       default: "sunna",
       usage:
         "which work runs port implementation names a resident's live work runs, so a letter to a run's title reaches its key and one to an ended run her chat (`Oneiroi.Kumbukumbu.Letters.WorkRuns`, kumbukumbu#136, #138): sunna, the schedule, in every build so far"},
      {:event_notice_days, "KUMBUKUMBU_EVENT_NOTICE_DAYS",
       cast: :integer,
       default: "7",
       tag: :bound,
       usage:
         "how many days ahead her context's come-round notice names a one-off event (kumbukumbu/memory#20); a reading of how far ahead is worth a line, never measured"},
      {:noun_growth_days, "KUMBUKUMBU_NOUN_GROWTH_DAYS",
       cast: :integer,
       required: false,
       tag: :bound,
       usage: "distinct observed days before offering to grow a placeholder (kumbukumbu#204)"},
      {:noun_placeholder_lines, "KUMBUKUMBU_NOUN_PLACEHOLDER_LINES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage: "dated observations beyond first seen in a placeholder (kumbukumbu#204)"},
      {:records, "KUMBUKUMBU_RECORDS",
       cast: &__MODULE__.cast_records/1,
       default: "seshat",
       usage:
         "which records port implementation says whether a row a tag or a revision targets exists, for the taggable kinds memory does not own, and checks a bookmark's or a letter's citations at write (`Oneiroi.Kumbukumbu.Memory.Records`, kumbukumbu#127, seshat#148): seshat, the library, in every build so far"}
    ]
  end

  @doc false
  def cast_similarity(value) do
    case Float.parse(value) do
      {n, ""} when n >= -1 and n <= 1 -> {:ok, n}
      # oneiroi:allow error_site: a configuration cast returns the reason at boot
      _ -> {:error, "expected a cosine similarity between -1 and 1"}
    end
  end

  @doc false
  # As the tree's: the module as an atom, since the library reads memory.
  def cast_records("seshat"), do: {:ok, :"Elixir.Oneiroi.Seshat"}

  # oneiroi:allow error_site: a config cast's contract is {:error, report_line}, printed at boot (Oneiroi.Config)
  def cast_records(other), do: {:error, "is #{inspect(other)}, expected \"seshat\""}

  @doc false
  def cast_tree("ethos"), do: {:ok, :"Elixir.Oneiroi.Ethos"}

  # oneiroi:allow error_site: a config cast's contract is {:error, report_line}, printed at boot (Oneiroi.Config)
  def cast_tree(other), do: {:error, "is #{inspect(other)}, expected \"ethos\""}

  @doc false
  # As the records': the module as an atom, since the schedule reads memory.
  def cast_work_runs("sunna"), do: {:ok, :"Elixir.Oneiroi.Sunna"}

  # oneiroi:allow error_site: a config cast's contract is {:error, report_line}, printed at boot (Oneiroi.Config)
  def cast_work_runs(other), do: {:error, "is #{inspect(other)}, expected \"sunna\""}
end
