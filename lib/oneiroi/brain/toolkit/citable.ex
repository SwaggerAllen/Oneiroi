defmodule Oneiroi.Brain.Toolkit.Citable do
  @moduledoc """
  Every string parameter of every write action, classified once
  (brain#215): citable, its words given as `content` or copied by
  reference with `from` (seshat#177), or not citable, with its reason.
  Keyed by canonical family and action (brain#192). The reasoned rows
  are in `systems/brain/tools.families.md`'s citable table; this is that
  table completed to every registered write action, and
  `test/oneiroi/brain/citable_table_test.exs` walks `Action.all/0` and
  fails on a write action's string parameter this table does not hold,
  so the next text action is classified the day it is registered.
  """

  # Why a parameter is what it is, said once.
  @reasons %{
    citable:
      "citable: a document whose words exist at a citation is copied by reference with from (seshat#177)",
    source: "the citation from copies (seshat#177): a source on a write, never an offset",
    name: "names a path, a record, a person, a place or a version; it is no document's body",
    choice: "a choice among named values",
    note: "her note on the act, why in her own words",
    statement: "a short structured statement whose value is that she wrote it",
    composition:
      "composition sent to a person or an audience: a document belongs in it as a citation its reader can follow, never as pasted bytes",
    sealed:
      "it carries her words out of a sealed turn to her chat, inside the seal's parties; only her own words cross a seal",
    own_words: "her own words about her own moments, kept in her voice",
    identity:
      "the identity files change one deliberate change at a time, in words chosen for them",
    question: "a question leaves as its words to a reader of its own; a document is cited in it",
    decision:
      "the record of a decision in the decider's words; a document is attached by citation",
    quoted:
      "his whole sentence, verbatim from the turn its source cites and checked against it (kumbukumbu/memory#5); never a document's words"
  }

  @table %{
    {"book", "unread"} => [name: ~w(slug unit)],
    {"bookmark", "accept"} => [own_words: ~w(line summary), name: ~w(ref)],
    {"bookmark", "add"} => [own_words: ~w(line summary), choice: ~w(register)],
    {"bookmark", "citation_restore"} => [note: ~w(note), name: ~w(target)],
    {"bookmark", "citation_revoke"} => [note: ~w(note), name: ~w(target)],
    {"bookmark", "decline"} => [note: ~w(note), name: ~w(ref)],
    {"bookmark", "extend"} => [],
    {"bookmark", "weigh"} => [name: ~w(status)],
    {"commitment", "keep"} => [note: ~w(note)],
    {"commitment", "make"} => [statement: ~w(text), name: ~w(to)],
    {"commitment", "release"} => [note: ~w(note)],
    {"contract", "agree"} => [note: ~w(note)],
    {"contract", "custody_answer"} => [
      name:
        ~w(buffer_id disposition expiry investigator provider purpose return_rung validation_digest)
    ],
    {"contract", "custody_revoke"} => [name: ~w(buffer_id)],
    {"contract", "decline"} => [note: ~w(note)],
    {"contract", "propose"} => [note: ~w(note), statement: ~w(prose)],
    {"contract", "renew"} => [note: ~w(note)],
    {"contract", "safe"} => [name: ~w(key), note: ~w(note)],
    {"correspondence", "correspondent_block"} => [
      name: ~w(identity name platform),
      note: ~w(note)
    ],
    {"correspondence", "correspondent_unblock"} => [name: ~w(identity platform), note: ~w(note)],
    {"correspondence", "reply_draft"} => [
      name: ~w(account platform thread to),
      composition: ~w(text)
    ],
    {"digest", "ask"} => [],
    {"document", "adopt"} => [name: ~w(path)],
    {"document", "archive"} => [name: ~w(path), note: ~w(why)],
    {"document", "classify"} => [name: ~w(domain path), note: ~w(note), choice: ~w(whose)],
    {"document", "edit"} => [name: ~w(path)],
    {"document", "move"} => [name: ~w(from to)],
    {"document", "publish"} => [name: ~w(commit path), note: ~w(note)],
    {"document", "remove"} => [name: ~w(path)],
    {"document", "write"} => [citable: ~w(content), source: ~w(from), name: ~w(base path)],
    {"habit", "cite"} => [statement: ~w(intention resume stance), name: ~w(turn)],
    {"habit", "define"} => [name: ~w(name), note: ~w(note), choice: ~w(stance)],
    {"habit", "revise"} => [name: ~w(name), choice: ~w(stance)],
    {"household", "edit"} => [
      citable: ~w(content),
      source: ~w(from),
      name: ~w(kept path),
      note: ~w(reason),
      choice: ~w(mode classification)
    ],
    {"household", "end_turn"} => [],
    {"household", "mute"} => [name: ~w(thread)],
    {"household", "opt_in"} => [name: ~w(thread)],
    {"household", "opt_out"} => [name: ~w(thread)],
    {"household", "post"} => [
      citable: ~w(content),
      name: ~w(doc kept kind path resident),
      note: ~w(reason),
      source: ~w(from),
      choice: ~w(mode space),
      statement: ~w(title)
    ],
    {"household", "profile"} => [note: ~w(note), choice: ~w(profile)],
    {"household", "promote"} => [
      name: ~w(act commit path resident),
      note: ~w(note reason),
      choice: ~w(space terms)
    ],
    {"household", "react"} => [name: ~w(glyph post thread), choice: ~w(space)],
    {"household", "register"} => [],
    {"household", "reply"} => [
      composition: ~w(content),
      name: ~w(kept resident thread to),
      note: ~w(reason),
      choice: ~w(space vote)
    ],
    {"household", "sign"} => [],
    {"household", "skip"} => [name: ~w(resident thread), choice: ~w(space)],
    {"household", "unpromote"} => [name: ~w(path)],
    {"household", "watch"} => [name: ~w(thread)],
    {"intention", "close"} => [choice: ~w(as), note: ~w(note)],
    {"intention", "record"} => [choice: ~w(target_kind), statement: ~w(text)],
    {"journal", "add"} => [name: ~w(day), choice: ~w(kind register), own_words: ~w(summary text)],
    {"journal", "done"} => [name: ~w(day)],
    {"judgement", "dispute_check"} => [statement: ~w(claim stance)],
    {"judgement", "dispute_settle"} => [note: ~w(note), choice: ~w(outcome), name: ~w(ref)],
    {"judgement", "figure_increment"} => [name: ~w(key), note: ~w(note)],
    {"judgement", "position_replace"} => [statement: ~w(statement)],
    {"judgement", "position_take"} => [statement: ~w(statement)],
    {"judgement", "prediction_log"} => [name: ~w(due), statement: ~w(statement)],
    {"kind", "define"} => [note: ~w(ask note), name: ~w(kind label)],
    {"kind", "gate"} => [name: ~w(kind), note: ~w(note)],
    {"kind", "gate_answer"} => [note: ~w(note)],
    {"letter", "forward"} => [sealed: ~w(text), name: ~w(to)],
    {"letter", "notify_witness"} => [],
    {"letter", "self_letter_write"} => [own_words: ~w(text)],
    {"letter", "send"} => [name: ~w(keepsake step to), composition: ~w(text)],
    {"memory", "citation_attach"} => [name: ~w(citation id), choice: ~w(kind), note: ~w(note)],
    {"memory", "citation_migration_answer"} => [choice: ~w(consent), note: ~w(note)],
    {"memory", "classification_answer"} => [name: ~w(id path), choice: ~w(kind), note: ~w(note)],
    {"memory", "disclosure_review"} => [choice: ~w(audience), composition: ~w(text), name: ~w(to)],
    {"memory", "domain_recategorize"} => [
      name: ~w(from to),
      choice: ~w(from_whose whose),
      note: ~w(note)
    ],
    {"memory", "domain_tag"} => [name: ~w(domain session turn), choice: ~w(whose)],
    {"memory", "feedback"} => [],
    {"memory", "keepsake_note"} => [name: ~w(name), note: ~w(why)],
    {"memory", "keepsake_register"} => [name: ~w(name)],
    {"memory", "record_classify"} => [name: ~w(domain id), choice: ~w(kind whose), note: ~w(note)],
    {"memory", "report"} => [
      name: ~w(account confirm found new old other subject version what),
      choice: ~w(kind),
      note: ~w(reason)
    ],
    {"memory", "report_answer"} => [note: ~w(note)],
    {"memory", "report_effect"} => [name: ~w(confirm), choice: ~w(move)],
    {"memory", "report_found"} => [name: ~w(confirm found)],
    {"memory", "splat_default"} => [statement: ~w(expression)],
    {"memory", "tag_apply"} => [name: ~w(slug target_id), choice: ~w(target_kind)],
    {"memory", "tag_propose"} => [note: ~w(note), name: ~w(slug)],
    {"oracle", "ask"} => [choice: ~w(audience), name: ~w(to)],
    {"platform", "approval_request"} => [name: ~w(act), note: ~w(why)],
    {"platform", "delivery_redo"} => [note: ~w(ask), choice: ~w(audience), name: ~w(to)],
    {"platform", "report"} => [statement: ~w(body), choice: ~w(kind), name: ~w(surface trace_id)],
    {"platform", "report_file"} => [statement: ~w(text)],
    {"platform", "theme_propose"} => [name: ~w(ground resident witness), note: ~w(note)],
    {"platform", "tool_request"} => [name: ~w(tool), note: ~w(why)],
    {"platform", "triage_convert"} => [
      name: ~w(delivered_by),
      choice: ~w(disposition),
      note: ~w(note)
    ],
    {"platform", "triage_move"} => [note: ~w(note), name: ~w(status)],
    {"plugin", "answer"} => [note: ~w(note)],
    {"plugin", "off"} => [name: ~w(key), note: ~w(note)],
    {"plugin", "propose"} => [choice: ~w(change), name: ~w(key), note: ~w(note)],
    {"presence", "read"} => [name: ~w(item)],
    {"presence", "stage"} => [name: ~w(item), choice: ~w(kind), composition: ~w(text)],
    {"queue", "label_define"} => [
      name: ~w(resident name),
      choice: ~w(space),
      decision: ~w(meaning note)
    ],
    {"queue", "label_retire"} => [name: ~w(resident name), choice: ~w(space), decision: ~w(note)],
    {"queue", "task_labels"} => [name: ~w(resident), choice: ~w(space)],
    {"queue", "mark"} => [name: ~w(resident answerer), choice: ~w(space), decision: ~w(question)],
    {"queue", "mark_concern"} => [name: ~w(resident), choice: ~w(space), decision: ~w(concern)],
    {"queue", "mark_answer"} => [
      name: ~w(resident),
      choice: ~w(space answer class),
      decision: ~w(note outcome)
    ],
    {"queue", "mark_refer"} => [
      name: ~w(resident),
      choice: ~w(space recommendation),
      decision: ~w(note outcome)
    ],
    {"queue", "mark_withdraw"} => [name: ~w(resident), choice: ~w(space), decision: ~w(reason)],
    {"queue", "batch_make"} => [
      name: ~w(resident name preview),
      choice: ~w(space position),
      decision: ~w(rule)
    ],
    {"queue", "batch_edit"} => [
      name: ~w(resident name preview),
      choice: ~w(space),
      decision: ~w(rule)
    ],
    {"queue", "batch_open"} => [name: ~w(resident), choice: ~w(space)],
    {"queue", "batch_close"} => [name: ~w(resident), choice: ~w(space)],
    {"queue", "batch_delete"} => [name: ~w(resident), choice: ~w(space), decision: ~w(note)],
    {"queue", "task_project"} => [
      name: ~w(resident project),
      choice: ~w(space),
      decision: ~w(note)
    ],
    {"queue", "task_priority"} => [name: ~w(resident), choice: ~w(space priority)],
    {"queue", "batch_place"} => [name: ~w(resident), choice: ~w(space at)],
    {"queue", "batch_unplace"} => [name: ~w(resident), choice: ~w(space)],
    {"queue", "backlog_move"} => [name: ~w(resident), choice: ~w(space to)],
    {"queue", "bulk"} => [name: ~w(resident), choice: ~w(space)],
    {"queue", "restore"} => [name: ~w(resident), choice: ~w(space)],
    {"queue", "task_reset"} => [
      name: ~w(resident template),
      choice: ~w(space),
      decision: ~w(reason)
    ],
    {"queue", "answer"} => [decision: ~w(answer), name: ~w(question resident), choice: ~w(space)],
    {"queue", "archive"} => [decision: ~w(note), name: ~w(resident), choice: ~w(space)],
    {"queue", "decide"} => [
      name: ~w(act pin resident return_to),
      decision: ~w(note),
      choice: ~w(outcome space)
    ],
    {"queue", "drop"} => [decision: ~w(note), name: ~w(resident), choice: ~w(space)],
    {"queue", "fill_slot"} => [name: ~w(artifact resident slot), choice: ~w(space)],
    {"queue", "gate"} => [
      name: ~w(guards resident review template),
      choice: ~w(change space),
      decision: ~w(note)
    ],
    {"queue", "move"} => [
      name: ~w(act artifact assignee resident session_key),
      choice: ~w(move space),
      decision: ~w(note reason result)
    ],
    {"queue", "project_open"} => [name: ~w(name resident slug), choice: ~w(space)],
    {"queue", "question"} => [
      name: ~w(answerer resident subject supersedes),
      decision: ~w(asks decision discussion lean),
      choice: ~w(space)
    ],
    {"queue", "question_withdraw"} => [
      decision: ~w(note),
      name: ~w(question resident),
      choice: ~w(space)
    ],
    {"queue", "task_document"} => [name: ~w(citation resident role), choice: ~w(space)],
    {"queue", "task_edit"} => [decision: ~w(note), name: ~w(resident), choice: ~w(space)],
    {"queue", "task_note"} => [decision: ~w(note), name: ~w(resident), choice: ~w(space)],
    {"queue", "task_open"} => [
      decision: ~w(outcome title),
      name: ~w(owner project resident slug source_act template),
      choice: ~w(space)
    ],
    {"queue", "triage_accept"} => [
      decision: ~w(note),
      name: ~w(resident template),
      choice: ~w(space priority)
    ],
    {"queue", "triage_drop"} => [decision: ~w(note), name: ~w(resident), choice: ~w(space)],
    {"queue", "triage_fold"} => [
      decision: ~w(note),
      name: ~w(owing read resident),
      choice: ~w(space)
    ],
    {"queue", "task_wait"} => [decision: ~w(note reason), name: ~w(resident), choice: ~w(space)],
    {"queue", "template_define"} => [
      name: ~w(from name resident),
      choice: ~w(space),
      decision: ~w(title)
    ],
    {"research", "ask"} => [question: ~w(question)],
    {"session", "fire"} => [decision: ~w(outcome prompt)],
    {"rounds", "extend"} => [note: ~w(note)],
    {"scene", "write"} => [
      name: ~w(day from_time from_turn to_time to_turn),
      own_words: ~w(mood summary title),
      note: ~w(note),
      choice: ~w(register)
    ],
    {"schedule", "free_time_once"} => [name: ~w(day time)],
    {"schedule", "free_time_plan"} => [statement: ~w(text)],
    {"schedule", "free_time_set"} => [],
    {"schedule", "work_consent"} => [name: ~w(citation)],
    {"schedule", "work_session_share"} => [name: ~w(session_key), note: ~w(note)],
    {"noun", "record"} => [
      statement: ~w(text refers),
      quoted: ~w(quote),
      choice: ~w(op kind status),
      name:
        ~w(noun source observed other supersedes disagrees domain person part side from until changes at occurrence with zone proposal)
    ],
    {"seed", "cite"} => [statement: ~w(intention journal resume stance), name: ~w(turn)],
    {"seed", "graduate"} => [choice: ~w(door to_kind), name: ~w(door_turn to_id), note: ~w(note)],
    {"seed", "plant"} => [statement: ~w(text)],
    {"seed", "wilt"} => [],
    {"soul", "annotate"} => [identity: ~w(note)],
    {"soul", "cite"} => [statement: ~w(intention resume stance)],
    {"soul", "edit"} => [identity: ~w(content text), name: ~w(file), choice: ~w(op)],
    {"soul", "edit_accept"} => [note: ~w(note), name: ~w(ref)],
    {"soul", "edit_decline"} => [note: ~w(note), name: ~w(ref)],
    {"soul", "identity_file_retire"} => [choice: ~w(file), note: ~w(note)],
    {"soul", "revision_accept"} => [note: ~w(note)],
    {"soul", "revision_add"} => [
      choice: ~w(kind),
      identity: ~w(note text),
      name: ~w(target_id target_kind)
    ],
    {"soul", "revision_decline"} => [note: ~w(note)],
    {"soul", "wash_resolve"} => [choice: ~w(decision), note: ~w(note), name: ~w(ref)],
    {"source", "external_add"} => [name: ~w(url)],
    {"source", "external_fetch"} => [],
    {"source", "route_ask"} => [name: ~w(key), note: ~w(note)],
    {"source", "route_define"} => [
      name: ~w(key kind label),
      note: ~w(note),
      statement: ~w(profile prompt)
    ],
    {"state", "clear"} => [name: ~w(key)],
    {"state", "set"} => [name: ~w(key), statement: ~w(text)],
    {"succession", "c0"} => [
      name: ~w(citation label name resident),
      note: ~w(note),
      choice: ~w(operation),
      statement: ~w(text)
    ],
    {"succession", "consent"} => [note: ~w(note)],
    {"succession", "decline"} => [note: ~w(note)],
    {"succession", "encounter"} => [choice: ~w(operation), note: ~w(reason)],
    {"succession", "evidence"} => [choice: ~w(operation), statement: ~w(text)],
    {"succession", "farewell"} => [note: ~w(note), choice: ~w(operation), name: ~w(resident)],
    {"succession", "judge"} => [
      statement: ~w(answer argument evidence),
      choice: ~w(category operation uncertainty),
      name: ~w(resident tag)
    ],
    {"succession", "next"} => [choice: ~w(choice), note: ~w(note)],
    {"succession", "nominate"} => [name: ~w(model), note: ~w(note)],
    {"succession", "nominee"} => [note: ~w(note), choice: ~w(operation)],
    {"succession", "open"} => [note: ~w(note)],
    {"succession", "packet"} => [own_words: ~w(content), choice: ~w(operation)],
    {"succession", "panel"} => [name: ~w(name resident), note: ~w(note), choice: ~w(operation)],
    {"succession", "pool"} => [name: ~w(model), note: ~w(note), choice: ~w(operation)],
    {"succession", "propose"} => [note: ~w(note)],
    {"succession", "question"} => [
      name: ~w(name resident),
      note: ~w(note),
      choice: ~w(operation),
      statement: ~w(text)
    ],
    {"succession", "results"} => [choice: ~w(operation), name: ~w(resident)],
    {"succession", "room"} => [
      statement: ~w(answer basis claim consequence evidence text),
      name: ~w(model resident),
      note: ~w(note),
      choice: ~w(operation)
    ],
    {"succession", "screen"} => [note: ~w(note), choice: ~w(operation)],
    {"succession", "stop"} => [note: ~w(note)],
    {"succession", "tag"} => [
      note: ~w(definition note),
      choice: ~w(operation),
      name: ~w(slug tag)
    ],
    {"writing", "discuss"} => [name: ~w(slug)],
    {"surface", "set_core"} => [],
    {"surface", "set_kind"} => [name: ~w(kind)],
    {"surface", "define"} => [name: ~w(name previous_name)],
    {"surface", "remove"} => [name: ~w(name)],
    {"surface", "adopt"} => [name: ~w(name)],
    {"surface", "decline"} => [],
    {"surface", "co_use"} => []
  }

  @doc "The table: `{family, action}` to `[reason: [parameter]]`."
  @spec table() :: %{{String.t(), String.t()} => keyword([String.t()])}
  def table, do: @table

  @doc "Each reason's words."
  @spec reasons() :: %{atom() => String.t()}
  def reasons, do: @reasons

  @doc "The reason a write action's string parameter carries, or nil when the table does not hold it."
  @spec reason(String.t(), String.t(), String.t()) :: atom() | nil
  def reason(family, action, param) do
    @table
    |> Map.get({family, action}, [])
    |> Enum.find_value(fn {why, params} -> if param in params, do: why end)
  end

  @doc "Whether the action takes its words by reference: `from` as a source (seshat#177)."
  @spec citable?(String.t(), String.t()) :: boolean()
  def citable?(family, action), do: reason(family, action, "from") == :source

  @doc """
  The one sentence the citable actions' descriptions carry for `from`
  (brain#215), and so their help.
  """
  @spec from_sentence() :: String.t()
  def from_sentence,
    do:
      "Instead of content, from takes a citation, never both: its words are copied whole, untransformed, as your own read of it opens them (your file or a housemate's, house or workspace document, or a code file, at its commit; a letter or a transcript turn by its fixed rendering), and the copy records its source; a copy reaches no one its source's readers do not, and proves only what its audience could read when it was made."

  @doc "The description of the `from` parameter on a citable action."
  @spec from_param() :: map()
  def from_param,
    do: %{
      type: "string",
      description:
        "a citation whose words become this document's, copied whole by reference (seshat#177): a path in your library, your own or a housemate's citation, a house or succession document, a code file at its pin, a letter or a transcript turn"
    }
end
