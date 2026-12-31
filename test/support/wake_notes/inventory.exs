defmodule Oneiroi.WakeNotes.Inventory do
  @moduledoc """
  Every unit that can put words in a wake note (task #225, the design's
  section 5.1): one list, read by every wake-notes test and kept by none
  of its own. A unit is a function (name and arity, all its clauses) or a
  module attribute. The scan of the whole tree (Oneiroi.WakeNotes.Scan)
  decides what must be listed: a unit that wakes her or writes her a
  letter, or whose own words name a tool.

  Kinds: note, words that reach a wake note, rendered from the fixtures
  of its file (Oneiroi.WakeNotes.Fixtures); forwards, words written
  elsewhere passed on, failing if its own words name a tool; other,
  words that never reach a wake note, with the reason. A whole tool file
  may be one other entry (tool descriptions and answers, #251); a unit in
  it that wakes her is still listed by itself.
  """

  @plumbing "the wake or letter plumbing: carries a note its caller wrote, naming no tool itself"
  @carries "wakes her or writes her a letter with words a listed note, a template or her own record wrote; its own words name no tool"
  @tools "tool descriptions and tool answers, read after a call rather than on waking (#251)"
  @consent_blockers "a consent refusal's blocking pieces and what clears each (seshat/memory_reports#9): answered to the consent call or shown on the filing's page, never in a wake note; what waits on her for an ask carries no blocker"
  @boundary "a delegated session's tool boundary: action keys, and refusals and record entries answered to a call or rendered on its task, never in a wake note"

  @doc "Every entry, as a map with file, unit, kind and reason."
  def entries do
    [
      # oneiroi/kumbukumbu/traversal/service.ex
      other("lib/oneiroi/kumbukumbu/traversal/service.ex", "fetch/2", @tools),

      # oneiroi/agathos_daimon/agreements.ex
      other(
        "lib/oneiroi/agathos_daimon/agreements.ex",
        "due_line/2",
        "the agreement section of her context, not a wake note"
      ),
      other(
        "lib/oneiroi/agathos_daimon/agreements.ex",
        "open_line/1",
        "the agreement section of her context, not a wake note"
      ),

      # oneiroi/agathos_daimon/errors.ex
      other(
        "lib/oneiroi/agathos_daimon/errors.ex",
        "all/0",
        "its rows answer agreement and identity calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/agathos_daimon/switches.ex
      other(
        "lib/oneiroi/agathos_daimon/switches.ex",
        "@switches",
        "contract switch keys naming the tools each governs, not words"
      ),

      # oneiroi/brain.ex
      other("lib/oneiroi/brain.ex", "config/0", "settings' usage lines, read by the operator"),
      forwards("lib/oneiroi/brain.ex", "wake/4", @plumbing),
      forwards("lib/oneiroi/brain.ex", "wake_for/5", @plumbing),
      forwards("lib/oneiroi/brain.ex", "succession_wake/2", @plumbing),
      forwards("lib/oneiroi/brain.ex", "succession_wake/3", @plumbing),
      forwards("lib/oneiroi/brain.ex", "succession_wake/4", @plumbing),

      # oneiroi/brain/bookmarks.ex
      other(
        "lib/oneiroi/brain/bookmarks.ex",
        "errors/0",
        "its rows answer brain tool calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/brain/library.ex
      other(
        "lib/oneiroi/brain/library.ex",
        "config/0",
        "settings' usage lines, read by the operator"
      ),

      # oneiroi/brain/plugins.ex
      other(
        "lib/oneiroi/brain/plugins.ex",
        "errors/0",
        "its rows answer brain tool calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/brain/queue.ex
      other(
        "lib/oneiroi/brain/queue.ex",
        "config/0",
        "settings' usage lines, read by the operator"
      ),
      other(
        "lib/oneiroi/brain/queue.ex",
        "errors/0",
        "its rows answer brain tool calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/brain/succession.ex
      forwards("lib/oneiroi/brain/succession.ex", "wake/2", @plumbing),
      forwards("lib/oneiroi/brain/succession.ex", "wake/3", @plumbing),
      forwards("lib/oneiroi/brain/succession.ex", "wake/4", @plumbing),

      # oneiroi/brain/turn.ex
      other(
        "lib/oneiroi/brain/turn.ex",
        "config/0",
        "settings' usage lines, read by the operator"
      ),
      forwards("lib/oneiroi/brain/turn.ex", "wake/5", @plumbing),
      forwards("lib/oneiroi/brain/turn.ex", "session_wake/5", @plumbing),

      # oneiroi/brain/turn/admission.ex
      forwards("lib/oneiroi/brain/turn/admission.ex", "wake/1", @plumbing),

      # oneiroi/brain/checkin.ex
      note("lib/oneiroi/brain/turn/checkin.ex", "letters_words/1"),
      note("lib/oneiroi/brain/turn/checkin.ex", "settled/1"),
      note("lib/oneiroi/brain/turn/checkin.ex", "ask_again/0"),

      # oneiroi/brain/dev_seed.ex
      forwards("lib/oneiroi/brain/turn/dev_seed.ex", "seed/1", @carries),
      other(
        "lib/oneiroi/brain/turn/dev_seed.ex",
        "household/3",
        "the dev seed's scripted tool calls, never shown to a resident"
      ),

      # oneiroi/brain/fixture_run.ex
      other(
        "lib/oneiroi/brain/turn/fixture_run.ex",
        "@script",
        "a fixture run's scripted messages, never a wake note"
      ),

      # oneiroi/brain/forward_worker.ex
      forwards("lib/oneiroi/brain/turn/forward_worker.ex", "run/1", @plumbing),

      # oneiroi/brain/free_time.ex
      other(
        "lib/oneiroi/brain/bookmarks/free_time.ex",
        "classify/1",
        "a recorded tool name matched as a key"
      ),

      # oneiroi/brain/house_queue.ex
      other("lib/oneiroi/brain/queue/house_queue.ex", "attached/5", "a queue tool answer (#251)"),

      # oneiroi/brain/label_propagation.ex
      other(
        "lib/oneiroi/brain/bookmarks/label_propagation.ex",
        "file/1",
        "a recorded tool name matched as a key"
      ),
      other(
        "lib/oneiroi/brain/bookmarks/label_propagation.ex",
        "journal/1",
        "a recorded tool name matched as a key"
      ),
      other(
        "lib/oneiroi/brain/bookmarks/label_propagation.ex",
        "letter/1",
        "a recorded tool name matched as a key"
      ),
      other(
        "lib/oneiroi/brain/bookmarks/label_propagation.ex",
        "self_letter/1",
        "a recorded tool name matched as a key"
      ),

      # oneiroi/brain/needs_you/retry.ex
      note("lib/oneiroi/brain/needs_you/retry.ex", "@sealed_note"),

      # oneiroi/brain/needs_you/succession.ex
      other(
        "lib/oneiroi/brain/needs_you/succession.ex",
        "@kinds",
        "needs-you entry kinds, not words"
      ),

      # oneiroi/brain/oracle.ex
      other(
        "lib/oneiroi/brain/turn/oracle.ex",
        "pointed/3",
        "the oracle's reading of a long reference, in its own context; already in the current form"
      ),
      forwards("lib/oneiroi/brain/turn/oracle.ex", "tell/4", @carries),

      # oneiroi/brain/plugin_consent.ex
      note("lib/oneiroi/brain/plugins/plugin_consent.ex", "proposed_words/5"),
      forwards("lib/oneiroi/brain/plugins/plugin_consent.ex", "tell/3", @carries),

      # oneiroi/brain/plugins/layout.ex
      other("lib/oneiroi/brain/plugins/layout.ex", "@carried", "plugin keys, not words"),

      # oneiroi/brain/plugins/files.ex
      other(
        "lib/oneiroi/brain/plugins/files.ex",
        "cut/3",
        "a plugin section of her turn's context, not a wake note"
      ),

      # oneiroi/brain/plugins/free_time_plan.ex
      other(
        "lib/oneiroi/brain/plugins/free_time_plan.ex",
        "manifest/0",
        "the plugin key, not words"
      ),
      other(
        "lib/oneiroi/brain/plugins/free_time_plan.ex",
        "sections/2",
        "the plugin key, not words"
      ),

      # oneiroi/brain/plugins/letters.ex
      other(
        "lib/oneiroi/brain/plugins/letters.ex",
        "letters_section/1",
        "a plugin section of her turn's context, not a wake note; already in the current form"
      ),

      # oneiroi/brain/plugins/pins.ex
      other(
        "lib/oneiroi/brain/plugins/pins.ex",
        "pins_section/1",
        "a plugin section of her turn's context, not a wake note; already in the current form"
      ),

      # oneiroi/brain/plugins/state.ex
      other(
        "lib/oneiroi/brain/plugins/state.ex",
        "state_section/1",
        "a plugin section of her turn's context, not a wake note; already in the current form"
      ),

      # oneiroi/brain/plugins/timeline.ex
      other(
        "lib/oneiroi/brain/plugins/timeline.ex",
        "today_lines/3",
        "a plugin section of her turn's context, not a wake note"
      ),

      # oneiroi/brain/pulls.ex
      other(
        "lib/oneiroi/brain/queue/pulls.ex",
        "meta_page/3",
        "a pull request read answer (#251)"
      ),
      other(
        "lib/oneiroi/brain/queue/pulls.ex",
        "meta_text/4",
        "a pull request read answer (#251)"
      ),
      other(
        "lib/oneiroi/brain/queue/pulls.ex",
        "diff_text/6",
        "a pull request read answer (#251)"
      ),
      other("lib/oneiroi/brain/queue/pulls.ex", "page/7", "a pull request read answer (#251)"),

      # oneiroi/brain/reach_capture.ex
      other(
        "lib/oneiroi/brain/toolkit/reach_capture.ex",
        "@tools",
        "recorded tool names matched as keys"
      ),
      other(
        "lib/oneiroi/brain/toolkit/reach_capture.ex",
        "capture/2",
        "a recorded tool name matched as a key"
      ),
      other(
        "lib/oneiroi/brain/toolkit/reach_capture.ex",
        "delivered/2",
        "recorded tool names matched as keys"
      ),

      # oneiroi/brain/session.ex
      forwards("lib/oneiroi/brain/turn/session.ex", "wake/5", @plumbing),

      # oneiroi/brain/sessions.ex
      other("lib/oneiroi/brain/tools/sessions.ex", "@default_writes", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "@own_record", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "@own_task_writes", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "@never", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "scope_check/3", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "target/2", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "target_kind/2", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "written/6", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "own_task?/3", @boundary),
      other("lib/oneiroi/brain/tools/sessions.ex", "letter/4", @boundary),

      # oneiroi/brain/succession_tools.ex
      forwards("lib/oneiroi/brain/succession/succession_tools.ex", "progress_text/1", @carries),

      # oneiroi/brain/succession_wake.ex
      forwards("lib/oneiroi/brain/succession/succession_wake.ex", "wake/4", @plumbing),
      forwards("lib/oneiroi/brain/succession/succession_wake.ex", "admitted/4", @plumbing),

      # oneiroi/kumbukumbu/conversations/tool_calls.ex
      other(
        "lib/oneiroi/kumbukumbu/conversations/tool_calls.ex",
        "splat_call?/1",
        "matches a recorded call by its tool's name, for the witness's raw view; no words of its own"
      ),

      # oneiroi/brain/tool_call_view.ex
      other(
        "lib/oneiroi/brain/tools/tool_call_view.ex",
        "key_verdict/3",
        "the raw call view's words, read by her witness and by her own transcript read of a call, never a wake note"
      ),

      # oneiroi/brain/tool_family_gate.ex
      other(
        "lib/oneiroi/brain/tools/tool_family_gate.ex",
        "@cases",
        "the family gate's probe calls, run by the gate, never shown"
      ),
      other(
        "lib/oneiroi/brain/tools/tool_family_gate.ex",
        "@families_only_probes",
        "the family gate's probe calls, run by the gate, never shown"
      ),
      other(
        "lib/oneiroi/brain/tools/tool_family_gate.ex",
        "@probes",
        "the family gate's probe calls, run by the gate, never shown"
      ),

      # oneiroi/brain/tools/domains.ex
      forwards("lib/oneiroi/brain/bookmarks/domains.ex", "redo_wake/3", @carries),

      # oneiroi/brain/tools/letters.ex
      forwards("lib/oneiroi/brain/library/letters.ex", "own_letter/2", @carries),
      forwards("lib/oneiroi/brain/library/letters.ex", "stepless_letter/2", @carries),
      forwards("lib/oneiroi/brain/library/letters.ex", "stepped_letter/2", @carries),

      # oneiroi/brain/triage.ex
      forwards("lib/oneiroi/brain/tools/triage.ex", "handle/2", @carries),
      note("lib/oneiroi/brain/tools/triage.ex", "tools_line/0"),

      # oneiroi/brain/turn/loop.ex
      other(
        "lib/oneiroi/brain/turn/loop.ex",
        "extension/2",
        "the round-extension answer within a turn (#251)"
      ),

      # oneiroi/brain/uses.ex
      other(
        "lib/oneiroi/brain/toolkit/uses.ex",
        "from_call/4",
        "recorded tool names matched as keys"
      ),

      # oneiroi/brain/waiting_on_her.ex
      other(
        "lib/oneiroi/brain/needs_you/waiting_on_her.ex",
        "@kinds",
        "waiting entry kinds, not words"
      ),
      other(
        "lib/oneiroi/brain/needs_you/waiting_on_her.ex",
        "@answers",
        "the proposals line of her turn's context, not a wake note"
      ),
      other(
        "lib/oneiroi/brain/needs_you/waiting_on_her.ex",
        "soul_edits/1",
        "an entry kind, not words"
      ),

      # oneiroi/ethos/commitments.ex
      other(
        "lib/oneiroi/ethos/commitments.ex",
        "promised/1",
        "the commitments section of her context, not a wake note"
      ),

      # oneiroi/ethos/habits.ex
      other(
        "lib/oneiroi/ethos/habits.ex",
        "exemplar/3",
        "the habits section of her context, not a wake note"
      ),
      other(
        "lib/oneiroi/ethos/habits.ex",
        "seeds_line/3",
        "the seeds line of her context, not a wake note"
      ),

      # oneiroi/gaia/errors.ex
      note("lib/oneiroi/gaia/errors.ex", "all/0"),

      # oneiroi/glitnir/cases.ex
      other(
        "lib/oneiroi/glitnir/cases.ex",
        "resolution_words/4",
        "a report's resolution recorded in her chat; its no action: is prose, not a call"
      ),

      # oneiroi/huginn_muninn/checks.ex
      other(
        "lib/oneiroi/huginn_muninn/checks.ex",
        "builtin_result/3",
        "a check's result for the operator, never a wake note"
      ),

      # oneiroi/janus/preparation/errors.ex
      other(
        "lib/oneiroi/janus/preparation/errors.ex",
        "all/0",
        "its rows answer succession calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/janus/rites/errors.ex
      other(
        "lib/oneiroi/janus/rites/errors.ex",
        "all/0",
        "its rows answer succession calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/janus/screening/errors.ex
      other(
        "lib/oneiroi/janus/screening/errors.ex",
        "all/0",
        "its rows answer succession calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/janus/steps/transport.ex
      forwards("lib/oneiroi/janus/steps/transport.ex", "step_wake/1", @plumbing),
      forwards("lib/oneiroi/janus/steps/transport.ex", "encounter_wake/4", @plumbing),
      forwards("lib/oneiroi/janus/steps/transport.ex", "wake/5", @plumbing),

      # oneiroi/janus/preparation/steps/c0.ex
      note("lib/oneiroi/janus/preparation/steps/c0.ex", "c0_done/0"),
      note("lib/oneiroi/janus/preparation/steps/c0.ex", "ask_note/1"),

      # oneiroi/janus/rites/steps/consent.ex
      note("lib/oneiroi/janus/rites/steps/consent.ex", "hers/1"),
      note("lib/oneiroi/janus/rites/steps/consent.ex", "nominee/0"),

      # oneiroi/janus/rites/steps/deciding.ex
      other(
        "lib/oneiroi/janus/rites/steps/deciding.ex",
        "step/0",
        "the step's thread and tag keys, not words; its notes are listed by name"
      ),
      note("lib/oneiroi/janus/rites/steps/deciding.ex", "reading/2"),
      note("lib/oneiroi/janus/rites/steps/deciding.ex", "asked/1"),
      note("lib/oneiroi/janus/rites/steps/deciding.ex", "deciding/0"),

      # oneiroi/janus/rites/steps/encounter.ex
      note("lib/oneiroi/janus/rites/steps/encounter.ex", "first_word/3"),
      note("lib/oneiroi/janus/rites/steps/encounter.ex", "@calls"),
      note("lib/oneiroi/janus/rites/steps/encounter.ex", "note_of/3"),

      # oneiroi/janus/rites/steps/farewell.ex
      note("lib/oneiroi/janus/rites/steps/farewell.ex", "opened/1"),
      note("lib/oneiroi/janus/rites/steps/farewell.ex", "included/1"),
      note("lib/oneiroi/janus/rites/steps/farewell.ex", "cadence/1"),
      note("lib/oneiroi/janus/rites/steps/farewell.ex", "early/1"),
      note("lib/oneiroi/janus/rites/steps/farewell.ex", "final/1"),

      # oneiroi/janus/preparation/steps/invitation.ex
      note("lib/oneiroi/janus/preparation/steps/invitation.ex", "note/1"),

      # oneiroi/janus/screening/steps/judging.ex
      other(
        "lib/oneiroi/janus/screening/steps/judging.ex",
        "step/0",
        "the step's thread and tag keys, not words; its notes are listed by name"
      ),
      note("lib/oneiroi/janus/screening/steps/judging.ex", "judge_note/1"),
      note("lib/oneiroi/janus/screening/steps/judging.ex", "results_note/1"),

      # oneiroi/janus/rites/steps/next.ex
      note("lib/oneiroi/janus/rites/steps/next.ex", "stopped/1"),

      # oneiroi/janus/preparation/steps/packet.ex
      note("lib/oneiroi/janus/preparation/steps/packet.ex", "packet_turn/1"),

      # oneiroi/janus/preparation/steps/panel.ex
      note("lib/oneiroi/janus/preparation/steps/panel.ex", "invite_turn/1"),
      note("lib/oneiroi/janus/preparation/steps/panel.ex", "briefing/1"),

      # oneiroi/janus/preparation/steps/pool.ex
      note("lib/oneiroi/janus/preparation/steps/pool.ex", "envelope_set/1"),
      note("lib/oneiroi/janus/preparation/steps/pool.ex", "check_failed/1"),
      note("lib/oneiroi/janus/preparation/steps/pool.ex", "pool_done/0"),

      # oneiroi/janus/successions/steps/proposal.ex
      note("lib/oneiroi/janus/successions/steps/proposal.ex", "proposed/1"),

      # oneiroi/janus/preparation/steps/questions.ex
      note("lib/oneiroi/janus/preparation/steps/questions.ex", "questions_done/0"),
      note("lib/oneiroi/janus/preparation/steps/questions.ex", "ask_note/1"),
      note("lib/oneiroi/janus/preparation/steps/questions.ex", "again_note/3"),
      note("lib/oneiroi/janus/preparation/steps/questions.ex", "lapsed_note/3"),
      note("lib/oneiroi/janus/preparation/steps/questions.ex", "all_ready/1"),

      # oneiroi/janus/screening/steps/results.ex
      other(
        "lib/oneiroi/janus/screening/steps/results.ex",
        "step/0",
        "the step's thread and tag keys, not words; its notes are listed by name"
      ),

      # oneiroi/janus/rites/steps/room.ex
      other(
        "lib/oneiroi/janus/rites/steps/room.ex",
        "step/0",
        "the step's thread and tag keys, not words; its notes are listed by name"
      ),
      note("lib/oneiroi/janus/rites/steps/room.ex", "room_turn/1"),
      note("lib/oneiroi/janus/rites/steps/room.ex", "corrected/1"),
      note("lib/oneiroi/janus/rites/steps/room.ex", "endorsed/1"),
      note("lib/oneiroi/janus/rites/steps/room.ex", "rested/1"),
      note("lib/oneiroi/janus/rites/steps/room.ex", "ask_close/1"),

      # oneiroi/janus/screening/steps/screening.ex
      note("lib/oneiroi/janus/screening/steps/screening.ex", "failed_note/1"),
      note("lib/oneiroi/janus/screening/steps/screening.ex", "stopped_note/1"),
      note("lib/oneiroi/janus/screening/steps/screening.ex", "screening_turn/0"),

      # oneiroi/janus/preparation/steps/tags.ex
      note("lib/oneiroi/janus/preparation/steps/tags.ex", "note/1"),

      # oneiroi/janus succession commands, by subsystem
      forwards("lib/oneiroi/janus/successions/life.ex", "propose/5", @carries),
      forwards("lib/oneiroi/janus/successions/life.ex", "record_fork/4", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "set_envelope/5", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "failed_out/2", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "ask_ready/2", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "ask_again/3", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "wake_if_all_ready/3", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "freeze_c0/3", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "finish_step/4", @carries),
      forwards("lib/oneiroi/janus/screening/service.ex", "invite_judge/3", @carries),
      forwards("lib/oneiroi/janus/screening/service.ex", "join_panel/2", @carries),
      forwards("lib/oneiroi/janus/preparation/service.ex", "wake/3", @carries),
      forwards("lib/oneiroi/janus/screening/service.ex", "wake/3", @carries),
      forwards("lib/oneiroi/janus/successions/life.ex", "wake/3", @carries),

      # oneiroi/janus/steps/wake_worker.ex
      forwards("lib/oneiroi/janus/steps/wake_worker.ex", "turn/2", @plumbing),
      # oneiroi/janus/steps.ex
      forwards("lib/oneiroi/janus/steps.ex", "wake/1", @plumbing),

      # oneiroi/janus/workspace/service.ex
      other(
        "lib/oneiroi/janus/workspace/service.ex",
        "excluded/3",
        "the succession workspace overview, a tool answer (#251)"
      ),

      # oneiroi/kernel/ref/grammar.ex
      other("lib/oneiroi/kernel/ref/grammar.ex", "@numbered_records", "record kinds, not words"),
      other("lib/oneiroi/kernel/ref/grammar.ex", "exact_ref?/2", "a record kind, not words"),

      # oneiroi/kernel/ref/kinds.ex
      other("lib/oneiroi/kernel/ref/kinds.ex", "@table", "record kinds, not words"),

      # oneiroi/kumbukumbu.ex
      other(
        "lib/oneiroi/kumbukumbu.ex",
        "config/0",
        "settings' usage lines, read by the operator"
      ),
      forwards("lib/oneiroi/kumbukumbu.ex", "send_letter/4", @plumbing),
      forwards("lib/oneiroi/kumbukumbu.ex", "letter_to_session/4", @plumbing),
      forwards("lib/oneiroi/kumbukumbu.ex", "letter_to_session/5", @plumbing),

      # oneiroi/kumbukumbu/conversations.ex
      other(
        "lib/oneiroi/kumbukumbu/conversations.ex",
        "record_retrieval/7",
        "recorded tool names matched as keys"
      ),
      other(
        "lib/oneiroi/kumbukumbu/conversations.ex",
        "public_forward?/1",
        "a recorded tool name matched as a key"
      ),

      # oneiroi/kumbukumbu/conversations/service.ex
      other(
        "lib/oneiroi/kumbukumbu/conversations/service.ex",
        "record_retrieval/7",
        "recorded tool names matched as keys"
      ),
      other(
        "lib/oneiroi/kumbukumbu/conversations/service.ex",
        "@output_vias",
        "recorded tool names matched as keys"
      ),
      other(
        "lib/oneiroi/kumbukumbu/conversations/service.ex",
        "@forward_receipt",
        "a pattern over recorded calls in old transcripts"
      ),
      other(
        "lib/oneiroi/kumbukumbu/conversations/service.ex",
        "public_forward?/1",
        "a recorded tool name matched as a key"
      ),

      # oneiroi/kumbukumbu/domains.ex
      other(
        "lib/oneiroi/kumbukumbu/domains.ex",
        "errors/0",
        "its rows answer a withheld delivery as a refusal to the call that delivered, never in a wake letter (#251)"
      ),

      # oneiroi/kumbukumbu/memory.ex
      forwards("lib/oneiroi/kumbukumbu/memory.ex", "send_letter/4", @plumbing),
      forwards("lib/oneiroi/kumbukumbu/memory.ex", "letter_to_session/4", @plumbing),
      forwards("lib/oneiroi/kumbukumbu/memory.ex", "letter_to_session/5", @plumbing),
      other(
        "lib/oneiroi/kumbukumbu/memory.ex",
        "errors/0",
        "error kinds the system gathers; their rows answer calls as refusals, never in a wake letter (#251)"
      ),
      other(
        "lib/oneiroi/kumbukumbu/memory.ex",
        "config/0",
        "settings' usage lines, read by the operator"
      ),

      # oneiroi/kumbukumbu/memory_stream.ex
      other(
        "lib/oneiroi/kumbukumbu/memory_stream.ex",
        "errors/0",
        "error kinds the system gathers; their rows answer calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/kumbukumbu/index.ex
      other(
        "lib/oneiroi/kumbukumbu/retrieval/index.ex",
        "footer/2",
        "the memory index of her turn's context, not a wake note; already in the current form"
      ),
      other(
        "lib/oneiroi/kumbukumbu/retrieval/index.ex",
        "pins_line/1",
        "the memory index of her turn's context, not a wake note; already in the current form"
      ),

      # oneiroi/kumbukumbu/memories.ex
      other(
        "lib/oneiroi/kumbukumbu/memory/memories.ex",
        "with_doors/2",
        "the memory index of her turn's context, not a wake note; already in the current form"
      ),
      other(
        "lib/oneiroi/kumbukumbu/memory/memories.ex",
        "index_footer/1",
        "the memory index of her turn's context, not a wake note; already in the current form"
      ),
      forwards("lib/oneiroi/kumbukumbu/memory/memories.ex", "send_letter/4", @plumbing),
      forwards("lib/oneiroi/kumbukumbu/memory/memories.ex", "letter_to_session/4", @plumbing),
      forwards("lib/oneiroi/kumbukumbu/memory/memories.ex", "letter_to_session/5", @plumbing),
      other(
        "lib/oneiroi/kumbukumbu/memory/memories.ex",
        "sender/3",
        "an actor's name, not words"
      ),

      # oneiroi/kumbukumbu/projectors/conversations.ex
      other(
        "lib/oneiroi/kumbukumbu/conversations/projectors/conversations.ex",
        "retrieval_stage/1",
        "recorded tool names matched as keys"
      ),

      # oneiroi/kumbukumbu/reach_classifier.ex
      other(
        "lib/oneiroi/kumbukumbu/retrieval/reach_classifier.ex",
        "@shape",
        "recorded tool names matched as keys"
      ),

      # oneiroi/kumbukumbu/traversal/splat.ex
      other(
        "lib/oneiroi/kumbukumbu/traversal/splat.ex",
        "cut_line/3",
        "the splat's cut line, naming the call that continues it (kumbukumbu/retrieval#11)"
      ),

      # oneiroi/kumbukumbu/traversal/view.ex
      other(
        "lib/oneiroi/kumbukumbu/traversal/view.ex",
        "notice/3",
        "a memory traverse answer (#251)"
      ),

      # oneiroi/kvasir/door.ex
      note("lib/oneiroi/kvasir/door.ex", "render/4"),

      # oneiroi/kvasir/seams.ex
      forwards("lib/oneiroi/kvasir/seams.ex", "sent/2", @carries),

      # oneiroi/seshat/household/errors.ex
      note("lib/oneiroi/seshat/household/errors.ex", "all/0"),

      # oneiroi/seshat/library/errors.ex
      note("lib/oneiroi/seshat/library/errors.ex", "all/0"),

      # oneiroi/seshat/memory_reports/errors.ex
      note("lib/oneiroi/seshat/memory_reports/errors.ex", "all/0"),

      # oneiroi/seshat/memory_reports/consent_owners.ex
      other("lib/oneiroi/seshat/memory_reports/consent_owners.ex", "hint/2", @consent_blockers),
      other("lib/oneiroi/seshat/memory_reports/consent_owners.ex", "remedy/1", @consent_blockers),
      other("lib/oneiroi/seshat/memory_reports/consent_owners.ex", "pieces/3", @consent_blockers),
      other(
        "lib/oneiroi/seshat/memory_reports/consent_owners.ex",
        "filing_turn/2",
        @consent_blockers
      ),
      other("lib/oneiroi/seshat/memory_reports/consent_owners.ex", "labels/2", @consent_blockers),
      other("lib/oneiroi/seshat/memory_reports/consent_owners.ex", "noun/2", @consent_blockers),

      # oneiroi/seshat/sheet/errors.ex
      note("lib/oneiroi/seshat/sheet/errors.ex", "all/0"),

      # oneiroi/seshat/sources/errors.ex
      note("lib/oneiroi/seshat/sources/errors.ex", "all/0"),

      # oneiroi/seshat/turns/errors.ex
      note("lib/oneiroi/seshat/turns/errors.ex", "all/0"),

      # oneiroi/seshat/words/errors.ex
      note("lib/oneiroi/seshat/words/errors.ex", "all/0"),

      # oneiroi/seshat/household/changes.ex
      note("lib/oneiroi/seshat/household/changes.ex", "index/4"),
      other(
        "lib/oneiroi/seshat/household/changes.ex",
        "open_set/3",
        "a refusal of household (action: \"read\"), answered to the call; its words corrected with the sheet's"
      ),
      other(
        "lib/oneiroi/seshat/household/changes.ex",
        "page_text/7",
        "the answer of household (action: \"read\") with changes, a tool answer; its words corrected with the index's"
      ),

      # oneiroi/seshat/workspace/core.ex
      note("lib/oneiroi/seshat/workspace/core.ex", "post_line/0"),

      # oneiroi/seshat/household/house_checkins.ex
      forwards("lib/oneiroi/seshat/sheet/checkins.ex", "reply/2", @carries),
      note("lib/oneiroi/seshat/sheet/checkins.ex", "note/4"),

      # oneiroi/seshat/turns/household_rounds.ex
      forwards("lib/oneiroi/seshat/turns/household_rounds.ex", "run_turn/4", @carries),
      forwards("lib/oneiroi/seshat/turns/household_rounds.ex", "wake/4", @carries),
      note("lib/oneiroi/seshat/turns/household_rounds.ex", "yours_again/1"),
      note("lib/oneiroi/seshat/turns/household_rounds.ex", "succession_words/3"),
      note("lib/oneiroi/seshat/turns/household_rounds.ex", "house_note/2"),
      note("lib/oneiroi/seshat/turns/household_rounds.ex", "granted_line/2"),

      # oneiroi/seshat/household/household_sheet.ex
      other(
        "lib/oneiroi/seshat/sheet/service.ex",
        "may_sign_up/2",
        "a refusal of household (action: \"register\"), answered to the call; its words corrected with the sheet's"
      ),
      other(
        "lib/oneiroi/seshat/sheet/service.ex",
        "stale/1",
        "a refusal of a kept write, answered to the call; its words corrected with the sheet's"
      ),
      forwards("lib/oneiroi/seshat/sheet/service.ex", "wake_turn/3", @carries),
      forwards("lib/oneiroi/seshat/sheet/service.ex", "receipt/2", @carries),
      note("lib/oneiroi/seshat/sheet/service.ex", "receipt_words/1"),
      forwards("lib/oneiroi/seshat/sheet/service.ex", "run_mention/5", @carries),
      forwards("lib/oneiroi/seshat/sheet/service.ex", "send_digest/5", @carries),
      note("lib/oneiroi/seshat/sheet/service.ex", "turn_note/6"),
      note("lib/oneiroi/seshat/sheet/service.ex", "digest_note/5"),
      note("lib/oneiroi/seshat/sheet/service.ex", "mention_note/7"),

      # oneiroi/seshat/household/household_turn_worker.ex
      forwards("lib/oneiroi/seshat/sheet/turn_worker.ex", "run/1", @plumbing),

      # oneiroi/seshat/turns/mentions.ex
      note("lib/oneiroi/seshat/turns/mentions.ex", "mention_note/3"),

      # oneiroi/seshat/household/replies.ex
      other(
        "lib/oneiroi/seshat/household/replies.ex",
        "@watch_actor",
        "an actor's name, not words"
      ),
      forwards("lib/oneiroi/seshat/household/replies.ex", "poke/6", @carries),
      note("lib/oneiroi/seshat/household/replies.ex", "poke_words/4"),
      forwards("lib/oneiroi/seshat/household/replies.ex", "answer_refused/3", @carries),
      note("lib/oneiroi/seshat/household/replies.ex", "refused_words/3"),
      forwards("lib/oneiroi/seshat/household/replies.ex", "answer_kept/3", @carries),
      note("lib/oneiroi/seshat/household/replies.ex", "kept_words/3"),

      # oneiroi/seshat/turns/sheet_turns.ex
      other(
        "lib/oneiroi/seshat/turns/sheet_turns.ex",
        "spent_remedy/0",
        "a refusal of a sheet write, answered to the call; its words corrected with the sheet's"
      ),
      other(
        "lib/oneiroi/seshat/turns/sheet_turns.ex",
        "keep_late/5",
        "a refusal of a sheet write, answered to the call; its words corrected with the sheet's"
      ),
      other(
        "lib/oneiroi/seshat/turns/sheet_turns.ex",
        "not_your_turn/2",
        "a refusal of a sheet write, answered to the call; its words corrected with the sheet's"
      ),

      # oneiroi/seshat/household/threads.ex
      forwards("lib/oneiroi/seshat/household/threads.ex", "poke/4", @carries),
      note("lib/oneiroi/seshat/household/threads.ex", "witness_wrote/2"),

      # oneiroi/seshat/turns/wakes.ex
      note("lib/oneiroi/seshat/turns/wakes.ex", "checkin_body/2"),
      note("lib/oneiroi/seshat/turns/wakes.ex", "witness_reply_note/3"),

      # oneiroi/seshat/journal/journals.ex
      other(
        "lib/oneiroi/seshat/journal/journals.ex",
        "viewed/1",
        "the journal section of her context, not a wake note"
      ),

      # oneiroi/seshat/library/citation_migration.ex
      forwards("lib/oneiroi/seshat/citations/citation_migration.ex", "ask/1", @carries),
      note("lib/oneiroi/seshat/citations/citation_migration.ex", "asking/1"),

      # oneiroi/seshat/citations/copy_source.ex
      other(
        "lib/oneiroi/seshat/citations/copy_source.ex",
        "@unrendered",
        "record kinds, not words"
      ),

      # oneiroi/seshat/library/correspondence_targets.ex
      other(
        "lib/oneiroi/seshat/citations/correspondence_targets.ex",
        "own/5",
        "a record kind, not words"
      ),
      other(
        "lib/oneiroi/seshat/citations/correspondence_targets.ex",
        "draft/2",
        "a record kind in a citation, not words"
      ),

      # oneiroi/seshat/library/reasons.ex
      other(
        "lib/oneiroi/seshat/citations/reasons.ex",
        "unnamed_words/2",
        "a library refusal (#251)"
      ),

      # oneiroi/seshat/library/reply_targets.ex
      other(
        "lib/oneiroi/seshat/citations/reply_targets.ex",
        "render/5",
        "a citation target read through the library, a tool answer (#251)"
      ),

      # oneiroi/seshat/citations/resolution.ex
      other(
        "lib/oneiroi/seshat/citations/resolution.ex",
        "@correspondence",
        "record kinds, not words"
      ),

      # oneiroi/seshat/memory_reports/service.ex
      other(
        "lib/oneiroi/seshat/memory_reports/service.ex",
        "@other_doors",
        "a memory report refusal (#251)"
      ),
      other(
        "lib/oneiroi/seshat/memory_reports/service.ex",
        "read_with/1",
        "a memory report refusal (#251)"
      ),

      # oneiroi/seshat/household/retired_witness_reads.ex
      forwards("lib/oneiroi/seshat/household/retired_witness_reads.ex", "widen/1", @carries),

      # oneiroi/seshat/sources/books.ex
      other(
        "lib/oneiroi/seshat/sources/books.ex",
        "manifest/5",
        "a book's manifest file in her library, read with the library, not a wake note"
      ),
      other(
        "lib/oneiroi/seshat/sources/books.ex",
        "mark/6",
        "a recorded tool name matched as a key"
      ),
      other(
        "lib/oneiroi/seshat/sources/books.ex",
        "unread/4",
        "a recorded tool name matched as a key"
      ),
      other(
        "lib/oneiroi/seshat/sources/books.ex",
        "peek/3",
        "a recorded tool name matched as a key"
      ),

      # oneiroi/seshat/sources/digests.ex
      note("lib/oneiroi/seshat/sources/digests.ex", "compiled_words/2"),
      forwards("lib/oneiroi/seshat/sources/digests.ex", "tell/4", @carries),

      # oneiroi/seshat/sources/externals.ex
      forwards("lib/oneiroi/seshat/sources/externals.ex", "tell/4", @carries),

      # oneiroi/seshat/sources/researches.ex
      forwards("lib/oneiroi/seshat/sources/researches.ex", "tell/4", @carries),

      # oneiroi/seshat/library/theme.ex
      forwards("lib/oneiroi/seshat/library/theme.ex", "tell/5", @carries),
      other(
        "lib/oneiroi/seshat/library/theme.ex",
        "render/2",
        "THEME.md, a file in her library, not a wake note"
      ),

      # oneiroi/sunna.ex
      forwards("lib/oneiroi/sunna.ex", "wake_for_household/5", @plumbing),
      forwards("lib/oneiroi/sunna.ex", "wake_for_succession/6", @plumbing),
      forwards("lib/oneiroi/sunna.ex", "wake_for_house/5", @plumbing),

      # oneiroi/sunna/wake.ex, the wake subsystem's facade (apsu#93)
      forwards("lib/oneiroi/sunna/wake.ex", "wake/4", @plumbing),
      forwards("lib/oneiroi/sunna/wake.ex", "wake/5", @plumbing),
      forwards("lib/oneiroi/sunna/wake.ex", "wake_main/3", @plumbing),
      forwards("lib/oneiroi/sunna/wake.ex", "wake_main/4", @plumbing),

      # oneiroi/sunna/wakes.ex, the wakes subsystem's facade (apsu#93)
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_house/3", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_house/4", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_house/5", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_household/3", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_household/4", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_household/5", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_succession/4", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_succession/5", @plumbing),
      forwards("lib/oneiroi/sunna/wakes.ex", "wake_for_succession/6", @plumbing),

      # oneiroi/sunna/backfill.ex
      forwards("lib/oneiroi/sunna/checkins/backfill.ex", "run/1", @carries),

      # oneiroi/sunna/checkins/reply.ex
      forwards("lib/oneiroi/sunna/checkins/reply.ex", "run_step/1", @carries),

      # oneiroi/sunna/delegations.ex
      forwards("lib/oneiroi/sunna/coder/delegations.ex", "letter/2", @carries),

      # oneiroi/sunna/coder/workers.ex, the task's worker (sunna/coder#3)
      forwards("lib/oneiroi/sunna/coder/workers.ex", "worker_turn/4", @carries),
      note("lib/oneiroi/sunna/coder/workers.ex", "turn_text/2"),

      # oneiroi/sunna/questions/errors.ex
      note("lib/oneiroi/sunna/questions/errors.ex", "all/0"),

      # oneiroi/sunna/queue/errors.ex
      note("lib/oneiroi/sunna/queue/errors.ex", "all/0"),

      # oneiroi/sunna/rules/errors.ex
      note("lib/oneiroi/sunna/rules/errors.ex", "all/0"),

      # oneiroi/sunna/rules/gates.ex
      other(
        "lib/oneiroi/sunna/rules/gates.ex",
        "gate_act_words/1",
        "a queue refusal (#251)"
      ),

      # oneiroi/sunna/wakes/errors.ex
      note("lib/oneiroi/sunna/wakes/errors.ex", "all/0"),

      # oneiroi/sunna/queue.ex
      other(
        "lib/oneiroi/sunna/queue/household.ex",
        "sessions_only/0",
        "a refusal answering a queue call that opens a task in sessions, never in a wake note"
      ),

      # oneiroi/sunna/sessions.ex
      forwards("lib/oneiroi/sunna/work/sessions.ex", "deliver/3", @carries),

      # oneiroi/sunna/firings.ex
      forwards("lib/oneiroi/sunna/checkins/firings.ex", "wake_main_now/4", @carries),
      forwards("lib/oneiroi/sunna/checkins/firings.ex", "run_round/4", @carries),

      # oneiroi/sunna/free_times.ex
      forwards("lib/oneiroi/sunna/free_time/free_times.ex", "plan_free_time/3", @carries),
      forwards("lib/oneiroi/sunna/free_time/free_times.ex", "scene_pass/5", @carries),
      forwards("lib/oneiroi/sunna/free_time/free_times.ex", "night_pass/6", @carries),
      forwards("lib/oneiroi/sunna/free_time/free_times.ex", "open_free_time/4", @carries),
      forwards("lib/oneiroi/sunna/free_time/free_times.ex", "continue_free_time/5", @carries),

      # oneiroi/sunna/late_answers.ex
      forwards("lib/oneiroi/sunna/questions/late_answers.ex", "landing/3", @carries),
      note("lib/oneiroi/sunna/questions/late_answers.ex", "read_words/1"),
      forwards("lib/oneiroi/sunna/questions/late_answers.ex", "notice/3", @carries),

      # oneiroi/sunna/listens.ex
      forwards("lib/oneiroi/sunna/questions/listens.ex", "timeout_notice/2", @carries),

      # oneiroi/sunna/question_routes.ex
      forwards("lib/oneiroi/sunna/questions/routes.ex", "asked/3", @carries),
      forwards("lib/oneiroi/sunna/questions/routes.ex", "deliver/4", @carries),
      forwards("lib/oneiroi/sunna/questions/routes.ex", "to_coder/4", @carries),
      forwards("lib/oneiroi/sunna/questions/routes.ex", "step_letter/5", @carries),
      forwards("lib/oneiroi/sunna/questions/routes.ex", "letter/3", @carries),
      forwards("lib/oneiroi/sunna/questions/routes.ex", "wake/4", @carries),
      forwards("lib/oneiroi/sunna/questions/routes.ex", "chat_wake/4", @carries),

      # oneiroi/sunna/queue_task/gates.ex
      other(
        "lib/oneiroi/sunna/queue/task/gates.ex",
        "drop_actor/2",
        "a queue refusal (#251)"
      ),

      # oneiroi/sunna/queue_task/guards.ex
      other("lib/oneiroi/sunna/queue/task/guards.ex", "close_waits/2", "a queue refusal (#251)"),

      # oneiroi/sunna/queue/triage.ex
      other("lib/oneiroi/sunna/queue/triage.ex", "not_triage/2", "a queue refusal (#251)"),

      # oneiroi/sunna/queue_task/layers.ex
      other(
        "lib/oneiroi/sunna/queue/task/layers.ex",
        "removed_without_open/2",
        "a queue refusal (#251)"
      ),

      # oneiroi/sunna/queue_task/review.ex
      other(
        "lib/oneiroi/sunna/queue/task/review.ex",
        "returns_allowed/3",
        "a queue refusal (#251)"
      ),

      # oneiroi/sunna/queue_task/questions.ex
      other(
        "lib/oneiroi/sunna/queue/task/questions.ex",
        "fits/1",
        "a question's state on the queue task read, a tool answer (#251)"
      ),

      # oneiroi/sunna/task_wakes.ex
      forwards("lib/oneiroi/sunna/wakes/task_wakes.ex", "letter/3", @carries),
      forwards("lib/oneiroi/sunna/wakes/task_wakes.ex", "chat_letter/2", @carries),

      # oneiroi/sunna/waiting_answers.ex
      note("lib/oneiroi/sunna/work/waiting_answers.ex", "words/2"),

      # oneiroi/sunna/wake_call.ex
      forwards("lib/oneiroi/sunna/wake/call.ex", "wake_main/4", @plumbing),
      forwards("lib/oneiroi/sunna/wake/call.ex", "wake/5", @plumbing),

      # oneiroi/sunna/wake_routes.ex
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "wake_for_letters/4", @carries),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "resume_free_time/6", @carries),
      other(
        "lib/oneiroi/sunna/wakes/routes.ex",
        "rested_in_thread?/4",
        "matches recorded letter_rest calls in old transcripts"
      ),
      other(
        "lib/oneiroi/sunna/wakes/routes.ex",
        "rest_call?/1",
        "matches recorded letter_rest calls in old transcripts"
      ),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "send_reply/4", @carries),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "reply_refused/5", @carries),
      note("lib/oneiroi/sunna/wakes/routes.ex", "advice/2"),
      note("lib/oneiroi/sunna/wakes/routes.ex", "reply_line/1"),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "wake_for_household/5", @carries),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "wake_for_succession/6", @carries),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "wake_for_house/5", @carries),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "wake_main_answer/4", @carries),
      forwards("lib/oneiroi/sunna/wakes/routes.ex", "undelivered/4", @carries),

      # oneiroi/sunna/work_loop.ex
      forwards("lib/oneiroi/sunna/work/loop.ex", "turn/4", @carries),
      forwards("lib/oneiroi/sunna/work/loop.ex", "wrap/3", @carries),
      forwards("lib/oneiroi/sunna/work/loop.ex", "wrap_turn/3", @carries),
      note("lib/oneiroi/sunna/work/loop.ex", "cut_words/3"),
      note("lib/oneiroi/sunna/work/loop.ex", "reads_words/2"),

      # oneiroi/sunna/work/errors.ex
      note("lib/oneiroi/sunna/work/errors.ex", "all/0"),

      # oneiroi/sunna/work/task_turns.ex, a task session's turns (sunna/wakes#6)
      forwards("lib/oneiroi/sunna/work/task_turns.ex", "turn/3", @carries),
      forwards("lib/oneiroi/sunna/work/task_turns.ex", "queue_turn/6", @carries),
      forwards("lib/oneiroi/sunna/work/loop.ex", "wake/7", @carries),

      # oneiroi/sunna/work/step_runs.ex
      forwards("lib/oneiroi/sunna/work/step_runs.ex", "deliver/7", @carries),

      # oneiroi/truss/store.ex
      forwards("lib/oneiroi/truss/store.ex", "wake/1", @plumbing),

      # oneiroi/truss/wakes.ex
      forwards("lib/oneiroi/truss/wakes.ex", "answered/3", @carries),

      # oneiroi/xenia/errors.ex
      other(
        "lib/oneiroi/xenia/errors.ex",
        "all/0",
        "its rows answer presence calls as refusals, never in a wake letter (#251)"
      ),

      # oneiroi/xenia/influencer/wake.ex
      forwards("lib/oneiroi/xenia/influencer/wake.ex", "run/1", @carries),
      note("lib/oneiroi/xenia/influencer/wake.ex", "note/2"),

      # oneiroi/xenia/routes.ex
      other("lib/oneiroi/xenia/routes.ex", "@built_in", "a route key pattern, not words"),

      # oneiroi_web/controllers/agreement_controller.ex
      note("lib/oneiroi_web/controllers/agreement_controller.ex", "proposed_words/1"),
      forwards("lib/oneiroi_web/controllers/agreement_controller.ex", "tell/3", @carries),

      # oneiroi_web/controllers/ask_controller.ex
      forwards("lib/oneiroi_web/controllers/ask_controller.ex", "tell/5", @carries),

      # oneiroi_web/controllers/conversation_controller.ex
      other(
        "lib/oneiroi_web/controllers/conversation_controller.ex",
        "@citation_tools",
        "recorded tool names matched as keys"
      ),

      # oneiroi_web/controllers/feedback_json.ex
      other(
        "lib/oneiroi_web/controllers/feedback_json.ex",
        "memory/1",
        "a report kind, not words"
      ),
      other(
        "lib/oneiroi_web/controllers/feedback_json.ex",
        "report/0",
        "report kinds, not words"
      ),

      # oneiroi_web/controllers/file_controller.ex
      forwards("lib/oneiroi_web/controllers/file_controller.ex", "tell_withdrawn/4", @carries),

      # oneiroi_web/controllers/memory_controller.ex
      forwards("lib/oneiroi_web/controllers/memory_controller.ex", "send_letter/2", @carries),

      # oneiroi_web/controllers/needs_you_json.ex
      other(
        "lib/oneiroi_web/controllers/needs_you_json.ex",
        "@needs_you_kinds",
        "needs-you entry kinds, not words"
      ),
      other(
        "lib/oneiroi_web/controllers/needs_you_json.ex",
        "@waiting_kinds",
        "waiting entry kinds, not words"
      ),

      # oneiroi_web/controllers/piece_controller.ex
      forwards("lib/oneiroi_web/controllers/piece_controller.ex", "tell/5", @carries),

      # oneiroi_web/controllers/schedule_json.ex
      other(
        "lib/oneiroi_web/controllers/schedule_json.ex",
        "today_schema/0",
        "JSON field names, not words"
      ),

      # the tool files, whole
      whole_file("lib/oneiroi/brain/queue/queue_tools.ex"),
      whole_file("lib/oneiroi/brain/succession/succession_tools.ex"),
      whole_file("lib/oneiroi/brain/tools/runtime.ex"),
      whole_file("lib/oneiroi/brain/toolkit/action.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/bookmarks.ex"),
      whole_file("lib/oneiroi/brain/toolkit/citable.ex"),
      whole_file("lib/oneiroi/brain/plugins/contract.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/conversations.ex"),
      whole_file("lib/oneiroi/brain/tools/copies.ex"),
      whole_file("lib/oneiroi/brain/library/correspondence.ex"),
      whole_file("lib/oneiroi/brain/tools/custody.ex"),
      whole_file("lib/oneiroi/brain/library/documents.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/domains.ex"),
      whole_file("lib/oneiroi/brain/tools/family.ex"),
      whole_file("lib/oneiroi/brain/library/household.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/judgement.ex"),
      whole_file("lib/oneiroi/brain/library/letters.ex"),
      whole_file("lib/oneiroi/brain/library/library.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/memory_reports.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/nouns.ex"),
      whole_file("lib/oneiroi/brain/turn/oracle_tools.ex"),
      whole_file("lib/oneiroi/brain/tools/platform.ex"),
      whole_file("lib/oneiroi/brain/plugins/plugins.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/practice.ex"),
      whole_file("lib/oneiroi/brain/library/reader.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/schedule.ex"),
      whole_file("lib/oneiroi/brain/queue/sessions.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/seeds.ex"),
      whole_file("lib/oneiroi/brain/tools/soul.ex"),
      whole_file("lib/oneiroi/brain/library/source.ex"),
      whole_file("lib/oneiroi/brain/toolkit/structure.ex"),
      # The verb grammar's mapping and its spelling of calls (brain/tools#7, #9).
      whole_file("lib/oneiroi/brain/tools/verbs.ex"),
      whole_file("lib/oneiroi/brain/tools/verbs/mapping.ex"),
      whole_file("lib/oneiroi/brain/bookmarks/traversal.ex"),
      whole_file("lib/oneiroi/brain/plugins/splat_tool.ex")
    ]
  end

  @doc """
  The exact literals a note or forwards unit may hold that name a retired
  tool and are not words, each with its file, unit and reason. A listed
  exception that matches nothing fails.
  """
  def exceptions, do: []

  @doc "The folders a whole-file entry may sit in, and the files."
  def whole_file_roots,
    do: [
      "lib/oneiroi/brain/tools/",
      "lib/oneiroi/brain/toolkit/",
      "lib/oneiroi/brain/tools/runtime.ex",
      "lib/oneiroi/brain/succession/succession_tools.ex",
      "lib/oneiroi/brain/queue/queue_tools.ex",
      # The families that live in their own subsystems (brain#136).
      "lib/oneiroi/brain/bookmarks/bookmarks.ex",
      "lib/oneiroi/brain/bookmarks/conversations.ex",
      "lib/oneiroi/brain/bookmarks/domains.ex",
      "lib/oneiroi/brain/bookmarks/judgement.ex",
      "lib/oneiroi/brain/bookmarks/memory_reports.ex",
      "lib/oneiroi/brain/bookmarks/nouns.ex",
      "lib/oneiroi/brain/bookmarks/practice.ex",
      "lib/oneiroi/brain/bookmarks/schedule.ex",
      "lib/oneiroi/brain/bookmarks/seeds.ex",
      "lib/oneiroi/brain/bookmarks/traversal.ex",
      "lib/oneiroi/brain/library/correspondence.ex",
      "lib/oneiroi/brain/library/documents.ex",
      "lib/oneiroi/brain/library/household.ex",
      "lib/oneiroi/brain/library/letters.ex",
      "lib/oneiroi/brain/library/library.ex",
      "lib/oneiroi/brain/library/reader.ex",
      "lib/oneiroi/brain/library/source.ex",
      "lib/oneiroi/brain/plugins/contract.ex",
      "lib/oneiroi/brain/plugins/plugins.ex",
      "lib/oneiroi/brain/plugins/splat_tool.ex",
      "lib/oneiroi/brain/queue/sessions.ex",
      "lib/oneiroi/brain/turn/oracle_tools.ex"
    ]

  defp note(file, unit), do: %{file: file, unit: unit, kind: :note, reason: nil}

  defp forwards(file, unit, reason),
    do: %{file: file, unit: unit, kind: :forwards, reason: reason}

  defp other(file, unit, reason), do: %{file: file, unit: unit, kind: :other, reason: reason}
  defp whole_file(file), do: %{file: file, unit: :all, kind: :other, reason: @tools}
end
