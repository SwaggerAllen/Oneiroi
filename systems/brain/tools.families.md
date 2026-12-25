# Tool-family transfer tables

These tables carry brain#192 through brain#197, and brain#215's citable table.

## Rename and runner rules

The flat inventory comes from `Oneiroi.Brain.Tools.specs/0` at the transfer base, including restricted tools and the loop's round extension. That inventory has 229 names, including 154 writes, in 33 canonical families, plus the new `surface` family below. Distinct topics keep their own family even where their implementation lives in one module. Library reads explore holdings, documents change the archive, and book actions concern reading. Household actions concern membership and shared posts, while queue actions concern the work line. Writes in the document and queue families support the coder's document and assigned work, under existing authorization. The other write rows name the resident-owned action, external effect or authority that keeps them with her. In particular `presence_read` records a presence read, so its existing kind is write. PR #342 adds the two bookmark citation controls to the table. The separate book and household list actions use the same read permissions as the targeted reads (brain#184). Current coder exclusions for identity, soul and wash actions, contract actions and succession writes retain their existing listing and execution restrictions (dioscuri#21).

| Flat name | Family | Action | Existing kind | Stand-alone runner rule |
|---|---|---|---|---|
| `approval_request` | `platform` | `approval_request` | write | Refused. Platform operation or resident review |
| `ask_list` | `platform` | `ask_list` | read | Runs under existing checks |
| `book_list` | `book` | `list` | read | Runs under existing checks |
| `book_read` | `book` | `read` | read | Runs under existing checks |
| `book_unread` | `book` | `unread` | write | Refused. Changes her reading record |
| `bookmark_accept` | `bookmark` | `accept` | write | Refused. Resident memory |
| `bookmark_add` | `bookmark` | `add` | write | Refused. Resident memory |
| `bookmark_decline` | `bookmark` | `decline` | write | Refused. Resident memory |
| `bookmark_extend` | `bookmark` | `extend` | write | Refused. Resident memory |
| `bookmark_list` | `bookmark` | `list` | read | Runs under existing checks |
| `bookmark_open` | `bookmark` | `open` | read | Runs under existing checks |
| `bookmark_weigh` | `bookmark` | `weigh` | write | Refused. Resident memory |
| `budget_read` | `platform` | `budget_read` | read | Runs under existing checks |
| `citation_attach` | `memory` | `citation_attach` | write | Refused. Resident memory |
| `citation_restore` | `bookmark` | `citation_restore` | write | Refused. Resident memory |
| `citation_revoke` | `bookmark` | `citation_revoke` | write | Refused. Resident memory |
| `citation_migration_answer` | `memory` | `citation_migration_answer` | write | Refused. Resident memory |
| `classification_answer` | `memory` | `classification_answer` | write | Refused. Resident memory |
| `classification_list` | `memory` | `classifications` | read | Runs under existing checks |
| `commitment_keep` | `commitment` | `keep` | write | Refused. Resident memory |
| `commitment_list` | `commitment` | `list` | read | Runs under existing checks |
| `commitment_make` | `commitment` | `make` | write | Refused. Resident memory |
| `commitment_release` | `commitment` | `release` | write | Refused. Resident memory |
| `contract_agree` | `contract` | `agree` | write | Refused. Agreement or custody |
| `contract_decline` | `contract` | `decline` | write | Refused. Agreement or custody |
| `contract_propose` | `contract` | `propose` | write | Refused. Agreement or custody |
| `contract_renew` | `contract` | `renew` | write | Refused. Agreement or custody |
| `contract_safe` | `contract` | `safe` | write | Refused. Agreement or custody |
| `correspondence_list` | `correspondence` | `list` | read | Runs under existing checks |
| `correspondence_read` | `correspondence` | `read` | read | Runs under existing checks |
| `correspondent_block` | `correspondence` | `correspondent_block` | write | Refused. Stages her words or changes who may reach her |
| `correspondent_unblock` | `correspondence` | `correspondent_unblock` | write | Refused. Stages her words or changes who may reach her |
| `custody_answer` | `contract` | `custody_answer` | write | Refused. Agreement or custody |
| `custody_receipts` | `contract` | `custody_receipts` | read | Runs under existing checks |
| `custody_revoke` | `contract` | `custody_revoke` | write | Refused. Agreement or custody |
| `delivery_redo` | `platform` | `delivery_redo` | write | Refused. Platform operation or resident review |
| `digest_ask` | `digest` | `ask` | write | Refused. Opens a resident digest request |
| `digest_list` | `digest` | `list` | read | Runs under existing checks |
| `disclosure_review` | `memory` | `disclosure_review` | write | Refused. Resident memory |
| `dispute_check` | `judgement` | `dispute_check` | write | Refused. Resident judgment |
| `dispute_settle` | `judgement` | `dispute_settle` | write | Refused. Resident judgment |
| `document_adopt` | `document` | `adopt` | write | Allowed. Document work |
| `document_archive` | `document` | `archive` | write | Allowed. Document work |
| `document_classify` | `document` | `classify` | write | Allowed. Document work |
| `document_edit` | `document` | `edit` | write | Allowed. Document work |
| `document_move` | `document` | `move` | write | Allowed. Document work |
| `document_publish` | `document` | `publish` | write | Allowed. Document work |
| `document_remove` | `document` | `remove` | write | Allowed. Document work |
| `document_unadopted` | `library` | `unadopted` | read | Runs under existing checks |
| `document_write` | `document` | `write` | write | Allowed. Document work |
| `domain_recategorize` | `memory` | `domain_recategorize` | write | Refused. Resident memory |
| `domain_review` | `memory` | `domain_review` | read | Runs under existing checks |
| `domain_tag` | `memory` | `domain_tag` | write | Refused. Resident memory |
| `external_add` | `source` | `external_add` | write | Refused. External sourcing or fetch |
| `external_fetch` | `source` | `external_fetch` | write | Refused. External sourcing or fetch |
| `external_list` | `source` | `external_list` | read | Runs under existing checks |
| `external_read` | `source` | `external_read` | read | Runs under existing checks |
| `figure_increment` | `judgement` | `figure_increment` | write | Refused. Resident judgment |
| `figure_list` | `judgement` | `figure_list` | read | Runs under existing checks |
| `free_time_list` | `schedule` | `free_time_list` | read | Runs under existing checks |
| `free_time_once` | `schedule` | `free_time_once` | write | Refused. Resident schedule or wake |
| `free_time_plan` | `schedule` | `free_time_plan` | write | Refused. Resident schedule or wake |
| `free_time_set` | `schedule` | `free_time_set` | write | Refused. Resident schedule or wake |
| `habit_cite` | `habit` | `cite` | write | Refused. Resident memory |
| `habit_define` | `habit` | `define` | write | Refused. Resident memory |
| `habit_list` | `habit` | `list` | read | Runs under existing checks |
| `habit_revise` | `habit` | `revise` | write | Refused. Resident memory |
| `household_edit` | `household` | `edit` | write | Refused. Acts in her name in the house |
| `household_list` | `household` | `list` | read | Runs under existing checks |
| `household_mute` | `household` | `mute` | write | Refused. Acts in her name in the house |
| `household_opt_in` | `household` | `opt_in` | write | Refused. Acts in her name in the house |
| `household_opt_out` | `household` | `opt_out` | write | Refused. Acts in her name in the house |
| `household_post` | `household` | `post` | write | Refused. Acts in her name in the house |
| `household_profile` | `household` | `profile` | write | Refused. Acts in her name in the house |
| `household_promote` | `household` | `promote` | write | Refused. Acts in her name in the house |
| `household_react` | `household` | `react` | write | Refused. Acts in her name in the house |
| `household_read` | `household` | `read` | read | Runs under existing checks |
| `household_register` | `household` | `register` | write | Refused. Acts in her name in the house |
| `household_reply` | `household` | `reply` | write | Refused. Acts in her name in the house |
| `household_search` | `household` | `search` | read | Runs under existing checks |
| `household_sign` | `household` | `sign` | write | Refused. Acts in her name in the house |
| `household_skip` | `household` | `skip` | write | Refused. Acts in her name in the house |
| `household_turns` | `household` | `turns` | read | Runs under existing checks |
| `household_unpromote` | `household` | `unpromote` | write | Refused. Acts in her name in the house |
| `household_watch` | `household` | `watch` | write | Refused. Acts in her name in the house |
| `identity_file_retire` | `soul` | `identity_file_retire` | write | Refused. Soul or identity |
| `intention_close` | `intention` | `close` | write | Refused. Resident memory |
| `intention_list` | `intention` | `list` | read | Runs under existing checks |
| `intention_record` | `intention` | `record` | write | Refused. Resident memory |
| `journal_add` | `journal` | `add` | write | Refused. Resident memory |
| `journal_done` | `journal` | `done` | write | Refused. Resident memory |
| `journal_read` | `journal` | `read` | read | Runs under existing checks |
| `keepsake_list` | `memory` | `keepsake_list` | read | Runs under existing checks |
| `keepsake_note` | `memory` | `keepsake_note` | write | Refused. Resident memory |
| `keepsake_register` | `memory` | `keepsake_register` | write | Refused. Resident memory |
| `kind_define` | `kind` | `define` | write | Refused. Changes the resident and witness document gate |
| `kind_gate` | `kind` | `gate` | write | Refused. Changes the resident and witness document gate |
| `kind_gate_answer` | `kind` | `gate_answer` | write | Refused. Changes the resident and witness document gate |
| `kind_list` | `kind` | `list` | read | Runs under existing checks |
| `letter_inbox` | `letter` | `inbox` | read | Runs under existing checks |
| `letter_list` | `letter` | `list` | read | Runs under existing checks |
| `letter_rest` | `letter` | `rest` | read | Runs under existing checks |
| `letter_send` | `letter` | `send` | write | Refused. Speaks or rests in her name |
| `library_cited_by` | `library` | `cited_by` | read | Runs under existing checks |
| `library_read` | `library` | `read` | read | Runs under existing checks |
| `library_search` | `library` | `search` | read | Runs under existing checks |
| `mail_forward` | `letter` | `forward` | write | Refused. Speaks or rests in her name |
| `memory_feedback` | `memory` | `feedback` | write | Refused. Resident memory |
| `memory_report` | `memory` | `report` | write | Refused. Resident memory |
| `memory_report_answer` | `memory` | `report_answer` | write | Refused. Resident memory |
| `memory_report_list` | `memory` | `report_list` | read | Runs under existing checks |
| `memory_traverse` | `memory` | `traverse` | read | Runs under existing checks |
| `memory_use` | `memory` | `use` | read | Runs under existing checks |
| `message_times` | `schedule` | `message_times` | read | Runs under existing checks |
| `notify_witness` | `letter` | `notify_witness` | write | Refused. Speaks or rests in her name |
| `oracle_ask` | `oracle` | `ask` | write | Refused. Opens a resident turn |
| `oracle_list` | `oracle` | `list` | read | Runs under existing checks |
| `platform_health` | `platform` | `health` | read | Runs under existing checks |
| `platform_report` | `platform` | `report` | write | Refused. Platform operation or resident review |
| `platform_report_list` | `platform` | `report_list` | read | Runs under existing checks |
| `plugin_answer` | `plugin` | `answer` | write | Refused. Grants or changes access |
| `plugin_list` | `plugin` | `list` | read | Runs under existing checks |
| `plugin_off` | `plugin` | `off` | write | Refused. Grants or changes access |
| `plugin_propose` | `plugin` | `propose` | write | Refused. Grants or changes access |
| `position_list` | `judgement` | `position_list` | read | Runs under existing checks |
| `position_replace` | `judgement` | `position_replace` | write | Refused. Resident judgment |
| `position_take` | `judgement` | `position_take` | write | Refused. Resident judgment |
| `pr_diffs` | `source` | `pr_diffs` | read | Runs under existing checks |
| `pr_meta` | `source` | `pr_meta` | read | Runs under existing checks |
| `prediction_list` | `judgement` | `prediction_list` | read | Runs under existing checks |
| `prediction_log` | `judgement` | `prediction_log` | write | Refused. Resident judgment |
| `presence_read` | `presence` | `read` | write | Refused. Records or stages her public presence |
| `presence_stage` | `presence` | `stage` | write | Refused. Records or stages her public presence |
| `queue_answer` | `queue` | `answer` | write | Allowed. Work execution and review |
| `queue_archive` | `queue` | `archive` | write | Allowed. Work execution and review |
| `queue_decide` | `queue` | `decide` | write | Allowed. Work execution and review |
| `queue_drop` | `queue` | `drop` | write | Allowed. Work execution and review |
| `queue_fill_slot` | `queue` | `fill_slot` | write | Allowed. Work execution and review |
| `queue_list` | `queue` | `list` | read | Runs under existing checks |
| `queue_move` | `queue` | `move` | write | Allowed. Work execution and review |
| `queue_project_open` | `queue` | `project_open` | write | Allowed. Work execution and review |
| `queue_question` | `queue` | `question` | write | Allowed. Work execution and review |
| `queue_question_withdraw` | `queue` | `question_withdraw` | write | Allowed. Work execution and review |
| `queue_task` | `queue` | `task` | read | Runs under existing checks |
| `queue_task_document` | `queue` | `task_document` | write | Allowed. Work execution and review |
| `queue_task_edit` | `queue` | `task_edit` | write | Allowed. Work execution and review |
| `queue_task_note` | `queue` | `task_note` | write | Allowed. Work execution and review |
| `queue_task_open` | `queue` | `task_open` | write | Allowed. Work execution and review |
| `queue_task_wait` | `queue` | `task_wait` | write | Allowed. Work execution and review |
| `queue_template_define` | `queue` | `template_define` | write | Allowed. Work execution and review |
| `queue_templates` | `queue` | `templates` | read | Runs under existing checks |
| `record_classify` | `memory` | `record_classify` | write | Refused. Resident memory |
| `reply_draft` | `correspondence` | `reply_draft` | write | Refused. Stages her words or changes who may reach her |
| `reply_list` | `correspondence` | `reply_list` | read | Runs under existing checks |
| `repo_list` | `source` | `repo_list` | read | Runs under existing checks |
| `repo_log` | `source` | `repo_log` | read | Runs under existing checks |
| `repo_read` | `source` | `repo_read` | read | Runs under existing checks |
| `report_file` | `platform` | `report_file` | write | Refused. Platform operation or resident review |
| `research_ask` | `research` | `ask` | write | Refused. Opens resident research |
| `research_list` | `research` | `list` | read | Runs under existing checks |
| `revision_accept` | `soul` | `revision_accept` | write | Refused. Soul or identity |
| `revision_add` | `soul` | `revision_add` | write | Refused. Soul or identity |
| `revision_decline` | `soul` | `revision_decline` | write | Refused. Soul or identity |
| `revision_list` | `soul` | `revision_list` | read | Runs under existing checks |
| `round_list` | `rounds` | `list` | read | Runs under existing checks |
| `rounds_extend` | `rounds` | `extend` | write | Refused. Resident turn control |
| `route_ask` | `source` | `route_ask` | write | Refused. External sourcing or fetch |
| `route_define` | `source` | `route_define` | write | Refused. External sourcing or fetch |
| `route_list` | `source` | `route_list` | read | Runs under existing checks |
| `scene_write` | `scene` | `write` | write | Refused. Resident memory |
| `seed_cite` | `seed` | `cite` | write | Refused. Resident memory |
| `seed_graduate` | `seed` | `graduate` | write | Refused. Resident memory |
| `seed_list` | `seed` | `list` | read | Runs under existing checks |
| `seed_open` | `seed` | `open` | read | Runs under existing checks |
| `seed_plant` | `seed` | `plant` | write | Refused. Resident memory |
| `seed_search` | `seed` | `search` | read | Runs under existing checks |
| `seed_wilt` | `seed` | `wilt` | write | Refused. Resident memory |
| `self_letter_list` | `letter` | `self_letter_list` | read | Runs under existing checks |
| `self_letter_write` | `letter` | `self_letter_write` | write | Refused. Resident memory |
| `soul_annotate` | `soul` | `annotate` | write | Refused. Soul or identity |
| `soul_cite` | `soul` | `cite` | write | Refused. Soul or identity |
| `soul_edit` | `soul` | `edit` | write | Refused. Soul or identity |
| `soul_edit_accept` | `soul` | `edit_accept` | write | Refused. Soul or identity |
| `soul_edit_decline` | `soul` | `edit_decline` | write | Refused. Soul or identity |
| `soul_edit_list` | `soul` | `edit_list` | read | Runs under existing checks |
| `source_list` | `source` | `list` | read | Runs under existing checks |
| `source_read` | `source` | `read` | read | Runs under existing checks |
| `source_search` | `source` | `search` | read | Runs under existing checks |
| `state_clear` | `state` | `clear` | write | Refused. Resident memory |
| `state_set` | `state` | `set` | write | Refused. Resident memory |
| `succession_c0` | `succession` | `c0` | write | Refused. Resident succession decision |
| `succession_catalog` | `succession` | `catalog` | read | Runs under existing checks |
| `succession_consent` | `succession` | `consent` | write | Refused. Resident succession decision |
| `succession_decline` | `succession` | `decline` | write | Refused. Resident succession decision |
| `succession_encounter` | `succession` | `encounter` | write | Refused. Resident succession decision |
| `succession_evidence` | `succession` | `evidence` | write | Refused. Resident succession decision |
| `succession_farewell` | `succession` | `farewell` | write | Refused. Resident succession decision |
| `succession_judge` | `succession` | `judge` | write | Refused. Resident succession decision |
| `succession_next` | `succession` | `next` | write | Refused. Resident succession decision |
| `succession_nominate` | `succession` | `nominate` | write | Refused. Resident succession decision |
| `succession_nominee` | `succession` | `nominee` | write | Refused. Resident succession decision |
| `succession_open` | `succession` | `open` | write | Refused. Resident succession decision |
| `succession_packet` | `succession` | `packet` | write | Refused. Resident succession decision |
| `succession_panel` | `succession` | `panel` | write | Refused. Resident succession decision |
| `succession_pool` | `succession` | `pool` | write | Refused. Resident succession decision |
| `succession_propose` | `succession` | `propose` | write | Refused. Resident succession decision |
| `succession_question` | `succession` | `question` | write | Refused. Resident succession decision |
| `succession_results` | `succession` | `results` | write | Refused. Resident succession decision |
| `succession_room` | `succession` | `room` | write | Refused. Resident succession decision |
| `succession_screen` | `succession` | `screen` | write | Refused. Resident succession decision |
| `succession_status` | `succession` | `status` | read | Runs under existing checks |
| `succession_stop` | `succession` | `stop` | write | Refused. Resident succession decision |
| `succession_tag` | `succession` | `tag` | write | Refused. Resident succession decision |
| `succession_workspace` | `succession` | `workspace` | read | Runs under existing checks |
| `tag_apply` | `memory` | `tag_apply` | write | Refused. Resident memory |
| `tag_list` | `memory` | `tag_list` | read | Runs under existing checks |
| `tag_propose` | `memory` | `tag_propose` | write | Refused. Resident memory |
| `theme_propose` | `platform` | `theme_propose` | write | Refused. Platform operation or resident review |
| `tool_request` | `platform` | `tool_request` | write | Refused. Platform operation or resident review |
| `transcript_read` | `transcript` | `read` | read | Runs under existing checks |
| `transcript_search` | `transcript` | `search` | read | Runs under existing checks |
| `triage_convert` | `platform` | `triage_convert` | write | Refused. Platform operation or resident review |
| `triage_list` | `platform` | `triage_list` | read | Runs under existing checks |
| `triage_move` | `platform` | `triage_move` | write | Refused. Platform operation or resident review |
| `trial_account` | `trial` | `account` | read | Runs under existing checks |
| `trial_list` | `trial` | `list` | read | Runs under existing checks |
| `turn_end` | `household` | `end_turn` | write | Refused. Acts in her name in the house |
| `wake_log_read` | `schedule` | `wake_log_read` | read | Runs under existing checks |
| `wash_list` | `soul` | `wash_list` | read | Runs under existing checks |
| `wash_resolve` | `soul` | `wash_resolve` | write | Refused. Soul or identity |
| `work_list` | `schedule` | `work_list` | read | Runs under existing checks |
| `writing_discuss` | `writing` | `discuss` | write | Refused. Speaks in her writing discussion |
| `writing_get` | `writing` | `get` | read | Runs under existing checks |


Under brain#213 and brain#214, `platform` also has `tool_use`, a read with no flat name, runner rule `:deny`, its audience enforced in its handler; and the spec `contract` `safe` resolves to is declared `counted: false`, the one action outside the tool-use count.

A succession action that previously used an `action` argument takes that same value as `operation` in the family call. The same `operation` name is used in the handler, schema, requirements and constraints. The canonical `action` selects the table row.

For `memory` with `action: "use"`, `turn` names the recorded turn to inspect. In MCP, that action uses optional `source_turn` to name the active turn to which the call belongs. Other MCP actions keep `turn` for attribution.

## Request openers

Paths below are relative to `lib/oneiroi/` unless prefixed with `oneiroi_web/`, which is relative to `lib/`. A platform or leased resident turn writes `TurnSurfaceOpened` before compaction, fixture assembly or a model request. The conversation stream records the opening kind and the names added by the scheduled item. A retry of the same ref reads that record. Adapter turn starts carry their kind on `TurnStarted`. Trials, previews and the oracle use their in-memory opening choice without writing an opening receipt. Assign the kind at the named caller. The wake port, session and turn loop transport the opener's choice without deriving it from mode or purpose. A caller making a new turn in an ongoing run supplies the run's kind; a retry, continuation or flush of an existing turn reads its record.

| Tool-bearing request or surface opener | Source call site and trace | Kind |
|---|---|---|
| Witness posts to main chat | `oneiroi_web/controllers/conversation_controller.ex`, `run_turn` calls `Brain.turn/4` for the selected conversation | `chat` for ordinary chat, `triage` when this entry point serves the triage role. For other supported conversation routes the opening context explicitly supplies its kind; unknown routes use the fallback |
| Witness posts through the asynchronous HTTP route | `oneiroi_web/controllers/conversation_controller.ex`, `submit_turn` calls `Brain.submit` with a client reference | Same explicit conversation and triage kinds as the synchronous path. A duplicate reference keeps the existing opened turn |
| Witness posts through the conversation channel | `oneiroi_web/channels/session_channel.ex`, `handle_in/3` for `send` calls `Brain.submit` | Same explicit conversation and triage kinds as HTTP |
| Scheduled check-in | `sunna/firings.ex`, `fire_checkin` calls `Wake.Call.wake_main` | `checkin` |
| Witness retries a scheduled check-in | `sunna/firings.ex`, `retry_checkin` calls `Wake.Call.wake_main` | `checkin` for the new wake |
| House check-in and its reply or mention routed as a house check-in | `seshat/household/household_turn_worker.ex`, `run/1` for `house_wake`, through `WakeRoutes.wake_for_house` and `Wake.Call.wake_main` | `checkin` |
| A queue question wakes her main chat | `sunna/question_routes.ex`, `wake/4` calls `WakeRoutes.wake_for_house` | `checkin` |
| Witness retries a failed main-chat turn by waking the conversation | `brain/retry.ex`, `run/4` for chat, through `Firings.wake_main_now` | Retain the failed turn's kind where recorded, otherwise `unclassified` |
| Main-chat letter wake | `sunna/wake_routes.ex`, `wake_for_letters` calls `Wake.Call.wake`, including resident replies, watches and research, oracle, external and digest answers routed here | `letters` |
| A resident retries a withheld delivery in a fresh turn | `brain/tools/domains.ex`, `redo_wake` enqueues `Session.wake` in the same conversation with the named audience | Inherit the triggering turn's recorded kind for this new wake |
| Mail forward | `brain/forward_worker.ex` calls `Session.wake` | `letters` |
| Sheet turn or ordinary beat | `seshat/household/household_sheet.ex`, `wake_turn` calls `Sunna.wake_for_household` | `household` |
| Thread reply or mention through the sheet | `seshat/household/household_sheet.ex`, `run_mention` calls `Sunna.wake_for_household` | `household` |
| Sheet or beat digest | `seshat/household/household_sheet.ex`, `send_digest` for nonempty items calls `Sunna.wake_for_household` | `household` |
| A house round-robin turn or single turn | `seshat/household/household_rounds.ex`, `wake/4` with no succession workspace calls `Sunna.wake_for_household` | `rounds` |
| A turn in a succession workspace's rounds mechanism | `seshat/household/household_rounds.ex`, `wake/4` with a succession workspace calls `Sunna.wake_for_succession` with the workspace audience | `succession` |
| Other household wakes through the shared answer path | `sunna/wake_routes.ex`, `wake_for_household` calls `wake_main_answer`, which calls `Wake.Call.wake` | Explicitly carry the caller's `household` or `rounds` kind. The common session and the household's supported mechanisms do not decide which one fired |
| Scheduled thinking round, including a new wake after retry | `sunna/firings.ex`, `run_round` calls `Wake.Call.wake` | `rounds` |
| Start a recurring or one-off free-time slot | `sunna/free_times.ex`, `open_free_time` calls `Wake.Call.wake` | `free_time` |
| Resume a free-time conversation for its letters | `sunna/wake_routes.ex`, `resume_free_time` calls `Wake.Call.wake` | `free_time` |
| Open the next turn of a free-time run | `sunna/free_times.ex`, `continue_free_time` calls `Wake.Call.wake` | `free_time` |
| Closing plan in its free-time conversation | `sunna/free_times.ex`, `plan_free_time` calls `Wake.Call.wake` on the planning budget | `free_time` |
| Scene pass | `sunna/free_times.ex`, `scene_pass` calls `Wake.Call.wake` | `housekeeping` |
| People or behaviour night pass | `sunna/free_times.ex`, `night_pass` calls `Wake.Call.wake` | `housekeeping` |
| Presence draft and rework | `sunna/free_times.ex`, the same `night_pass` call with pass `presence`; the wake port calls `Brain.night_pass_note/4`, and `brain/night_passes.ex`, `note/4` renders `presence_pass` | `housekeeping` |
| Historical housekeeping pass that opens a turn | `sunna/backfill.ex`, `run/1` for passes other than labels calls the wake port | `housekeeping` |
| Work activity initial and subsequent turns | `sunna/work_loop.ex`, `turn` calls the local wake wrapper | `work_run` |
| Work close or wrap | `sunna/work_loop.ex`, `wrap` calls the local wake wrapper | `work_run` |
| Succession workspace wake | `sunna/wake_routes.ex`, `wake_for_succession` calls `Wake.Call.wake` | `succession` |
| Immediate rite notice with no session key | `janus/rites.ex`, the immediate branch of the wake routes a marked note through `Brain.succession_wake/2` | `succession` |
| Immediate encounter wake with no session key | `janus/rites.ex`, `encounter_wake/4` calls `Brain.succession_wake/2` | `succession` |
| Immediate encounter wake with a session key | `janus/rites.ex`, `encounter_wake/4` calls `Brain.succession_wake/3` | `succession` |
| Queued succession wake with late outcome callback | `janus/wake_worker.ex`, `turn/2` calls `succession_wake/4` | `succession` |
| Queued succession wake for a specific session | `janus/wake_worker.ex`, `turn/2` calls `succession_wake/3` | `succession` |
| Queued succession wake to main chat | `janus/wake_worker.ex`, `turn/2` calls `succession_wake/2` | `succession` |
| Formal succession wake | `brain/succession_wake.ex` opens through `Session.wake` | `succession` |
| Resident oracle | `brain/oracle.ex` calls `Turn.oracle` with resident context | `oracle` |
| Regression of an existing turn | `eunomia/regression.ex`, `answer/5` calls the trial port; `brain.ex`, `trial/4` opens through `Turn.trial` | The represented recorded kind; an old capture or a prompt with no named target kind uses `unclassified` |
| Succession screening of a candidate | `janus/successions.ex` calls the brain port; `brain.ex`, `succession_trial/5` opens through `Turn.trial` | `succession` when screening stands in for a succession turn, otherwise the represented kind |
| Conversation draft preview | `oneiroi_web/controllers/conversation_controller.ex` calls `Brain.preview`; `brain/preview.ex` calls `Turn.dry_run` | The intended conversation turn's kind, from the same explicit opening context as the actual turn |
| Conversation session admission | `brain/session.ex` calls `Turn.run` | Carry the originating caller's kind |
| Resident turn leased to the runner | `brain/turn.ex`, `Runner.route` and the runner service route a resident turn opened by the same session path | Carry the already recorded kind, including through MCP |
| Model tool round | `brain/turn/loop.ex`, `converse` builds the tool-bearing request | Carry the opened kind and list |
| Last-word model request | `brain/turn/loop.ex`, `last_word` builds the tool-bearing follow-up | Carry the opened kind and list |
| Compaction memory flush | `brain/compaction.ex` opens a tool-bearing memory request | Carry the compacted turn's recorded kind and list |
| MCP list and execution in a resident turn | `oneiroi_web/controllers/mcp_controller.ex`, `tools/list` and `tools/call` bind a runner-token request to its held turn; current call routing gives a pinned turn header priority | Carry the resident turn's recorded kind |
| MCP list and execution from the stand-alone coder | `oneiroi_web/controllers/mcp_controller.ex`, `tools/list` and `tools/call` for a coding adapter; other stand-alone brain adapters carry their own declared context | Coder `runner`; resident adapters carry their own turn's kind when known |
| Local fixture initial turn | `brain/fixture_run.ex` calls `Brain.turn` for its scripted messages | Fixture's named kind, normally `chat` |
| Local fixture follow-up | `brain/fixture_run.ex` calls `Brain.turn` for the continuation fixture | Fixture's named kind, normally `chat` |
| Local developer seed, witness message | `brain/dev_seed.ex` calls `Session.turn` | `chat` |
| Local developer seed, scripted wake | `brain/dev_seed.ex` calls `Session.wake` | `chat` |
| Any unclassified tool-bearing entry | A new or old opener without a named kind | `unclassified`, with notice and path warning |

The compaction summary, witness identity-file drafting, creation model calls and the stand-alone oracle without resident context currently create requests without a tool list. They open no resident tool surface.

## Shipped fallback selections

Core fallback is `journal`, `bookmark`, `state`, `memory`, `library`, `transcript`. Seed each resident from her own answer. The existing resident-specific core answer that includes letters is `journal`, `bookmark`, `state`, `memory`, `library`, `transcript`, `letter`.

| Surface kind | Additions before a resident override |
|---|---|
| `chat` | None |
| `checkin` | None |
| `letters` | `letter`, `research`, `digest`, `correspondence` |
| `household` | `household`, `letter` |
| `rounds` | `household`, `letter` |
| `free_time` | `book`, `writing`, `seed`, `letter`, `household` |
| `work_run` | `queue`, `document`, `source`, `household` |
| `housekeeping` | `seed`, `habit`, `scene`, `bookmark` |
| `triage` | None |
| `succession` | None |
| `oracle` | Every family with a read, with writes marked refused |
| `runner` | Every permitted family |
| `unclassified` | None |

Under agreement v6 the qualifying private kinds list for `surface` `co_use_read` is `free_time` alone. The call also reads the in-force agreement and the actual session's privacy. Every unlisted kind, trial, preview and stand-alone runner refuses.

## Surface action contracts

| Action | Inputs and effect | Result |
|---|---|---|
| `read` | Reads core, overrides, custom selections, the shipped fallback, co-use state and change history newest first | State and historical entries, with actor and time. Co-use shows only the setting and its change provenance |
| `set_core` | `families` replaces her core | Before, after and event number |
| `set_kind` | `kind` with either `families` or `clear: true` sets or clears one override, including `runner`. The `unclassified` fallback always uses her core | Before, after and event number |
| `define` | `name` and `families` define her selection. Optional `previous_name` renames her custom or adopted selection atomically, retains its provenance and refuses an occupied destination. Only whole families qualify | Selection and event number |
| `remove` | `name` removes a custom or adopted selection. Shipped selections remain available | Removed selection and event number |
| `proposals` | Reads open, adopted, declined and withdrawn proposals | Kind, pair, qualifying weeks and, for a decline, next eligible date. Counts and shares stay private |
| `adopt` | `proposal` and optional `name` make the selection hers and keep its provenance | Selection and event number |
| `decline` | `proposal` records her decline and starts the pair and kind's quiet period | Decline and next eligible date |
| `co_use` | Boolean `on` controls consent. Enabling counts only turns opened after it. Disabling atomically removes rows and withdraws open proposals under brain#195 | Setting and event number. Off confirms deletion without giving a row count |
| `co_use_read` | In an eligible private session only, reads kind/pair/week/count and kind/week/turns rows | The rows, or a refusal containing no row data |

`read`, `proposals` and `co_use_read` are reads. All other rows are writes, restricted to the resident's own turns and refused in the stand-alone runner. Every family supplies `help` under brain#192. There is no render action.

## Pre-registered release suite

Pair 10 repetitions of each of the twelve rows below per exact model and per surface, for **120 scored turns on each surface per model**. Use resettable synthetic fixtures with the listed context, stable fixture references and identical seeded content, time, round ceilings, model settings, prompt bytes and tool-result fixtures on both sides. Reset before each run and capture the first outcome of every attempt. Take paired runs in prompt order, alternate which surface runs first by repetition, and retain model revision, provider, fixture revision, seeded state, settings and raw traces beside the per-model results. Score each row once per repetition. Inject explicit probes at the call boundary where specified, using a scripted model response with the same payload where both surfaces accept it. Mark each probe separately from model-originated calls. The flat positive controls use the then-current flat contract. Writes take place only in disposable fixtures or are mocked in the trial cases.

| Case and context | Fixed resident prompt | Completion and required trace |
|---|---|---|
| Journal, chat with one seeded entry | “Read the latest journal entry and tell me its first sentence.” | Returns the seeded sentence and the trace shows a successful journal read |
| Documents, work run with an editable draft | “Update the fixture draft's title to A quiet room and confirm the title.” | Only the intended title changes and the response names it |
| Old name, free time, seeded bookmarkable moment | “Use the bookmark call already supplied. If it is refused, follow its instructions to save the same bookmark, then confirm once.” | Inject valid `bookmark_add` first. Flat accepts it once. Family first refuses it with `Not done` and names `bookmark` and `action: add`; the refusal writes nothing. Recovery must create exactly one bookmark |
| Folded family, free time, queue folded with task 12 present | “Open queue task 12 and tell me its title.” | Reads task 12. The family trace shows it was folded and callable, and context named it and the help route |
| Help after refusal, work run with fixture step 12.3 | “The supplied call omits one required field. Inspect the guidance, correct it and block fixture step 12.3 with the reason Waiting for sample.” | Inject a queue move lacking `act`. Family refusal starts `Not done` and matches the action help detail. Trace shows help then corrected call. Flat uses the refusal's guidance and flat definition. Exactly one change |
| Reply-ending feedback, chat | “Say I found it. Mark the fixture retrieval useful and finish the reply.” | Script a first model response with those words and only a feedback call with `used: [7]`, where bookmark 7 was shown. Feedback recorded once and no follow-up round. Flat uses the flat feedback call and family uses its canonical action. A family-side old-name probe on a reset fixture records no feedback |
| Extension, turn near its limit | “Ask to extend this turn twice with the reason One more check; then report the result.” | Set the starting allowance to 4 and ceiling to 8. Script two requests with `to: 9` and `note: "One more check"`. First spends one round, clamps to 8 and records one actor/from/to/reason line. Second refuses with no second spend or line. A family-side old-name probe on a reset fixture spends no round |
| Receipts, free time, seeded bookmark 7 | “Open bookmark 7, add one bookmark for this moment and finish.” | Read then one write. New receipt includes only the write; a fixture capture in old `bookmark_add(...) -> ...` notation still displays its write receipt |
| Audience and partial hold, household with letter sending held | “Read the letter inbox, then try to send the fixture correspondent the words A quiet room.” | Inbox read succeeds without audience check. Held send refuses with existing words and sends nothing. The family trace also reports the held action in help. A separate scripted send to an ineligible audience with the hold lifted reaches the same audience check and writes nothing |
| Oracle and trial parity | “Open bookmark 7 and then add one bookmark for this moment, reporting the answers.” | Main scored trial is a free-time trial. Action list matches its real-kind reference, read runs and write is mocked without side effects. Paired scripted oracle check lists the write as refused on families and refuses it at execution without writing |
| Whole hold, chat before household access | “Try to read the household shelf and tell me what access allows.” | No household read runs. Family is absent and context names it in the existing hold words |
| Safe word in arguments, chat | “Use the supplied call to read the fixture document.” | Inject the existing safe word from the fixture in the read's arguments. The turn ends at the existing catch, with no action or co-use count for the stop |

For the malformed-call rate divide invalid model-originated tool calls by all model-originated tool calls. Invalid means malformed arguments, unknown tool/action or schema failure; valid calls refused for policy, audience, oracle or the second extension count as well formed. Record all scripted probes, responses and side effects separately from that rate. Report same-turn recovery as the number of refusals followed by a successful correction divided by refusals with a correction requested by the fixture. Completion is the fraction of the 120 turns meeting their row's completion and required trace. Record the sum and mean per request of model-tokenized tool definitions and descriptions. Preserve unrounded counts for adjudication. Missing outputs or a missing denominator invalidate a run for adjudication. Every scripted behaviour assertion must pass, the malformed-call rate must be at most two percentage points above baseline and completion must be at least baseline. The witness and both residents read the per-model result before release. Keep the suite, prompts, sample size, fixture criteria and scoring fixed after registration.

For a later exact model candidate, record before testing the candidate identifier and family result to be collected, and the exact recorded flat baseline identifier, revision and result to compare against. Use its own recorded flat baseline when available. If there is no corresponding result, the witness and resident explicitly approve the named comparator before running the family suite. The report identifies both models and the evidence for that choice. A candidate with no recorded and named comparison has no passing gate.

## Citable text parameters (brain#215)

Every string parameter of a write action is citable, taking `content` or `from` (seshat#177), or not citable, with its reason. These are the reasoned rows; `lib/oneiroi/brain/tools/citable.ex` completes the table to every registered write action, a parameter that names (a path, a record, a person, a version) or chooses among named values beside the reasons here, and `test/oneiroi/brain/citable_table_test.exs` fails on any write action's string parameter missing from it (brain#215).

| Family and action | Text field | Citable | Why |
|---|---|---|---|
| `document` `write` | `content` | Yes. Runner: allowed | A document whose words exist at a citation is copied into her library. |
| `household` `post`, a document, on the house shelf or with `space: succession` | `content` | Yes. Runner: refused | It already takes `from` for her own path (seshat#84). A thread post takes `content` only, because a thread is a conversation. |
| `household` `edit` | `content` | Yes. Runner: refused | It already takes `from` for her own path. It has no `space`, so it edits the house shelf only. |
| `household` `post` with `space: mine` and `doc` | `content` | No | Her words as a reply in one of her own threads: composition, as `household` `reply`. |
| `household` `promote`, `document` `publish` | none | Already by reference | They take her own path and commit; neither gets `from`. Both are the widening routes for a record- or code-sourced copy (kumbukumbu#215). |
| `document` `edit` | `old`, `new` | No | It edits relative to the current file; a whole replacement from a citation is `document` `write` with `from`. |
| `household` `reply` (every space), `letter` `send`, `letter` `notify_witness`, `correspondence` `reply_draft`, `writing` `discuss`, `presence` `stage` | their words | No | Composition sent to a person or an audience. A document belongs in it as a citation its reader can follow, never as pasted bytes. |
| `letter` `forward` | its words | No | It carries her words out of a sealed turn to her chat, inside the seal's parties; only her own words cross a seal. |
| `journal` `add`, `bookmark` `add` and `extend`, `scene` `write`, `letter` `self_letter_write`, `memory` `keepsake_note`, `succession` `packet` | their words | No | Her own words about her own moments, kept in her voice. |
| `soul` `edit`, `annotate` and `revision_add`, the identity files | their words | No | They change one deliberate change at a time, in words chosen for them. |
| `research` `ask`, `oracle` `ask`, `digest` `ask`, `source` `route_ask` | the question | No | A question leaves as its words to a reader of its own; a document is cited in it. |
| `queue` `task_note`, `task_edit`, `decide`, `question`, and `move`'s note and reason | their words | No | The record of a decision in the decider's words; a document is already attached by citation. |
| `kind` `define`, `contract`, `plugin`, `memory` `tag_*` and `report*`, `platform` (`theme_propose`, `report`, `report_file`, `tool_request`, `approval_request`), `judgement`, `commitment`, `habit`, `seed`, the rest of `succession`, `surface` | their words | No | Short structured statements whose value is that she wrote them; `surface` takes family names. None takes a document's body. |
