defmodule Oneiroi.Brain.Tools.Verbs.Mapping do
  @moduledoc """
  brain/tools#7's mapping: data, one entry per call shape of a handler,
  names only. Each entry names the handler (its key), the verb tool that
  reaches it, what selects it (an address form, a kind, a value of a
  selecting field, a field given or left out), and where each of the
  handler's fields comes from: an address's part, a renamed field, a
  fixed value, or the same name carried. It never says what is
  required: the handler's own spec does (`Oneiroi.Brain.Toolkit.Spec`).

  - `at:` the target's address forms (`Oneiroi.Brain.Tools.Verbs.Address`)
    and, for each, the handler fields its parts fill: a part's name, or
    `{:value, v}`, or `{:task_of, part}` (the task of a step or
    question), or `{:join, [parts]}` (parts joined by `/`).
  - `kind:` the value of `kind` that selects it, where the tool has no
    address.
  - `match:` selecting values, consumed (`close` with `outcome: "kept"`).
  - `given:` / `absent:` a field whose presence selects it.
  - `rename:` new name to the handler's.
  - `addr:` an address-valued field (`about`, `replaces`, `into`,
    `item`) and the handler fields its forms fill.
  - `fixed:` handler fields with a fixed value.
  - `shape:` a named transformation a table row needs (`:domains`,
    `:domain_list`, `:feedback`, `:ballot`, `:writing_slug`, `:record`,
    `:report_subject`).
  """

  @house_forms [:house_path, :citation_house]

  # The forms of brain/tools#4's two-field table, per target.
  @attach_citation [
    letter: %{"kind" => {:value, "letter"}, "id" => "n"},
    journal_row: %{"kind" => {:value, "journal"}, "id" => {:join, ["day", "n"]}},
    scene: %{"kind" => {:value, "scene"}, "id" => {:join, ["day", "n"]}},
    transcript_turn: %{"kind" => {:value, "transcript"}, "id" => {:join, ["session", "turn"]}},
    bookmark: %{"kind" => {:value, "bookmark"}, "id" => "n"}
  ]

  @attach_tag [
    journal_row: %{"target_kind" => {:value, "journal"}, "target_id" => {:join, ["day", "n"]}},
    journal_day: %{"target_kind" => {:value, "journal"}, "target_id" => "day"},
    transcript_turn: %{"target_kind" => {:value, "turn"}, "target_id" => "turn"},
    transcript: %{"target_kind" => {:value, "conversation"}, "target_id" => "session"},
    turn: %{"target_kind" => {:value, "turn"}, "target_id" => "ref"},
    bookmark: %{"target_kind" => {:value, "bookmark"}, "target_id" => "n"},
    position: %{"target_kind" => {:value, "position"}, "target_id" => "n"},
    prediction: %{"target_kind" => {:value, "prediction"}, "target_id" => "n"},
    date: %{"target_kind" => {:value, "date"}, "target_id" => "n"},
    figure: %{"target_kind" => {:value, "figure"}, "target_id" => "key"},
    habit: %{"target_kind" => {:value, "habit"}, "target_id" => "n"},
    seed: %{"target_kind" => {:value, "seed"}, "target_id" => "n"},
    library: %{"target_kind" => {:value, "document"}, "target_id" => "path"}
  ]

  @record_forms [
    letter: %{"kind" => {:value, "letter"}, "id" => "n"},
    self_letter: %{"kind" => {:value, "self_letter"}, "id" => "n"},
    journal_row: %{"kind" => {:value, "journal"}, "id" => {:join, ["day", "n"]}}
  ]

  @intention_about [
    seed: %{"target_kind" => {:value, "seed"}, "target" => "n"},
    habit: %{"target_kind" => {:value, "habit"}, "target" => "n"},
    soul: %{"target_kind" => {:value, "soul"}, "target" => "n"},
    position: %{"target_kind" => {:value, "position"}, "target" => "n"}
  ]

  # A correction is about any record a revision takes: the taggable
  # kinds, as a tag's target names them.
  @correction_about @attach_tag

  @task [task: %{"task" => "n"}]
  @step [step: %{"task" => {:task_of, "step"}, "act" => "step"}]
  @question [
    question: %{"task" => {:task_of, "question"}, "question" => "question"},
    question_alias: %{"task" => {:task_of, "alias"}, "question" => "alias"}
  ]
  @mark [mark: %{"task" => "n"}]
  @batch [batch: %{"batch" => "n"}]
  @house_thread [house_path: %{"thread" => "path"}]
  @house_reply [
    reply: %{"thread" => "thread", "in_reply_to" => "post"},
    house_path: %{"thread" => "path"}
  ]
  @library [library: %{"path" => "path"}]
  @transcript_turn_tag [
    transcript_turn: %{"session" => "session", "turn" => "turn"},
    turn: %{"turn" => "ref"},
    turn_this: %{}
  ]

  @entries [
    # book
    {"book_list", "list", kind: "books"},
    {"book_read", "read",
     at: [
       book_contents: %{"slug" => "slug", "contents" => {:value, true}},
       book_unit: %{"slug" => "slug", "unit" => "unit"},
       book: %{"slug" => "slug"}
     ],
     rename: %{"offset" => "from"}},
    {"book_unread", "mark_unread", at: [book_unit: %{"slug" => "slug", "unit" => "unit"}]},
    # bookmark
    {"bookmark_accept", "accept",
     at: [proposed_bookmark: %{"ref" => "ref"}], rename: %{"title" => "line", "text" => "summary"}},
    {"bookmark_add", "create",
     kind: "bookmark", rename: %{"title" => "line", "text" => "summary"}},
    {"citation_restore", "restore",
     at: [bookmark: %{"source" => "n"}], rename: %{"citation" => "target"}},
    {"citation_revoke", "withdraw",
     at: [bookmark: %{"source" => "n"}], rename: %{"citation" => "target"}},
    {"bookmark_decline", "decline", at: [proposed_bookmark: %{"ref" => "ref"}]},
    {"bookmark_extend", "extend", at: [bookmark: %{"number" => "n"}]},
    {"bookmark_list", "list",
     kind: "bookmarks",
     rename: %{"query" => "text", "pins_only" => "pinned", "since" => "from", "until" => "to"}},
    {"bookmark_open", "read", at: [bookmark: %{"number" => "n"}]},
    {"bookmark_weigh", "weigh", at: [bookmark: %{"number" => "n"}]},
    # commitment
    {"commitment_keep", "close",
     at: [commitment: %{"number" => "n"}], match: %{"outcome" => "kept"}},
    {"commitment_list", "list", kind: "commitments"},
    {"commitment_make", "create", kind: "commitment"},
    {"commitment_release", "close",
     at: [commitment: %{"number" => "n"}], match: %{"outcome" => "released"}},
    # contract
    {"contract_agree", "accept", at: [contract: %{"version" => "n"}]},
    {"custody_answer", "answer_custody", []},
    {"custody_receipts", "list", kind: "custody"},
    {"custody_revoke", "withdraw", at: [custody: %{"buffer_id" => "buffer"}]},
    {"contract_decline", "decline", at: [contract: %{"version" => "n"}]},
    {"contract_propose", "propose_contract", rename: %{"domain_policies" => "domains"}},
    {"contract_renew", "renew_contract", at: [contract: %{"version" => "n"}]},
    {"contract_safe", "safe", []},
    # correspondence
    {"correspondent_block", "block", []},
    {"correspondent_unblock", "unblock", []},
    {"correspondence_list", "list", kind: "messages"},
    {"correspondence_read", "read",
     at: [message: %{"number" => "n"}, mail_thread: %{"thread" => "name"}],
     rename: %{"offset" => "from"}},
    {"reply_draft", "reply",
     at: [message: %{"in_reply_to" => "n"}],
     addr: %{"replaces" => [draft: %{"supersedes" => "n"}]}},
    {"reply_draft", "draft_message", addr: %{"replaces" => [draft: %{"supersedes" => "n"}]}},
    {"reply_list", "list", kind: "drafts"},
    # digest
    {"digest_ask", "fetch", at: [digest: %{}]},
    {"digest_list", "list", kind: "digests"},
    # document
    {"document_adopt", "adopt", at: @library},
    {"document_archive", "archive", at: @library, rename: %{"note" => "why"}},
    {"document_classify", "classify", at: @library, shape: {:domains, "domain", "whose"}},
    {"document_edit", "edit", at: @library},
    {"document_move", "rename",
     at: [library: %{"from" => "path"}], rename: %{"new_path" => "to"}},
    {"document_publish", "publish", at: @library},
    {"document_published", "list", kind: "published", rename: %{"offset" => "from"}},
    {"document_unpublish", "withdraw", at: @library},
    {"document_remove", "remove", at: @library},
    {"document_write", "write",
     at: @library, rename: %{"copy_from" => "from", "text" => "content"}},
    # habit
    {"habit_cite", "cite", at: [habit: %{"number" => "n"}], rename: %{"moment" => "turn"}},
    {"habit_define", "define_habit", rename: %{"aim" => "stance", "seed" => "seed_number"}},
    {"habit_list", "list", kind: "habits"},
    {"habit_revise", "revise_habit",
     at: [habit: %{"number" => "n"}], rename: %{"aim" => "stance"}},
    # household
    # A house unit is classified at its current revision's exact citation;
    # a plain house path is refused by the handler, so no such form.
    {"household_edit", "classify",
     at: [citation_house: %{"path" => "citation"}], rename: %{"note" => "reason"}},
    {"household_edit", "write",
     at: [house_path: %{"path" => "path"}, citation_house: %{"path" => "citation"}],
     rename: %{"copy_from" => "from", "text" => "content", "domains_note" => "reason"}},
    {"turn_end", "pass", at: [house_sheet: %{}]},
    {"household_mute", "mute", at: @house_thread},
    # No target: the whole house (brain/tools#3's table).
    {"household_mute", "mute", []},
    {"household_opt_in", "join", at: @house_thread},
    {"household_opt_out", "leave", at: @house_thread},
    {"household_post", "post",
     absent: ["bundle", "term_days", "ballot_note"],
     addr: %{"about" => [house_path: %{"doc" => "path"}, citation_house: %{"doc" => "citation"}]},
     rename: %{"copy_from" => "from", "text" => "content", "domains_note" => "reason"}},
    {"household_post", "open_ballot",
     shape: :ballot,
     rename: %{"copy_from" => "from", "text" => "content", "domains_note" => "reason"}},
    {"household_profile", "set_profile", []},
    {"household_promote", "promote",
     at: @library,
     addr: %{"step" => [step: %{"task" => {:task_of, "step"}, "act" => "step"}]},
     rename: %{"domains_note" => "reason"}},
    {"household_react", "react",
     at: [reply: %{"thread" => "thread", "post" => "post"}], rename: %{"emoji" => "glyph"}},
    {"household_list", "list", kind: "house", rename: %{"offset" => "from"}},
    {"household_read", "read",
     at: [house_path: %{"path" => "path"}, citation_house: %{"path" => "citation"}],
     rename: %{"after" => "since", "offset" => "from"}},
    {"household_read", "read",
     at: [changes: %{"changes" => "id"}],
     rename: %{"within" => "path", "after" => "since", "offset" => "from"}},
    {"household_register", "join", at: [house_sheet: %{}]},
    {"household_reply", "reply",
     at: @house_reply,
     absent: ["outcome", "kept"],
     rename: %{"text" => "content", "domains_note" => "reason"}},
    {"household_reply", "vote",
     at: @house_reply,
     rename: %{"outcome" => "vote", "text" => "content", "domains_note" => "reason"}},
    {"household_reply", "reply_kept",
     at: @house_reply, rename: %{"outcome" => "vote", "text" => "content"}},
    {"household_search", "search", kind: "house", rename: %{"query" => "q"}},
    {"household_sign", "accept", at: [house_contract: %{}]},
    {"household_skip", "pass", at: @house_thread},
    {"household_turns", "list", kind: "house-turns"},
    {"household_unpromote", "withdraw", at: [house_path: %{"path" => "path"}]},
    {"household_watch", "watch", at: @house_thread},
    # intention
    {"intention_close", "close",
     at: [intention: %{"number" => "n"}], rename: %{"outcome" => "as"}},
    {"intention_list", "list", kind: "intentions"},
    {"intention_record", "create", kind: "intention", addr: %{"about" => @intention_about}},
    # journal
    {"journal_add", "create", kind: "journal", rename: %{"type" => "kind"}},
    {"journal_done", "close",
     at: [journal_row: %{"day" => "day", "number" => "n"}, journal_today: %{"number" => "n"}],
     match: %{"outcome" => "done"}},
    {"journal_read", "read", at: [journal_day: %{"day" => "day"}]},
    # judgement
    {"dispute_check", "ask",
     kind: "dispute",
     rename: %{"text" => "claim"},
     addr: %{"about" => [position: %{"position_number" => "n"}]}},
    {"dispute_settle", "close", at: [dispute: %{"ref" => "ref"}]},
    {"figure_increment", "increment", at: [figure: %{"key" => "key"}]},
    {"figure_list", "list", kind: "figures"},
    {"position_list", "list", kind: "positions"},
    {"position_replace", "create",
     kind: "position",
     given: ["replaces"],
     rename: %{"text" => "statement"},
     addr: %{"replaces" => [position: %{"number" => "n"}]}},
    {"position_take", "create",
     kind: "position", absent: ["replaces"], rename: %{"text" => "statement"}},
    {"prediction_list", "list", kind: "predictions"},
    {"prediction_log", "create", kind: "prediction", rename: %{"text" => "statement"}},
    # kind
    {"kind_define", "define_kind",
     rename: %{"name" => "kind", "title" => "label", "text" => "ask", "can_cite" => "cites"}},
    {"kind_gate", "propose", kind: "gate", rename: %{"name" => "kind"}},
    {"kind_gate_answer", "accept", at: [gate: %{"number" => "n"}], fixed: %{"agree" => true}},
    {"kind_gate_answer", "decline", at: [gate: %{"number" => "n"}], fixed: %{"agree" => false}},
    {"kind_list", "list", kind: "kinds"},
    # letter
    {"mail_forward", "forward", []},
    {"letter_inbox", "read", at: [inbox: %{}]},
    {"letter_list", "list", kind: "letters"},
    {"letter_list", "read", at: [letter: %{"number" => "n"}]},
    {"notify_witness", "notify", []},
    {"letter_rest", "pass", at: [letter: %{"in_reply_to" => "n"}]},
    {"self_letter_list", "list", kind: "self-letters"},
    {"self_letter_write", "create", kind: "self_letter"},
    {"letter_send", "reply",
     at: [letter: %{"in_reply_to" => "n"}], addr: %{"about" => [step: %{"step" => "step"}]}},
    {"letter_send", "send", addr: %{"about" => [step: %{"step" => "step"}]}},
    # library
    {"library_cited_by", "list", kind: "citers", rename: %{"about" => "target"}},
    {"library_read", "read",
     at: [library: %{"path" => "path"}, citation_own: %{"path" => "citation"}],
     rename: %{"offset" => "from"}},
    {"library_search", "search", kind: "library", rename: %{"query" => "q"}},
    {"document_unadopted", "list", kind: "unadopted"},
    # memory
    {"citation_attach", "attach",
     at: @attach_citation, rename: %{"item" => "citation"}, item: :citation},
    {"citation_migration_answer", "accept",
     at: [citation_migration: %{}], fixed: %{"consent" => "yes"}},
    {"citation_migration_answer", "decline",
     at: [citation_migration: %{}], fixed: %{"consent" => "no"}},
    {"classification_answer", "accept",
     at: [classification: %{"record" => "record"}], shape: :record, fixed: %{"accept" => true}},
    {"classification_answer", "decline",
     at: [classification: %{"record" => "record"}], shape: :record, fixed: %{"accept" => false}},
    {"classification_list", "list", kind: "classifications"},
    {"disclosure_review", "ask", kind: "disclosure"},
    {"domain_recategorize", "classify",
     at: [
       domain: %{"from" => "slug"},
       domain_witness: %{"from" => "slug", "from_whose" => {:value, "witness"}},
       domain_mine: %{"from" => "slug", "from_whose" => {:value, "mine"}}
     ],
     shape: {:domains, "to", "whose"}},
    {"domain_review", "list", kind: "domain-review", rename: %{"offset" => "from"}},
    {"domain_tag", "classify", at: @transcript_turn_tag, shape: {:domains, "domain", "whose"}},
    {"memory_feedback", "feedback", shape: :feedback},
    {"keepsake_list", "list", kind: "keepsakes"},
    {"keepsake_note", "create",
     kind: "keepsake_note", rename: %{"about" => "name", "text" => "why"}},
    {"keepsake_register", "make_keepsake", at: [library: %{"name" => "path"}]},
    {"record_classify", "classify", at: @record_forms, shape: {:domains, "domain", "whose"}},
    {"memory_report", "report_memory", shape: :report_subject, rename: %{"cause" => "reason"}},
    {"memory_report_answer", "accept",
     at: [correction: %{"number" => "n"}], fixed: %{"accept" => true}},
    {"memory_report_answer", "decline",
     at: [correction: %{"number" => "n"}], fixed: %{"accept" => false}},
    {"memory_report_effect", "activate_filing",
     at: [filing: %{"number" => "n"}], fixed: %{"move" => "activate"}},
    {"memory_report_effect", "withdraw",
     at: [filing: %{"number" => "n"}], fixed: %{"move" => "withdraw"}},
    {"memory_report_effect", "restore",
     at: [filing: %{"number" => "n"}], fixed: %{"move" => "restore"}},
    {"memory_report_found", "report_found", at: [filing: %{"number" => "n"}]},
    {"memory_report_list", "list", kind: "filings"},
    {"memory_report_list", "read",
     at: [filing: %{"number" => "n"}, notice: %{"notice" => "notice"}]},
    {"tag_apply", "attach",
     at: @attach_tag, addr: %{"item" => [tag: %{"slug" => "slug"}]}, item: :tag},
    {"tag_list", "list", kind: "tags"},
    {"tag_propose", "propose", kind: "tag", rename: %{"name" => "slug"}},
    {"memory_traverse", "traverse", rename: %{"offset" => "from"}},
    {"memory_splat", "splat", []},
    {"memory_splat_default", "set_splat_default", []},
    {"memory_use", "list_memory_use", rename: %{"about" => "target", "offset" => "from"}},
    {"memory_use", "read", at: [memory_use: %{"turn" => "turn"}], rename: %{"offset" => "from"}},
    # noun
    {"noun_read", "read", at: [noun: %{"noun" => {:join, ["part", "id"]}}]},
    {"noun_record", "record_noun",
     rename: %{"replaces" => "supersedes", "with" => "other", "partner" => "with"}},
    {"noun_search", "search",
     kind: "nouns", rename: %{"query" => "q", "since" => "from", "until" => "to"}},
    # oracle
    {"oracle_ask", "ask_oracle", []},
    {"oracle_list", "list_oracle", rename: %{"query" => "q"}},
    # platform
    {"approval_request", "ask", kind: "approval", rename: %{"text" => "act", "note" => "why"}},
    {"ask_list", "list", kind: "asks"},
    {"budget_read", "read", at: [budget: %{}]},
    {"delivery_redo", "redo", rename: %{"text" => "ask"}},
    {"platform_health", "read", at: [health: %{}]},
    {"platform_report", "create",
     kind: "platform_report", rename: %{"type" => "kind", "text" => "body"}},
    {"report_file", "report_witness", []},
    {"platform_report_list", "list", kind: "platform-reports"},
    {"theme_propose", "propose_theme",
     rename: %{"resident_color" => "resident", "witness_color" => "witness"}},
    {"tool_request", "ask", kind: "tool", rename: %{"text" => "tool", "note" => "why"}},
    {"platform_tool_use", "list_tool_use", rename: %{"offset" => "from"}},
    {"triage_convert", "convert_triage", []},
    {"triage_list", "list_triage", rename: %{"offset" => "from"}},
    {"triage_move", "move_triage", []},
    # plugin
    {"plugin_answer", "accept",
     at: [plugin_proposal: %{"number" => "n"}], fixed: %{"agree" => true}},
    {"plugin_answer", "decline",
     at: [plugin_proposal: %{"number" => "n"}], fixed: %{"agree" => false}},
    {"plugin_list", "list", kind: "plugins"},
    {"plugin_off", "turn_off", at: [plugin: %{"key" => "key"}]},
    {"plugin_propose", "propose",
     kind: "plugin", rename: %{"name" => "key", "operation" => "change"}},
    # presence
    {"presence_read", "read", at: [presence_item: %{"item" => "item"}]},
    {"presence_stage", "stage_presence",
     rename: %{"replaces" => "supersedes"},
     addr: %{"target" => [presence_item: %{"item" => "item"}]}},
    # queue
    {"queue_labels", "list", kind: "labels"},
    {"queue_task_labels", "label_task", at: @task},
    {"queue_mark", "create",
     kind: "mark",
     rename: %{"text" => "question", "to" => "answerer"},
     addr: %{"about" => [task: %{"task" => "n"}]}},
    {"queue_mark_concern", "reply", at: @mark, rename: %{"text" => "concern"}},
    {"queue_mark_answer", "answer_mark",
     at: @mark, rename: %{"outcome" => "answer", "new_outcome" => "outcome"}},
    {"queue_mark_refer", "refer_mark", at: @mark, rename: %{"new_outcome" => "outcome"}},
    {"queue_mark_withdraw", "withdraw", at: @mark, rename: %{"note" => "reason"}},
    {"queue_batch", "read", at: @batch},
    {"queue_batch_preview", "preview_batch", rename: %{"offset" => "from"}},
    {"queue_backlog", "list", kind: "backlog"},
    # The batch writes, a resident's on the house queue too (sunna/backlog#5, #8).
    {"queue_batch_make", "make_batch", []},
    {"queue_batch_edit", "edit_batch", at: @batch},
    {"queue_batch_open", "open_batch", at: @batch},
    {"queue_batch_close", "close_batch", at: @batch},
    {"queue_batch_delete", "delete_batch", at: @batch},
    # Residents' triage of the backlog (sunna/queue#16 to #20, sunna/backlog#5 to #9).
    {"queue_task_priority", "set_priority", at: @task},
    {"queue_task_list", "list_tasks", []},
    {"queue_batch_place", "place_tasks", at: @batch},
    {"queue_batch_unplace", "unplace_tasks", []},
    # The entry moved is its address; top or bottom is position, as a new
    # batch's is, since to names a person (brain/tools#3's shared fields).
    {"queue_backlog_move", "move_entry",
     at: [batch: %{"batch" => "n"}, task: %{"task" => "n"}], rename: %{"position" => "to"}},
    {"queue_bulk", "change_tasks", []},
    {"queue_restore", "restore", at: @task},
    {"queue_task_reset", "reset_task", at: @task, rename: %{"note" => "reason"}},
    {"queue_answer", "answer", at: @question, rename: %{"text" => "answer"}},
    {"queue_archive", "archive", at: @task},
    {"queue_decide", "decide", at: @step},
    {"queue_drop", "close", at: @task, match: %{"outcome" => "dropped"}},
    {"queue_fill_slot", "fill_slot", at: @task, rename: %{"item" => "artifact"}},
    # The gate act (sunna/queue#29, brain/queue#3): authority, so a tool of its own.
    # On a task, or on a template by its name (steps then named by position).
    {"queue_gate", "change_gate",
     at: [task: %{"task" => "n"}, template: %{"template" => "name"}]},
    {"queue_list", "list", kind: "queue"},
    # A route names the question it passes on (sunna#178); any other move
    # on a question is the handler's to refuse.
    {"queue_move", "move_step",
     at: [
       step: %{"task" => {:task_of, "step"}, "act" => "step"},
       question: %{"task" => {:task_of, "question"}, "act" => "question"}
     ],
     rename: %{"to" => "assignee"}},
    {"queue_project_open", "open_project", rename: %{"name" => "slug", "title" => "name"}},
    {"queue_question", "ask_decision",
     at: [step: %{"task" => {:task_of, "step"}, "asks" => "step"}],
     rename: %{
       "to" => "answerer",
       "text" => "decision",
       "about" => "subject",
       "replaces" => "supersedes"
     }},
    {"queue_question_withdraw", "withdraw", at: @question},
    {"queue_task", "read", at: @task},
    {"queue_task_document", "attach",
     at: @task, rename: %{"item" => "citation"}, item: :document, fixed: %{"detach" => false}},
    {"queue_task_document", "detach",
     at: @task, rename: %{"item" => "citation"}, fixed: %{"detach" => true}},
    {"queue_task_edit", "edit_task", at: @task},
    {"queue_task_note", "create",
     kind: "task_note", rename: %{"text" => "note"}, addr: %{"about" => @task}},
    {"queue_task_open", "open_task", []},
    {"queue_triage", "list", kind: "triage"},
    {"queue_triage_accept", "accept_filing", []},
    {"queue_triage_drop", "drop_filing", at: @task},
    {"queue_triage_fold", "fold_filing", at: @task},
    {"queue_task_wait", "set_wait", at: @task, given: ["clear"]},
    {"queue_task_wait", "set_wait", at: @task, absent: ["clear"], rename: %{"note" => "reason"}},
    {"queue_template_define", "define_template", rename: %{"starter" => "from"}},
    {"queue_templates", "list", kind: "templates"},
    {"activity_plugin_list", "list", kind: "activity-plugins"},
    # research
    {"research_ask", "ask",
     kind: "research", rename: %{"text" => "question", "sources" => "urls"}},
    {"research_list", "list", kind: "research"},
    # rounds
    {"rounds_extend", "extend", at: [turn_this: %{}], rename: %{"rounds" => "to"}},
    {"round_list", "list", kind: "rounds"},
    # scene
    {"scene_write", "write_scene", rename: %{"text" => "summary", "voice" => "register"}},
    # schedule
    {"free_time_list", "list", kind: "free-time"},
    {"free_time_once", "add_free_time", []},
    {"free_time_plan", "write", at: [free_time_plan: %{}]},
    {"free_time_set", "set_free_time", []},
    {"message_times", "list", kind: "message-times"},
    {"wake_log_read", "list", kind: "wake-log"},
    {"work_list", "read", at: [work_line: %{}]},
    # Her yes to her witness reading her work sessions (sunna/work#3): a
    # standing offer she accepts, as she agrees to a contract.
    {"work_consent", "accept", at: [work_reads: %{}]},
    # One earlier work session shared with him: consent, so a tool of its
    # own (brain/tools#17); publish is the house's, never his.
    {"work_session_share", "share_session", at: [transcript: %{"session_key" => "session"}]},
    # noun-family seeds
    {"seed_cite", "cite", at: [seed: %{"number" => "n"}], rename: %{"moment" => "turn"}},
    {"session_fire", "fire_session", []},
    {"seed_graduate", "graduate_seed",
     at: [seed: %{"number" => "n"}],
     addr: %{
       "into" => [
         position: %{"to_kind" => {:value, "position"}, "to_id" => "n"},
         soul: %{"to_kind" => {:value, "soul"}, "to_id" => "n"},
         noun: %{"to_kind" => {:value, "portrait"}, "to_id" => {:join, ["part", "id"]}},
         # Her citation of the noun, as the handler takes it.
         citation_own: %{"to_kind" => {:value, "portrait"}, "to_id" => "citation"}
       ]
     }},
    {"seed_list", "list", kind: "seeds"},
    {"seed_open", "read", at: [seed: %{"number" => "n"}]},
    {"seed_plant", "create", kind: "seed"},
    {"seed_search", "search", kind: "seeds", rename: %{"query" => "phrase"}},
    {"seed_wilt", "close", at: [seed: %{"number" => "n"}], match: %{"outcome" => "wilted"}},
    # soul
    {"soul_annotate", "classify", at: [soul: %{"number" => "n"}], shape: :domain_list},
    {"soul_cite", "cite", at: [soul: %{"number" => "n"}]},
    {"soul_edit", "edit_identity", []},
    {"soul_edit_accept", "accept", at: [soul_edit: %{"ref" => "ref"}]},
    {"soul_edit_decline", "decline", at: [soul_edit: %{"ref" => "ref"}]},
    {"soul_edit_list", "list", kind: "soul-edits"},
    {"identity_file_retire", "archive",
     at: [identity: %{"file" => "file"}], fixed: %{"restore" => false}},
    {"identity_file_retire", "restore",
     at: [identity: %{"file" => "file"}], fixed: %{"restore" => true}},
    {"revision_accept", "accept", at: [revision: %{"number" => "n"}]},
    {"revision_add", "create",
     kind: "correction", rename: %{"type" => "kind"}, addr: %{"about" => @correction_about}},
    {"revision_decline", "decline", at: [revision: %{"number" => "n"}]},
    {"revision_list", "list", kind: "revisions"},
    {"wash_list", "list", kind: "wash"},
    {"wash_resolve", "close", at: [wash: %{"ref" => "ref"}], rename: %{"outcome" => "decision"}},
    # source
    {"external_add", "fetch", at: [url: %{"url" => "url"}]},
    {"external_fetch", "fetch", at: [external: %{"number" => "n"}]},
    {"external_list", "list", kind: "external"},
    {"external_read", "read",
     at: [external: %{"number" => "n"}, citation_source: %{"citation" => "citation"}],
     rename: %{"offset" => "from"}},
    {"source_list", "list", kind: "code", rename: %{"within" => "path"}},
    {"pr_diffs", "read", at: [pr_diffs: %{"number" => "n"}], rename: %{"offset" => "from"}},
    {"pr_meta", "read", at: [pr: %{"number" => "n"}], rename: %{"offset" => "from"}},
    {"source_read", "read", at: [code: %{"path" => "path"}], rename: %{"offset" => "from"}},
    {"repo_list", "list", kind: "repo", rename: %{"within" => "path"}},
    {"repo_log", "list", kind: "repo-log", rename: %{"within" => "path"}},
    {"repo_read", "read", at: [repo: %{"path" => "path"}], rename: %{"offset" => "from"}},
    {"route_ask", "fetch", at: [route: %{"key" => "key"}]},
    {"route_define", "define_route",
     rename: %{"name" => "key", "lands_in" => "kind", "text" => "prompt", "title" => "label"}},
    {"route_list", "list", kind: "routes"},
    {"source_search", "search", kind: "code", rename: %{"query" => "q"}},
    # state
    {"state_clear", "remove", at: [state: %{"key" => "key"}]},
    {"state_set", "write", at: [state: %{"key" => "key"}]},
    # succession: its status and proposal; the other 22 stay one tool
    {"succession_status", "read",
     at: [succession: %{}, succession_named: %{"resident" => "name"}]},
    {"succession_propose", "propose_succession", []},
    # transcript
    {"transcript_read", "read",
     at: [
       transcript_call: %{"session" => "session", "message" => "turn", "call" => "n"},
       transcript_turn: %{"session" => "session", "message" => "turn"},
       transcript: %{"session" => "session"}
     ],
     rename: %{"offset" => "from"}},
    {"transcript_search", "search",
     kind: "transcripts", rename: %{"query" => "q", "since" => "from", "until" => "to"}},
    # trial
    {"trial_account", "read", at: [trial_account: %{}]},
    {"trial_list", "list", kind: "trials"},
    # writing
    {"writing_discuss", "attach", at: @library, shape: :writing_slug, item: :conversation},
    {"writing_get", "list", kind: "writing-references", shape: :writing_slug},
    # surface: the reads and the co-use switch; the rest rest under verbs (brain/tools#12)
    {"surface_read", "read", at: [surface: %{}]},
    {"surface_co_use_read", "read", at: [surface_co_use: %{}]},
    {"surface_co_use", "set_co_use", []},
    {"surface_proposals", "list", kind: "surface-proposals"}
  ]

  @doc "Handlers with no new call, each named with why (brain/tools#17, brain/tools#12)."
  def excluded do
    witness =
      ~w(queue_label_define queue_label_retire)

    resting =
      ~w(surface_set_core surface_set_kind surface_define surface_remove surface_adopt surface_decline)

    Map.new(witness, &{&1, :witness_only})
    |> Map.merge(Map.new(resting, &{&1, :resting}))
  end

  @doc "The succession process's actions that stay one noun tool (brain/tools#17)."
  def succession_kept do
    ~w(succession_open succession_decline succession_stop succession_catalog succession_pool succession_question succession_tag succession_c0 succession_workspace succession_packet succession_panel succession_screen succession_judge succession_results succession_room succession_evidence succession_nominate succession_nominee succession_encounter succession_consent succession_farewell succession_next)
  end

  @doc "Every entry, as a map."
  def entries do
    for {{key, tool, opts}, i} <- Enum.with_index(@entries) do
      opts = if opts == [], do: [], else: opts

      %{
        id: i,
        key: key,
        tool: tool,
        at: Keyword.get(opts, :at, []),
        kind: Keyword.get(opts, :kind),
        match: Keyword.get(opts, :match, %{}),
        given: Keyword.get(opts, :given, []),
        absent: Keyword.get(opts, :absent, []),
        rename: Keyword.get(opts, :rename, %{}),
        addr: Keyword.get(opts, :addr, %{}),
        fixed: Keyword.get(opts, :fixed, %{}),
        shape: Keyword.get(opts, :shape),
        item: Keyword.get(opts, :item)
      }
    end
  end

  @doc "The forms a house's things take, for tools that name them."
  def house_forms, do: @house_forms
end
