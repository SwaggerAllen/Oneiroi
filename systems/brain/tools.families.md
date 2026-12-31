# Tool-family transfer tables

These tables carry brain#192 through brain#197, brain#215's citable table, and the verb grammar's tables, brain/tools#2 to brain/tools#15 (the last section).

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

## Writing room

Under dioscuri#23 a call from her writing room's token runs every action marked a read and, of the writes, only these, named one by one (`Oneiroi.Brain.Tools.WritingRoom`); every other write is hidden from the room's listing and `help` and refused when called, under either grammar, among them every `household`, `contract`, `correspondence`, `kind`, `plugin`, `platform`, `presence`, `queue`, `session`, `succession` and `surface` write, `document` `publish`, `letter` `forward`, `schedule` `work_consent` and `work_session_share`, `source` `route_ask` and `route_define`, and `soul` `annotate`, `edit`, `edit_accept`, `edit_decline`, `identity_file_retire` and `wash_resolve`. `presence` `read` keeps its mark, a write, and is refused. A write added to the registry is refused in the room until it is added here and to the list.

| Family | Writes a room runs |
|---|---|
| `book` | `unread` |
| `bookmark` | `accept`, `add`, `citation_restore`, `citation_revoke`, `decline`, `extend`, `weigh` |
| `commitment` | `keep`, `make`, `release` |
| `digest` | `ask` |
| `document` | `adopt`, `archive`, `classify`, `edit`, `move`, `remove`, `write` (not `publish`) |
| `habit` | `cite`, `define`, `revise` |
| `intention` | `close`, `record` |
| `journal` | `add`, `done` |
| `judgement` | `dispute_check`, `dispute_settle`, `figure_increment`, `position_replace`, `position_take`, `prediction_log` |
| `letter` | `send`, `self_letter_write`, `notify_witness` (not `forward`) |
| `memory` | `citation_attach`, `citation_migration_answer`, `classification_answer`, `disclosure_review`, `domain_recategorize`, `domain_tag`, `feedback`, `keepsake_note`, `keepsake_register`, `record_classify`, `report`, `report_answer`, `report_effect`, `report_found`, `tag_apply`, `tag_propose`, `splat_default` |
| `noun` | `record` |
| `oracle` | `ask` |
| `research` | `ask` |
| `rounds` | `extend` |
| `scene` | `write` |
| `schedule` | `free_time_once`, `free_time_plan`, `free_time_set` |
| `seed` | `cite`, `graduate`, `plant`, `wilt` |
| `soul` | `cite`, `revision_add`, `revision_accept`, `revision_decline` |
| `source` | `external_add`, `external_fetch` |
| `state` | `clear`, `set` |
| `writing` | `discuss` |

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
| MCP list and execution in a resident turn | `brain/turn/mcp_call.ex`, `tools/list` and `tools/call` bind a runner-token request to its held turn; current call routing gives a pinned turn header priority | Carry the resident turn's recorded kind |
| MCP list and execution from the stand-alone coder | `brain/turn/mcp_call.ex`, `tools/list` and `tools/call` for a coding adapter; other stand-alone brain adapters carry their own declared context | Coder `runner`; resident adapters carry their own turn's kind when known |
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

This suite gates the noun families (brain/tools#15). The verb grammar's first release is gated by brain/tools#14's test instead (brain/tools#15).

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

## Verb grammar (brain/tools#2 to #15)

These tables carry the verb grammar's decisions, brain/tools#2 to brain/tools#15. They hold while the grammar switch (brain/tools#2) chooses verbs; with it on nouns, the tables above hold unchanged. A star marks a field in a tool's `required` list. A description's wording may change within brain/tools#8, and an address's exact spelling while brain/tools#3's one-handler rule and the address table hold; neither ever changes which fields exist, which are required, or the list of differences (brain/tools#6).

### Shared fields (brain/tools#3)

| Field | Means | Replaces |
|---|---|---|
| `target` | The address of the thing acted on | the address table |
| `kind` | What sort of thing, when it has no address | the family name |
| `text` | The words this call is for | `content`, `question`, `statement`, `claim`, `body`, `prompt`, `ask`, `concern`, `answer` to a question, `decision` when asking for one; `summary` on a bookmark or a scene |
| `title` | A short name or line for it | `line`, `label`; a project's `name` |
| `name` | The identifier it will be known by | `slug`, `key` or `kind`, when making a new one |
| `summary` | The short form shown when a long journal row isn't. Journal only | stays |
| `note` | Why, for the record | `why`; `reason`, except in `move_step` |
| `about` | The address of something else this concerns | a question's `subject`, `doc`, `position_number`, a letter's `step`, an intention's `target_kind` with `target`, a correction's `target_kind` with `target_id` |
| `to` | A person or conversation who receives or answers. Never anything else | `answerer`, `to` |
| `new_path` | Where a document moves to | `to` in `document move` |
| `turns_back`, `rounds` | How far a bookmark spans; this turn's new total | `turns_back`; `to` in `rounds extend` |
| `copy_from` | A citation whose words are copied whole | `from`, as a citation |
| `offset` | Where a cut page goes on | `from`, as a number |
| `since`, `until` | First and last day, both included | `from` and `to`, as dates |
| `after` | Only the replies after this reply or commit; in the backlog, the task or entry it goes just after | `since` in `household read` |
| `outcome` | Which way it went, from the values its description lists | `as`, `decision` on a wash flag, `vote`, `disposition`; `answer` on a mark; the pairs of accept and decline |
| `replaces` | The address of what this supersedes | `supersedes`, the number in `position_replace` |
| `domains` | A list of domains, each `recovery`, `witness/recovery` or `mine/duet`; `common-room` is the common room | `domain` with `whose`; `none` |
| `domains_note` | Why those domains | `reason` beside `domains` on a house post, reply, edit or promotion |
| `cites` | Addresses this grew from | seed numbers, observation ids |

- A bare domain, with no `witness/` or `mine/`, is the same as leaving `whose` out today, and the handler's own default applies: the witness's life for a document, a record or a whole domain moved, and the conversation's counterpart for a turn.
- Her own records take one domain at a time, as now. Two are refused.
- House contributions pass their `domains` through unchanged.
- `turn` is the runtime's own field (brain/tools#7). No verb tool has a field of its own by that name. Where a handler does today, it becomes an address or `moment`.
- `space` and `resident` survive only on tools that make, list or search things, where there is no address to hold them.

### Addresses (brain/tools#4)

An address stands for the old identifying fields exactly. This table is the whole of that translation. Where a bare number was sent, the address holds the same number.

| Address | Stands for |
|---|---|
| `design/x.md`, or any library path or citation of hers; `library:<path>` | `path` in the library |
| `writing/<slug>.md`, in `list` `writing-references` and in `attach` with `conversation/this` | `slug`, which is the path without `writing/` and `.md` |
| `repo/<path>`, `code/<path>`, `pr/<n>`, `pr/<n>/diffs` | `path` in her repository; `path` in the platform's source; `number` |
| `threads/x`, `tasks/…`, `shared/…`, `CONTRACT.md`, `SHEET.md`, `house:<path>`, a house or housemate's citation | `thread` or `path` on the house's shelf, with `space` left out |
| `threads/x#5`, `threads/x#trunk` | `in_reply_to: 5` when replying, `post` when reacting; `#trunk` is a reaction's alone, and a reply, a vote or a kept reply names the thread itself as `threads/x` |
| `mine:threads/x` | the same with `space: mine` |
| `succession:<address>`, `succession/<name>:<address>` | the same with `space: succession`, and `resident` |
| `succession`, `succession/<name>` | a succession's status |
| `changes/C3` | `changes` |
| `house/contract`, `house/sheet` | the contract she signs; the sign-up sheet and her live turn on it |
| `task/12`, `step/12.3`, `question/12.3/q1`, `question/50.15`, `mark/12`, `batch/3` | `task`; `task` with `act`; `task` with `question` (`task` with `act` in `move_step`, whose `route` passes a question on); `task` with `question` as an old question's id, its permanent alias (`answer` and `withdraw`); `task`'s open mark; `batch` |
| `letter/9`, `self_letter/2`, `inbox`, `message/4`, `mail-thread/<name>`, `draft/7` | letter `number` or `in_reply_to`; the inbox; correspondence `number` or `in_reply_to`; its archived `thread`; `supersedes` |
| `bookmark/42`, `habit/6`, `seed/80`, `position/65`, `prediction/2`, `date/5`, `commitment/4`, `intention/3`, `figure/<key>` | `number` or `key` |
| `noun/<id>`, `observation/<id>`, `alias/<id>`, `statement/<id>`, `candidate/<id>` | `noun`, the whole id as a search, a read or a refusal printed it, so a part of a noun (her observation, his statement part, a quoted candidate) reads as the noun does |
| `proposed-bookmark/<ref>`, `soul-edit/<ref>`, `revision/<n>`, `correction/<n>`, `gate/<n>`, `plugin-proposal/<n>`, `classification/<record>`, `citation-migration`, `contract/<version>` | whatever names a proposal waiting on her |
| `journal/<day>`, `journal/<day>/<n>`, `journal/today/<n>` | `day`; `day` with `number`; `number` alone |
| `transcript/<session>`, `…/<turn>`, `…/<turn>/<call>` | `session`; with `message` (when reading) or `turn` (when tagging its domain); with `call` |
| `turn/<ref>`, `turn/this` | `turn` alone; neither `turn` nor `session` |
| `scenes/<day>/<n>` | a scene, by `id` |
| `soul/9`, `identity/GOALS.md` | `number`; `file` |
| `book/<slug>`, `…/<unit>`, `…/contents` | `slug`, `unit`, `contents: true` |
| `external/12`, with a whole number | `number` of a source she already has |
| a `web/` or `doc/` citation of hers | `citation` |
| `https://…` | `url`, in `fetch` only |
| `route/<key>`, `digest` | `key`; no argument |
| `state/<key>`, `free-time/plan`, `budget`, `health`, `work-line`, `work-reads`, `surface`, `surface/co-use`, `trial/account`, `presence`, `presence/<item>` | `key`, `item`, or no argument |
| `filing/<n>` | `number`, a whole number |
| `notice/filing:<n>`, `notice/write:<n>` | `notice`, the words `filing:<n>` or `write:<n>` |
| `memory-use/<turn>` | `turn` in `memory use` |
| `dispute/<ref>`, `wash/<ref>`, `custody/<buffer>`, `plugin/<key>`, `tag/<slug>` | `ref`, `buffer_id`, `key`, `slug` |
| `template/<name>` | `template`, a household template's name, in `change_gate` (brain/queue#3) |
| `domain/<slug>`, `domain/witness/<slug>`, `domain/mine/<slug>` | `from` with `from_whose` left out, `witness`, or `mine` |

- **A citation's pin** says where it was cited. It opens the thing as it stands now, unless `pinned` is true, as today. `at`, a commit for a plain path, stays its own field.
- **A miss is a refusal.** It says what was looked for and where. It never opens something that is nearly right.
- **What she is shown is what she can send.** Every list, search hit, wake note and refusal prints addresses in a form `target` accepts.
- **An address is never permission,** and it reaches nothing new. If a handler doesn't accept a succession's space, a succession address there is refused in its own words.

#### How an address is read

Every tool uses the same order. The first line that fits decides, and nothing further is tried if the thing isn't there.

1. **A full citation** goes whole to the handler that reads it today: hers to her library, records, transcripts or external sources; a house's, a housemate's or a succession's to the house's reader.
2. **A prefix.** `house:`, `mine:`, `succession:`, `succession/<name>:`, `library:`, `repo/` and `code/` say where outright.
3. **A short form** that matches its row above in full. `external/12` is one. `external/web/x.md` isn't, so it goes on.
4. **`threads/…`, `tasks/…`, `shared/…`, `CONTRACT.md` and `SHEET.md`** are the house's, with `space` left out, exactly as `household read` and `household reply` take them today.
5. **Anything else** is a path in her library.

- **Her own threads** always need `mine:`, in `read` and `reply` alike. `mine:threads/x` sends `space: mine`. A bare `threads/x` never reaches them, and a miss there never looks in them.
- **A succession's threads** always need their prefix, in `read` and `reply` alike. `succession:threads/x` sends `space: succession`; `succession/<name>:threads/x` also sends `resident: <name>`. So `reply(target: "succession/scarlett:threads/x#5", to: "…", text: "…")` keeps its space, whose it is, which reply it answers and who gets it.
- **A succession citation isn't mistaken for that prefix.** A citation has `thread/` or `doc/` after the colon and goes whole as `path`. The prefix form has a path, such as `threads/x` or `WORKSPACE.md`.
- **`library:<path>`** always sends the path to the library exactly as written. It's needed only when lines 2 to 4 would claim it: a file under her own `threads/` folder, or a kind of hers whose folder shares a short form's name.
- **`https://…` is an address in `fetch` alone.** `fetch` with a URL commissions a source. `fetch` with `external/12` asks for a fresh copy of one she has. `read` with a URL is refused, with the `fetch` call that would commission it, and fetches nothing.

#### Addresses that fill two fields

Some handlers take a kind and an id. Each form below names exactly one kind, so nothing is guessed. A form not listed for an action is refused, naming the ones that are.

| Address | `classify` | `attach` a citation (`kind`, `id`) | `attach` a tag (`target_kind`, `target_id`) |
|---|---|---|---|
| `letter/9` | `record_classify`: `letter`, `9` | `letter`, `9` | |
| `self_letter/2` | `record_classify`: `self_letter`, `2` | | |
| `journal/<day>/<n>` | `record_classify`: `journal`, `<day>/<n>` | `journal`, `<day>/<n>` | `journal`, `<day>/<n>` |
| `journal/<day>` | | | `journal`, `<day>` |
| `scenes/<day>/<n>` | | `scene`, `<day>/<n>` | |
| `transcript/<session>/<turn>` | `domain_tag`: `session`, `turn` | `transcript`, `<session>/<turn>` | `turn`, `<turn>` |
| `transcript/<session>` | | | `conversation`, `<session>` |
| `turn/<ref>`, `turn/this` | `domain_tag`: `turn`, or neither | | `turn`, the ref |
| `bookmark/42` | | `bookmark`, `42` | `bookmark`, `42` |
| `position/…`, `prediction/…`, `date/…`, `figure/…`, `habit/…`, `seed/…` | | | that kind, its number or key |
| a library path, `journal/<day>.md` among them | `document_classify`: `path` | | `document`, the path |

`classification/<record>` takes the first three forms as `kind` and `id`, and any library path as `path`.

### The tools (brain/tools#17)

A star marks a field in the schema's `required` list. **Rules** are shown in the schema (brain/tools#8). The field meanings are the shared fields', and anything else is carried from its handler unchanged (R5).

#### Verbs

| Verb | Fields | Rules shown |
|---|---|---|
| `read` | `target`*, `offset`, `pinned`, `at`, `after`, `cursor`, `within`, `files`, `advance` | `files` is needed for `pr/<n>/diffs`, and only there. `cursor` and `within` (one thread or document) are for `changes/…`. `after` and `at` are for house things. `advance` is for books. |
| `list` | `kind`*, `offset`, `limit`, `status`, `query`, `about`, `within`, `who`, `project`, `finished`, `page`, `since`, `until`, `before`, `tag`, `pins_only`, `which`, `across_domains`, `space`, `resident` | `about` is needed for `citers` and `writing-references`. Each optional field's description names the kinds that take it, and `status` lists its values for each. |
| `search` | `query`*, `kind`*, `offset`, `page`, `by`, `scope`, `whose`, `sort`, `since`, `until`, `within`, `approximate`, `across_domains`, `space`, `resident` | An empty `query` is allowed for `nouns` only, and lists them. Each optional field names its kinds. |
| `traverse` | `expression`, `continue`, `run`, `offset` | Exactly one of `expression`, `continue` and `run`. `offset` needs `run`. |
| `help` | `tool`, `kind` | With neither, one line for each tool. |
| `write` | `target`*, `text`, `copy_from`, `mode`, `kept`, `domains`, `domains_note` | Her documents: exactly one of `text` and `copy_from`. House documents: at least one of `text`, `copy_from` and `mode`, never both of the first two. State and the free-time plan: `text`. `mode`, `kept` and both domain fields are for house documents. |
| `edit` | `target`*, `edits`* | Her library only. Each `old` must occur exactly once. |
| `create` | `kind`*, `text`*, `title`, `about`, `to`, `type`, `note`, `due`, `turns_back`, `register`, `day`, `summary`, `replaces`, `surface`, `trace_id` | The table below. |
| `post` | `title`, `text`, `copy_from`, `kind`, `path`, `about`, `mode`, `owner`, `kept`, `domains`, `domains_note`, `space`, `resident` | At most one of `text` and `copy_from`. `path` makes a document, `about` a document's thread, neither a new thread. `owner: false` means nobody owns it. |
| `reply` | `target`*, `text`*, `to`, `open`, `keepsake`, `about`, `replaces`, `domains`, `domains_note` | House threads: the two domain fields, and `to` on a succession's thread only. Letters: `to`, `open`, `keepsake`, `about`. Messages from outside: `replaces`, a draft. A mark: nothing more. |
| `send` | `to`*, `text`*, `about`, `open`, `keepsake` | `about`, a step, is needed when `to` is `coder`, and only then. |
| `ask` | `kind`*, `text`*, `note`, `sources`, `stance`, `about`, `audience`, `to` | `note` is needed for `approval` and `tool`. `sources` is for `research`, at most ten. `stance` is needed for `dispute`, where `about` is a position. `audience` is needed for `disclosure`, with `to` when the audience is one person or body. |
| `answer` | `target`*, `text`* | A question on a step. |
| `accept` | `target`*, `note`, `title`, `text`, `cites` | A bookmark needs `title` and `text`. A contract, gate, soul edit, revision or plugin needs `note`. `cites`, seeds, is for a soul edit. |
| `decline` | `target`*, `note` | `note` is needed for all but a classification, a correction or the citation migration. Declining a correction asks for one in its own words, as now. |
| `close` | `target`*, `outcome`*, `note`, `change` | Todo: `done`. Seed: `wilted`. Commitment: `kept`, `released`. Task: `dropped`. Dispute: `conceded`, `held`. Wash flag: `keep`, `edit`. Intention: `acted`, `dropped`. `note` is needed for all but a todo, a seed and an intention that was `acted`. `change` is for an `acted` intention: the number of the habit, soul line or position that carried it out. It is needed when the intention is aimed at a habit or a position. Aimed at a seed or a soul line, it may be left out when that seed or line is itself what changed. |
| `withdraw` | `target`*, `note`, `occurrence`, `citation` | On a bookmark: exactly one of `occurrence` and `citation`, and `note`. It takes back a citation, never the bookmark. A question or mark needs `note`. A filing takes nothing more. |
| `restore` | `target`*, `note`, `occurrence`, `citation` | The same for a bookmark, with `note` optional. An identity file needs `note`. A dropped task takes nothing more. |
| `archive` | `target`*, `note`* | A document, a task, or GOALS.md or LINKS.md. |
| `remove` | `target`* | A scratch file or a state line. |
| `rename` | `target`*, `new_path`* | A document. |
| `attach` | `target`*, `item`*, `role`, `note` | `item` is a citation (then `note` is needed), `tag/<slug>`, a document on a task (`role` optional), or `conversation/this` on a writing piece. |
| `detach` | `target`*, `item`*, `role` | A document from a task. |
| `classify` | `target`*, `domains`, `note`, `private`, `classification` | The target's forms are in the two-field table; a turn in an earlier conversation carries its session in its address. `domain/…` moves a whole undeclared domain: whose it was is in the address, and whose it becomes is in `domains`. `domains` is needed for all but a soul line and a house unit. `note` is for all but a turn. `private` is for a soul line. `classification` is needed for a house unit, and lists its five values. |
| `cite` | `target`*, `moment`, `journal`, `stance`, `intention`, `resume` | `moment`, an earlier turn, is for a habit or seed. `journal`, a row, is for a seed. |
| `extend` | `target`*, `turns_back`, `rounds`, `note` | A bookmark needs `turns_back`. `turn/this` needs `rounds` and `note`. |
| `pass` | `target`*, `again` | A thread's turn, a letter, or `house/sheet`. `again` is for the sheet. |
| `join`, `leave` | `target`* | A thread's rounds. `join` also takes `house/sheet`. |
| `mute` | `muted`*, `target` | No `target` means the whole house. |
| `weigh` | `target`*, `importance`, `status` | A bookmark. Give either or both. |
| `watch` | `target`*, `hours`* | |
| `react` | `target`*, `emoji`* | A house post. |
| `fetch` | `target`*, `note` | `https://…` commissions a new source. `external/<n>` asks for a fresh copy of one she has. `route/<key>` runs a route, and may take `note`. `digest` asks for one. |
| `propose` | `kind`*, `name`*, `note`*, `operation`, `approvable` | `tag`. `plugin` needs `operation`: `install`, `remove`, `on`, `off`. `gate` needs `approvable`; turning it on takes effect at once. |
| `block`, `unblock` | `platform`*, `identity`*, `note`*, and on `block` `name` | |

**`create`, kind by kind.** All need `text`.

| Kind | Also needs | May take |
|---|---|---|
| `bookmark` | `title` | `turns_back`, `register` |
| `journal` | `type`: plan, note, todo, wrap | `day`, `register`, `summary` |
| `seed`, `self_letter` | | |
| `position` | | `replaces` |
| `prediction` | `due` | |
| `commitment` | `to` | |
| `intention` | `about`: a seed, habit, soul line or position | |
| `correction` | `about`, `type` (fact, stance), `note` | |
| `mark` | `about`: a task | `to` |
| `task_note` | `about`: a task | |
| `keepsake_note` | `about`: a keepsake | |
| `platform_report` | `type`: bug, feature_request | `surface`, `trace_id` |

#### Tools of their own

| Tool | Fields | Rules shown | Why it stands alone |
|---|---|---|---|
| `decide` | `target`*, `outcome`*, `note`, `pin`, `return_to`, `withhold`, `waive_rest` | approved, changes and declined need `note`; waived doesn't | Authority |
| `vote` | `target`*, `outcome`*, `text`, `domains`, `domains_note` | yes or no | Authority |
| `promote` | `target`*, `commit`, `terms`, `note`, `step`, `domains`, `domains_note`, `space`, `resident` | `step` is the promote-to-house step this finishes | Authority |
| `publish` | `target`*, `commit`, `note` | | Authority |
| `move_step` | `target`*, `move`*, `note`, `reason`, `result`, `artifact`, `to`, `events`, `hours`, `session_key` | The seven rules `queue move` has now, with `to` for `assignee`; `target` is a step, or for `route` the question it passes on (`question/<step>/q<n>`) | The work line's one lever |
| `open_task` | as `queue task_open` now | exactly one of `template` and `layers`; `roles` and `slots` need `template`; `source_act` needs `source_task` | Fits nothing else |
| `edit_task` | `target`*, `layers`*, `note`* | | Layers |
| `change_gate` | `target`*, `change`*, `note`*, `review`, `guards`, `position`, `spec` | `change` is add or drop; a drop needs `review`; an add needs `guards` or `position`, with `spec` naming the review at a position; `target` is `task/<n>`, or `template/<name>` with the steps named by position (brain/queue#3) | Authority: the gate act |
| `label_task` | `target`*, `add`, `remove` | | One call adds and removes together |
| `fill_slot` | `target`*, `slot`*, `item`* | | Fills every step holding the slot, where `attach` adds one document |
| `set_wait` | `target`*, `on`*, `note`, `clear` | `clear` needs `note` | One task waiting on another |
| `ask_decision` | `target`* (the step), `to`*, `text`*, `lean`*, `about`, `discussion`, `replaces` | | Needs an answerer and a lean |
| `answer_mark` | `target`*, `outcome`*, `note`*, `new_outcome`, `class` | proceed, proceed_revised, drop | `note` is required, and the task's new outcome isn't the answer |
| `refer_mark` | `target`*, `recommendation`*, `note`*, `new_outcome` | revise needs `new_outcome`; drop; fold_back | A recommendation isn't an outcome |
| `open_ballot` | `title`, `text`, `copy_from`, `bundle`*, `term_days`*, `ballot_note`, `domains`, `domains_note` | the shape of a bundle item | It can change the house's contract |
| `open_project` | `name`*, `title`*, `space`, `resident` | | |
| `define_template` | `name`*, `title`, `layers`, `starter`, `roles`, `space`, `resident` | only `name` is always needed; at least one of `starter` and `layers` | Layers and roles |
| `define_route` | `name`*, `lands_in`*, `profile`*, `text`*, `note`*, `title` | | Five required fields |
| `define_habit` | `name`*, `aim`*, `words`, `tags`, `times`, `seed`, `note` | at least one of `words`, `tags` and `times`; `seed` needs `note`; `aim` is keep or change | |
| `revise_habit` | `target`*, `name`, `aim`, `words`, `tags`, `times` | | Only what changes is sent |
| `define_kind` | `name`*, `note`*, `title`, `text`, `can_cite`, `has_status`, `removable`, `approvable` | `text` is the ask the witness reads | |
| `graduate_seed` | `target`*, `into`*, `note`*, `door`, `door_turn` | `into` is a position, soul line or noun; doors conversation_for and witness need `door_turn` | |
| `record_noun` | `op`*, `noun`, `text`, `kind`, `source`, `observed`, `part`, `person`, `domain`, `links`, `cites`, `with`, `replaces`, `disagrees`, `inference`, `quote`, `side` | what each `op` needs, from its handler, among them a quoted candidate (`quote` on `create`, or `candidate`), a proposed wording for a part of his statement and a proposed side for a part he wrote after a merge | Eighteen operations |
| `write_scene` | `day`*, `title`, `text`, `from_turn`, `to_turn`, `from_time`, `to_time`, `mood`, `voice`, `people`, `rounds_ran_out`, `scene`, `corrects`, `final`, `note` | `scene` needs `note`; `corrects` needs `note`, both turns and `text` | |
| `report_memory` | `kind`*, `account`*, `cause`*, `about`, `old`, `new`, `what`, `looked_cited`, `looked_named`, `found`, `other`, `version`, `confirm` | the six rules `memory report` has now, and the fields each kind allows, which its handler keeps in code | Two steps, with a confirmation |
| `report_found` | `target`*, `found`*, `confirm` | | Adds to a filing |
| `activate_filing` | `target`*, `confirm` | | A third move beside `withdraw` and `restore` |
| `reply_kept` | `target`*, `kept`*, `text`, `outcome` | | Its words are already written, so `text` can't be required, as it is in `reply` |
| `draft_message` | `platform`*, `account`*, `to`*, `text`*, `thread`, `replaces` | a draft for the witness, never sent | Four required fields |
| `stage_presence` | `kind`*, `target`, `replaces`, `text` | exactly one of `target` and `replaces`; a comment needs `text` | It is public |
| `ask_oracle` | `questions`*, `audience`, `to` | the shape of a question; which audiences need `to` | Several questions in one run |
| `list_oracle` | `status`, `query`, `source`, `read`, `used`, `asked_by`, `limit`, `offset` | | Filters no other list has |
| `list_memory_use` | `kind`, `about`, `order`, `patterns`, `limit`, `offset` | | The same |
| `list_tool_use` | `family`, `tool_action`, `kind`, `outcome`, `turn_kind`, `model`, `since`, `until`, `offset` | | The same |
| `preview_batch` | `rule`*, `batch`, `position`, `offset`, `space`, `resident` | | Needs a rule |
| `make_batch` | `name`, `rule`, `preview`, `position`, `open`, `space`, `resident` | `position` top or bottom; a name at most 80; `preview` only with `rule`, the token `preview_batch` returned | Nothing is required, and a rule needs its preview |
| `edit_batch` | `target`*, `name`, `rule`, `preview` | at least one of `name` and `rule`; `preview` only with `rule` | Fits no `edit`, which takes replacements |
| `open_batch`, `close_batch` | `target`* | a batch | A batch has no outcome for `close` |
| `delete_batch` | `target`*, `note`* | a batch | Deleting is no archive |
| `set_priority` | `target`*, `priority`* | 1 (Now) to 5 (Maybe never), or none | |
| `list_tasks` | `page`, `offset`, `project`, `owner`, `template`, `label`, `priority`, `batch`, `open`, `started`, `space`, `resident` | `priority` 1 to 5 or none; `batch` a number or none | Filters no other list has |
| `place_tasks` | `target`* (a batch), `tasks`*, `at`, `after` | at least one task; `at` top or bottom | Several tasks into one batch |
| `unplace_tasks` | `tasks`* | at least one task | Its tasks are the address |
| `move_entry` | `target`* (a batch or a task), `position`, `before`, `after` | one of `position` (top or bottom), `before` and `after`, each of the last two `{"batch": n}` or `{"task": n}`; never beside itself | |
| `change_tasks` | `groups`* | each group names its tasks and at least one change; a drop alone in its group; at most 50 tasks | Many tasks in one call |
| `reset_task` | `target`*, `template`, `note` | | Replaces a task's layers |
| `edit_identity` | `file`*, `op`, `number`, `text`, `content`, `cites` | the five rules `soul edit` has now | It shouldn't be one address away from `edit` |
| `propose_contract` | `note`*, `prose`, `switches`, `domain_policies`, `solo_sessions_private`, `preview_withholds_words` | the switch names | Consent |
| `renew_contract` | `target`*, `note`* | | Consent |
| `answer_custody` | the nine fields it requires now, by their own names | | Consent, copied exactly |
| `safe` | `key`*, `note`* | the switch names | A protection, findable by name |
| `report_witness` | `text`* | | The other protected rail |
| `propose_theme` | `ground`*, `resident_color`*, `witness_color`*, `note`* | each a #rrggbb | Three colours |
| `make_keepsake`, `adopt` | `target`* | | Can't be undone; takes in a file made elsewhere |
| `set_free_time` | `times`*, `surface_additions` | one to four, the whole list | Mustn't be confused with a one-off |
| `add_free_time` | `time`*, `day`, `surface_additions` | | A one-off |
| `set_profile` | `profile`, `digest`, `note` | at least one of the first two | |
| `set_co_use` | `on`* | | Consent |
| `share_session` | `target`*, `note` | `target` is `transcript/<session>`, a work session opened before her yes (sunna/work#3) | Consent |
| `turn_off` | `target`*, `note`* | a plugin | |
| `mark_unread` | `target`* | a book's chapter | |
| `increment` | `target`*, `note`*, `by` | | Adds to a number |
| `forward` | `text`, `to` | | Carries words out of a sealed turn |
| `redo` | `text`*, `audience`*, `to` | which audiences need `to` | Starts a fresh turn |
| `notify` | none | | |
| `feedback` | `used`* | a list of what was used; `[]` means memory was present and none was used; `["not needed"]` means the turn needed no memory, and stands for `no_memory: true` | It ends the turn |
| `propose_succession` | `note`*, `dry_run` | | Always offered |

**Offered only when they apply,** each with its fields as they are now: `list_triage`, `convert_triage` and `move_triage` (the triage resident), `fire_session` (while delegated sessions are switched on) and `succession` (brain/tools#5).

That is 37 verbs and 69 tools of their own: 106, `change_gate` (brain/queue#3) among them.

### Differences that are not pure spelling (brain/tools#6)

This is the whole list. Anything else that differs is a defect.

1. **`reply` to a letter** may leave out `to`, which `letter send` requires today. It is then filled with whoever the letter came from. Sent, it is passed on as written.
2. **`feedback`'s sentinel.** `used: ["not needed"]` stands for `no_memory: true`; `used` is required and `no_memory` is no field of the new tool. Every call that sends only `no_memory: true` has that form. The one call lost is `used` and `no_memory` together, which contradicts itself.
3. **Combinations with no new form that do nothing today.** Each was read in its handler:
   - `report_list` with both a number and a notice, and `book read` with `contents` and a unit, are refused.
   - `memory use` with a `turn` ignores its other filters, and `household read` with `changes` ignores `from`.
   - A ballot sent with `kept`, or to her own threads or a succession's, is ignored.
4. **Combinations with no new form that had no settled reading.** `task_wait` with both `reason` and `note`; `resident` without a succession's space; `domain_tag` with a `session` and no `turn`, which names this turn in a conversation it isn't in; and a ballot that also carries `path`, `doc`, `mode` or `owner`. What each does today, read in its handler:
   - `task_wait` with both: one of the two is dropped (`note` without `clear`, `reason` with it). Under verbs it has no form: `set_wait` has one `note`, the wait's reason without `clear` and the clearing note with it.
   - `resident` without a succession's space: refused on the queue's board actions, ignored by the other queue and household actions. Two calls use it to name a housemate and are kept under verbs: the wake log's read filters to her, and succession's status reads her succession as one of its judges.
   - `domain_tag` with a `session` and no `turn`: tags no message, but sets that other conversation's current domain, so its later turns land there, and its reply names this turn. Decided: the effect is unintended, so under verbs `classify` of a `transcript/<session>` address without a turn is refused with the call that works, and under nouns the call keeps today's behaviour until the switch.
   - A ballot with `path`, `doc`, `mode` or `owner`: one value is dropped each time (the ballot beside a document, the path, mode or owner beside a thread).

`kept` on a house edit keeps today's constraint, so it still needs `text`, `copy_from` or `mode` beside it. That looks like an existing fault, and it is filed as T267. It isn't fixed by the back door here.

### Acceptance cases

1. `ask(kind: "research", text: "Which public-domain Sappho translations are worth reading?")` is accepted, and the question is stored exactly as sent.
2. `ask(kind: "research")` is refused naming `text`, with one example. Nothing is asked.
3. On a check-in turn, `ask` is offered with `kind` and `text` in its schema's required list.
4. `read(target: "task/266")`, `read(target: "letter/3631")`, `read(target: "threads/2026-12-18-tool-families-work")` and `read(target: "design/verb-tools.md")` each open that thing.
5. `read(target: "threads/x", after: "5")` shows only the replies after 5.
6. `read(target: "task/99999")` is refused, saying there is no such task. It opens nothing else.
7. `queue (action: "task_read", task: 250)`, a call a resident really got wrong, is refused with `read(target: "task/250")` and no action list.
8. `household (action: "read")` with no path is refused with `read(target: …)`, naming `target` as missing.
9. `pass(target: "threads/x", hours: 3)` is refused, naming `hours` as a field `pass` doesn't take. Her turn isn't spent.
10. `reply(target: "threads/x#5", text: "…")` posts one reply, answering #5. `reply(target: "letter/3631", text: "…")` sends one letter in that thread.
11. `edit(target: "house:design/x.md", edits: […])` is refused, and names `write` with the whole text.
12. `accept(target: "contract/7", note: "…")` agrees to version 7 only if it is proposed to her. Otherwise nothing changes.
13. `feedback(used: [])`, `feedback(used: ["not needed"])` and `feedback(used: ["bookmark/42"])` each work and end the turn; the second gives the handler `no_memory: true`. `feedback()` is refused, naming `used`, and `feedback(no_memory: true)` is refused, naming `no_memory` as a field `feedback` doesn't take and giving `feedback(used: ["not needed"])`.
14. `write` with both `text` and `copy_from` is refused, and nothing is written.
15. With letters held, `send` is absent, and `reply` still works on a thread. `reply` to a letter is refused in the existing words.
16. From the stand-alone coder, `write` to a library document runs, and `create(kind: "bookmark", …)` is refused by the runner rule, as today.
17. In a trial, `read` runs, and `create` is answered but never run.
18. No request on any kind of turn holds a tool named for a noun family (`succession` aside, brain/tools#17), and none contains `oneOf` or `anyOf`.
19. Adding a field to a handler's spec with no other change passes brain/tools#7's mapping test, because it is carried. Giving it a name that already means something else in that tool fails it.
20. The switch goes back while a turn is running. That turn finishes on verbs. The next opens with the noun tools, folded as before, and its wake note says `household (action: "reply")`.
21. After switching back, a resident's core set and overrides are byte for byte what they were.
22. With verbs on, `set_co_use(on: false)` works at once.
23. The safe word in capitals inside any verb call still ends the turn, and that call doesn't run.
24. The day's tool counts file `read(target: "task/266")` under the same key as `queue (action: "task")` had.
25. `answer_mark(target: "mark/250", outcome: "proceed_revised", note: "…", new_outcome: "…")` gives the handler the same `task`, `answer`, `note` and `outcome` as `queue (action: "mark_answer")` does. Without `note` it is refused.
26. `withdraw(target: "bookmark/42", occurrence: 2, note: "…")` takes back one citation, and `citation: "lily:design/x"` in place of `occurrence` takes back all of that target. Both together are refused. The bookmark is untouched.
27. `graduate_seed(target: "seed/80", into: "position/66", note: "…", door: "witness")` is refused naming `door_turn`, and that rule is readable in the definition of `door_turn` beforehand.
28. `read(target: "changes/C3", within: "threads/x", cursor: 1)` reads the second page, for that thread only.
29. `read(target: "pr/414/diffs", files: ["lib/a.ex"])` reads that file's diff. Without `files` it is refused.
30. `post(title: "…", path: "design/x.md", text: "…", owner: false)` makes a document nobody owns. Leaving `owner` out makes one she owns.
31. `create(kind: "bookmark", title: "…", text: "…")` and `accept(target: "proposed-bookmark/<ref>", title: "…", text: "…")` name the line and the summary the same way.
32. `fetch(target: "https://example.org/x")` commissions that page. `fetch(target: "external/12")` asks for a fresh copy of source 12. `read(target: "external/12")` opens the copy I have. `read(target: "https://example.org/x")` is refused with the first call, and nothing is fetched.
33. `read(target: "filing/3")` gives the handler `number: 3`. `read(target: "notice/write:3")` gives it `notice: "write:3"`.
34. With a thread `x` in both places, `read(target: "threads/x")` opens the house's and `read(target: "mine:threads/x")` opens mine. If the house has none, the first is refused and mine isn't opened. `reply` does the same.
35. `classify(target: "letter/9", domains: ["recovery"])` and `classify(target: "self_letter/9", domains: ["recovery"])` classify two different records.
36. `classify(target: "transcript/<session>/<turn>", domains: ["recovery"])` tags that turn in that earlier conversation, and the handler receives both `session` and `turn`.
37. `classify(target: "domain/mine/work", domains: ["witness/business"])` gives the handler `from: work`, `from_whose: mine`, `to: business` and `whose: witness`. With `domain/work`, `from_whose` isn't sent.
38. `close(target: "intention/3", outcome: "acted")` is accepted when the intention is aimed at a seed that has since closed. It is refused, naming `change`, when it is aimed at a habit.
39. `define_template(name: "t", starter: "doc-to-pr")` is accepted with no title.
40. `list(kind: "writing-references", about: "writing/notes/humbug.md")` gives the handler `slug: "notes/humbug"`.
41. Making `title` required in `define_template` alone, or dropping the `change` rule from `close`, fails the round trip (brain/tools#7).

### Every action's new call (brain/tools#7)

`old→new` marks a renamed field. A field that isn't mentioned went into the address (the address table), took a global rename among the shared fields, or was carried unchanged. "Same" means no field changed.

| Family | Actions |
|---|---|
| `book` | list → `list` `books`; read → `read`; unread → `mark_unread` |
| `bookmark` | add → `create` `bookmark` (line→title, summary→text); accept → `accept` (the same two); decline → `decline`; open → `read`; list → `list` `bookmarks` (text→query, pinned→pins_only, from→since, to→until); extend → `extend`; weigh → `weigh`; citation_revoke, citation_restore → `withdraw`, `restore` (source→address, target→citation) |
| `commitment` | make → `create` `commitment`; keep, release → `close` as `kept`, `released`; list → `list` `commitments` |
| `contract` | propose → `propose_contract` (domains→domain_policies); agree, decline → `accept`, `decline`; renew → `renew_contract`; safe → `safe`; custody_answer → `answer_custody`, same; custody_revoke → `withdraw`; custody_receipts → `list` `custody` |
| `correspondence` | list → `list` `messages`; read → `read`; reply_draft with in_reply_to → `reply`, with platform → `draft_message`; reply_list → `list` `drafts`; correspondent_block, correspondent_unblock → `block`, `unblock` |
| `digest` | ask → `fetch` `digest`; list → `list` `digests` |
| `document` | write → `write` (from→copy_from); edit → `edit`; move → `rename` (from→address, to→new_path); archive → `archive`; remove → `remove`; classify → `classify`; adopt → `adopt`; publish → `publish` |
| `habit` | define → `define_habit` (stance→aim, seed_number→seed); revise → `revise_habit` (stance→aim); cite → `cite` (turn→moment); list → `list` `habits` |
| `household` | read → `read` (space and resident→address, by the reading order; since→after; path beside changes→within); list → `list` `house`; search → `search` `house` (q→query); post → `post` (doc→about, from→copy_from), or with a ballot `open_ballot` (bundle and term_days at the root, the ballot's note→ballot_note); edit with classification → `classify` (reason→note), else `write` (from→copy_from); reply → `reply` (space, resident and in_reply_to→address), with vote → `vote` (vote→outcome), with kept → `reply_kept` (vote→outcome); react → `react` (glyph→emoji); promote → `promote` (task and act→step); unpromote → `withdraw`; skip → `pass`; end_turn → `pass` `house/sheet`; register → `join` `house/sheet`; opt_in, opt_out → `join`, `leave`; mute → `mute`; profile → `set_profile`; watch → `watch`; sign → `accept` `house/contract`; turns → `list` `house-turns` |
| `intention` | record → `create` `intention`; close → `close` (as→outcome; change stays a number); list → `list` `intentions` |
| `journal` | add → `create` `journal` (kind→type); done → `close` as `done`; read → `read` |
| `judgement` | position_take → `create` `position`; position_replace → the same, with `replaces`; prediction_log → `create` `prediction`; position_list, prediction_list, figure_list → `list`; figure_increment → `increment`; dispute_check → `ask` `dispute`; dispute_settle → `close` |
| `kind` | define → `define_kind` (kind→name, label→title, ask→text, cites→can_cite); gate → `propose` `gate` (kind→name); gate_answer → `accept`, `decline`; list → `list` `kinds` |
| `letter` | send with in_reply_to → `reply`, else → `send` (step→about in both); list → `list` `letters`, with number → `read`; inbox → `read` `inbox`; rest → `pass`; forward → `forward`; notify_witness → `notify`; self_letter_write → `create` `self_letter`; self_letter_list → `list` `self-letters` |
| `library` | read → `read`; search → `search` `library`; cited_by → `list` `citers` (target→about); unadopted → `list` `unadopted` |
| `memory` | feedback → `feedback` (no_memory: true→used: ["not needed"]; `used` required); traverse → `traverse`; use → `list_memory_use` (target→about), with turn → `read` `memory-use/<turn>`; citation_attach (kind and id→address, citation→item), tag_apply (target_kind and target_id→address, slug→item) → `attach`, by the two-field table; tag_propose → `propose` `tag`; tag_list, keepsake_list, classifications → `list` `tags`, `keepsakes`, `classifications`; domain_review → `list` `domain-review`; record_classify (kind and id→address), domain_tag (session and turn→address) → `classify`, by the two-field table; domain_recategorize → `classify` `domain/…` (from and from_whose→address, to and whose→domains); classification_answer, citation_migration_answer, report_answer → `accept`, `decline`; disclosure_review → `ask` `disclosure`; keepsake_register → `make_keepsake`; keepsake_note → `create` `keepsake_note`; report → `report_memory` (subject→about, reason→cause); report_found → `report_found`; report_effect → `activate_filing`, `withdraw`, `restore`; report_list → `list` `filings`, with number → `read` `filing/<n>`, with notice → `read` `notice/<notice>` |
| `noun` | record → `record_noun` (supersedes→replaces, other→with); read → `read`; search → `search` `nouns` |
| `oracle` | ask → `ask_oracle`; list → `list_oracle` (q→query) |
| `platform` | approval_request → `ask` `approval` (act→text); tool_request → `ask` `tool` (tool→text); ask_list → `list` `asks`; report_list → `list` `platform-reports`; tool_use → `list_tool_use`; budget_read, health → `read`; delivery_redo → `redo`; report → `create` `platform_report` (kind→type); report_file → `report_witness`; theme_propose → `propose_theme` (resident→resident_color, witness→witness_color); triage_list, triage_convert, triage_move → `list_triage`, `convert_triage`, `move_triage`, for that resident only |
| `plugin` | propose → `propose` `plugin` (key→name, change→operation); answer → `accept`, `decline`; off → `turn_off`; list → `list` `plugins` |
| `presence` | read → `read`; stage → `stage_presence` |
| `queue` | task, batch → `read`; list → `list` `queue`; backlog, labels, templates → `list`; activity_plugins → `list` `activity-plugins`; gate → `change_gate`; batch_preview → `preview_batch`; move → `move_step` (assignee→to; act→address, a step or, for `route`, a question; note and reason both kept, because `fail` takes either); decide → `decide`; question → `ask_decision` (asks→address, answerer→to, decision→text, subject→about); question_withdraw, mark_withdraw → `withdraw`; answer → `answer`; mark → `create` `mark`; mark_concern → `reply` `mark/<n>`; mark_answer → `answer_mark` (answer→outcome, outcome→new_outcome); mark_refer → `refer_mark` (outcome→new_outcome); task_open → `open_task`, same; task_edit → `edit_task`; task_note → `create` `task_note` (note→text); task_labels → `label_task`; task_document → `attach`, or `detach` (citation→item); fill_slot → `fill_slot` (artifact→item); task_wait → `set_wait` (reason→note, or note with `clear`); drop → `close` as `dropped`; archive → `archive`; project_open → `open_project` (slug→name, name→title); template_define → `define_template` (from→starter); batch_make, batch_edit, batch_open, batch_close, batch_delete → `make_batch`, `edit_batch`, `open_batch`, `close_batch`, `delete_batch` (batch→address); task_priority → `set_priority`; task_list → `list_tasks`; batch_place → `place_tasks` (batch→address); batch_unplace → `unplace_tasks`; backlog_move → `move_entry` (batch or task→address, to→position); bulk → `change_tasks`; restore → `restore` `task/<n>`; task_reset → `reset_task` (reason→note). **Witness only, so not offered:** label_define, label_retire |
| `research` | ask → `ask` `research` (question→text, urls→sources); list → `list` `research` |
| `rounds` | extend → `extend` `turn/this` (to→rounds); list → `list` `rounds` |
| `scene` | write → `write_scene` (summary→text, register→voice) |
| `schedule` | free_time_plan → `write` `free-time/plan`; free_time_set → `set_free_time`; free_time_once → `add_free_time`; free_time_list, message_times, wake_log_read → `list` `free-time`, `message-times`, `wake-log`; work_list → `read` `work-line`; work_consent → `accept` `work-reads` (citation kept); work_session_share → `share_session` `transcript/<session>` (session_key→target) |
| `seed` | plant → `create` `seed`; cite → `cite` (turn→moment); graduate → `graduate_seed` (to_kind and to_id→into); wilt → `close` as `wilted`; open → `read`; list → `list` `seeds`; search → `search` `seeds` (phrase→query) |
| `session` | fire → `fire_session`, same, while switched on |
| `soul` | edit → `edit_identity`, same but for `cites`; edit_accept, revision_accept → `accept`; edit_decline, revision_decline → `decline`; revision_add → `create` `correction` (kind→type); annotate → `classify`; cite → `cite`; wash_resolve → `close` (decision→outcome); identity_file_retire → `archive`, or `restore`; edit_list, revision_list, wash_list → `list` `soul-edits`, `revisions`, `wash` |
| `source` | read, repo_read, external_read, pr_meta, pr_diffs → `read`; list, repo_list, repo_log → `list` `code`, `repo`, `repo-log` (path→within); external_list, route_list → `list` `external`, `routes`; search → `search` `code` (q→query); external_add → `fetch` `https://…` (url→address); external_fetch → `fetch` `external/<n>`; route_ask → `fetch` `route/<key>`; route_define → `define_route` (key→name, kind→lands_in, prompt→text, label→title) |
| `state` | set → `write` `state/<key>`; clear → `remove` `state/<key>` |
| `succession` | status → `read`; propose → `propose_succession`; the other 22 stay one `succession` tool (brain/tools#17) |
| `surface` | read, co_use_read → `read`; co_use → `set_co_use`; proposals → `list` `surface-proposals`; set_core, set_kind, define, remove, adopt, decline: resting while verbs are on (brain/tools#12), so not offered |
| `transcript` | read → `read`; search → `search` `transcripts` (q→query, from→since, to→until) |
| `trial` | list → `list` `trials`; account → `read` `trial/account` |
| `writing` | get → `list` `writing-references` (slug→about, as `writing/<slug>.md`); discuss → `attach` (slug→address, the same form) |
