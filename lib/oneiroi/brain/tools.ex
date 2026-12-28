defmodule Oneiroi.Brain.Tools do
  @moduledoc """
  The brain's tools (spec §5, §8; `systems/brain/tools.md`): the tool
  families' runtime, the surface a turn opens, the tool calls kept and
  their use counts. This module is the subsystem's facade; the runtime
  itself is `Oneiroi.Brain.Tools.Runtime`.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Kvasir,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      SurfacePruneWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      SurfaceRecordWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      ToolUseWorker
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :tools

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:tool_gate_malformed_margin_points, "BRAIN_TOOL_GATE_MALFORMED_MARGIN_POINTS",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "the most the tool-family release gate may add to malformed calls, in percentage points (brain#197)"},
      {:co_use_min_share_percent, "BRAIN_CO_USE_MIN_SHARE_PERCENT",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage: "minimum pooled pair share in percent for proposing a selection (brain#195)"},
      {:co_use_min_pair_turns, "BRAIN_CO_USE_MIN_PAIR_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage: "minimum pooled pair turns for proposing a selection (brain#195)"},
      {:co_use_decline_quiet_days, "BRAIN_CO_USE_DECLINE_QUIET_DAYS",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage: "days a declined pair stays quiet before a new qualification (brain#195)"},
      {:co_use_retention_weeks, "BRAIN_CO_USE_RETENTION_WEEKS",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage: "rolling ISO weeks of private co-use rows, including the current week (brain#195)"},
      {:tool_grammar, "BRAIN_TOOL_GRAMMAR",
       cast: &__MODULE__.cast_grammar/1,
       default: "nouns",
       usage:
         "the tool grammar a turn opens with (brain/tools#2): nouns, the noun families, or verbs, the verb tools; read when a turn opens and kept for that turn"},
      {:tool_use_daily_retention_days, "BRAIN_TOOL_USE_DAILY_RETENTION_DAYS",
       cast: :integer,
       default: "180",
       tag: :bound,
       usage: "UTC days of tool-use counts retained before folding them into months (brain#211)"}
    ]

  @doc false
  def cast_grammar("nouns"), do: {:ok, :nouns}
  def cast_grammar("verbs"), do: {:ok, :verbs}

  def cast_grammar(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected nouns or verbs"}
  end

  @doc false
  def errors,
    do: [
      {:brain_tool_gate_invalid,
       "the tool-family comparison is missing valid registered evidence (brain#197)",
       remedy:
         "check the exact model, fixture revision, and complete scored records for both surfaces"},
      {:brain_surface_private_required,
       "co-use rows require the resident's own private solo turn",
       remedy: "open private free time under the current agreement"},
      {:brain_surface_owner_required,
       "only the resident may change her surface during her own turn",
       remedy: "change saved settings from the resident's turn"},
      {:brain_surface_invalid,
       "the surface action or its arguments do not name an available change",
       remedy: "check the action and its arguments in surface help"},
      {:brain_surface_accounting_failed,
       "the completed turn's co-use count could not be recorded",
       remedy: "the capture already finished; inspect the accounting failure in the platform log"},
      {:brain_tool_raised, "a tool failed inside the platform; the turn went on without it",
       remedy: "nothing for her to do; the log line carries the cause for the platform's team"}
    ]

  @doc false
  def children,
    do: [
      # The button to Lily (gaia#20): each platform report a letter.
      Oneiroi.Brain.Tools.Triage
    ]

  @doc false
  def oban_queues,
    do: [
      {:brain_tool_use, cron: [{"0 0 * * *", Oneiroi.Brain.Tools.ToolUseWorker}]},
      {:brain_surface, cron: [{"0 0 * * *", Oneiroi.Brain.Tools.SurfacePruneWorker}]}
    ]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Tools.Soul, 7},
      {Oneiroi.Brain.Tools.Platform, 15},
      {Oneiroi.Brain.Tools.Custody, 20},
      {Oneiroi.Brain.Tools.SurfaceTools, 25}
    ]

  alias Oneiroi.Brain.Tools.Runtime
  alias Oneiroi.Brain.Tools.Sessions
  alias Oneiroi.Brain.Tools.Surface
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Tools.ToolCallView
  alias Oneiroi.Brain.Tools.ToolFamilyGate
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Brain.Tools.Verbs

  @doc "See `Oneiroi.Brain.Tools.Runtime.execute/3`."
  defexport(execute(name, arguments, turn), do: Runtime.execute(name, arguments, turn))

  @doc "See `Oneiroi.Brain.Tools.Runtime.execute/4`."
  defexport(execute(name, arguments, turn, opts),
    do: Runtime.execute(name, arguments, turn, opts)
  )

  @doc "See `Oneiroi.Brain.Tools.Runtime.grammar/1`."
  defexport(grammar(turn), span: false, do: Runtime.grammar(turn))

  @doc "See `Oneiroi.Brain.Tools.Verbs.respell/1`."
  defexport(respell(text), span: false, do: Verbs.respell(text))

  @doc "See `Oneiroi.Brain.Tools.Verbs.respell/2`."
  defexport(respell(text, kept), span: false, do: Verbs.respell(text, kept))

  @doc "See `Oneiroi.Brain.Tools.Runtime.trial/3`."
  defexport(trial(name, arguments, turn), do: Runtime.trial(name, arguments, turn))

  @doc "See `Oneiroi.Brain.Tools.Runtime.run/3`."
  defexport(run(name, arguments, turn), do: Runtime.run(name, arguments, turn))

  @doc "The tools/list entries, including MCP turn attribution (brain#216)."
  defexport(mcp_listing(turn), do: Runtime.mcp_listing(turn))

  @doc "A refusal before execute. MCP supplies only the dispatcher selector."
  defexport(refused_before_execute(turn, name, selector),
    do: Runtime.refused_before_execute(turn, name, selector)
  )

  @doc "Open the definitions and notices once for a turn (brain#193)."
  defexport(open_surface(turn), do: Runtime.open_surface(turn))

  @doc "The opened tool list for a resident request."
  defexport(definitions_for(resident_id), do: Runtime.definitions_for(resident_id))

  @doc "The opened tool list for a resident request."
  defexport(definitions_for(resident_id, turn), do: Runtime.definitions_for(resident_id, turn))

  @doc "The memory feedback action alone, for a final request after working rounds."
  defexport(feedback_definition(turn), do: Runtime.feedback_definition(turn))

  @doc "The receipt label of a write, including writes captured before cutover."
  defexport(receipt_action(arg1, raw), span: false, do: Runtime.receipt_action(arg1, raw))

  @doc "Resolve a flat name for historical readers and isolated fixtures."
  defexport(previous_action(name), span: false, do: Runtime.previous_action(name))

  @doc "The canonical identity to name when a stop drops a call."
  defexport(call_label(family, raw), span: false, do: Runtime.call_label(family, raw))

  @doc "The argument contract for a canonical action, without executing it."
  defexport(action_spec(family, raw), span: false, do: Runtime.action_spec(family, raw))

  @doc "The action kind for a call emitted on the current surface."
  defexport(call_kind(family, raw), span: false, do: Runtime.call_kind(family, raw))

  @doc "See `Oneiroi.Brain.Tools.Runtime.wire_arguments/1`."
  defexport(wire_arguments(raw), span: false, do: Runtime.wire_arguments(raw))

  @doc "A call's arguments as an object: `null` or nothing is `%{}`, and so is anything that reads as no object."
  defexport(decode_arguments(raw), span: false, do: Runtime.decode_arguments(raw))

  @doc "See `Oneiroi.Brain.Tools.Runtime.not_done/0`."
  defexport(not_done(), span: false, do: Runtime.not_done())

  @doc "A turn's calls in order, as `reader` may list them; `:not_found` when the turn is not the reader's to open."
  defexport(tool_calls(reader, resident_id, turn_ref),
    do: ToolCallView.list(reader, resident_id, turn_ref)
  )

  @doc "One call whole, its number counted from 1 in the turn; `{:past, count}` past the turn's last."
  defexport(tool_call(reader, resident_id, turn_ref, number),
    do: ToolCallView.call(reader, resident_id, turn_ref, number)
  )

  @doc "A call as plain text, for her `transcript` read: every part whole, in the view's order."
  defexport(tool_call_text(call), span: false, do: ToolCallView.text(call))

  @doc "See `Oneiroi.Brain.Tools.Sessions.toolset/2`."
  defexport(sessions_toolset(named, offered), do: Sessions.toolset(named, offered))

  @doc "See `Oneiroi.Brain.Tools.Sessions.scope/2`."
  defexport(sessions_scope(entries, household_id), do: Sessions.scope(entries, household_id))

  @doc "See `Oneiroi.Brain.Tools.Surface.turn_open/1`."
  defexport(surface_turn_open(resident_id), do: Surface.turn_open(resident_id))

  @doc "See `Oneiroi.Brain.Tools.Surface.turn_end/2`."
  defexport(surface_turn_end(id, arg2), do: Surface.turn_end(id, arg2))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.normalize/1`."
  defexport(normalize_surface_kind(value), span: false, do: SurfaceKind.normalize(value))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.families_of/1`."
  defexport(surface_families(arg1), span: false, do: SurfaceKind.families_of(arg1))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.put_families/2`."
  defexport(put_surface_families(turn, families),
    span: false,
    do: SurfaceKind.put_families(turn, families)
  )

  @doc "Build the turn's surface state from its explicit opening choices."
  defexport(surface_state(kind), span: false, do: SurfaceKind.state(kind))

  @doc "Build the turn's surface state from its explicit opening choices."
  defexport(surface_state(kind, additions), span: false, do: SurfaceKind.state(kind, additions))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.opened/2`."
  defexport(surface_opened(opts, path), span: false, do: SurfaceKind.opened(opts, path))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.put_consent/2`."
  defexport(put_surface_consent(turn, token),
    span: false,
    do: SurfaceKind.put_consent(turn, token)
  )

  @doc "See `Oneiroi.Brain.Tools.Sessions.session_of/1`."
  defexport(session_of(turn), span: false, do: Sessions.session_of(turn))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.kind_of/1`."
  defexport(surface_kind_of(arg1), span: false, do: SurfaceKind.kind_of(arg1))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.additions_of/1`."
  defexport(surface_additions(arg1), span: false, do: SurfaceKind.additions_of(arg1))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.opened_of/1`."
  defexport(surface_opened_of(arg1), span: false, do: SurfaceKind.opened_of(arg1))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.consent_of/1`."
  defexport(surface_consent(arg1), span: false, do: SurfaceKind.consent_of(arg1))

  @doc "See `Oneiroi.Brain.Tools.SurfaceKind.opened_at/1`."
  defexport(surface_opened_at(arg1), span: false, do: SurfaceKind.opened_at(arg1))

  @doc "The intended kind for an interactive message, from the authorized conversation and role."
  defexport(interactive_surface(resident_id, session_key),
    do: SurfaceKind.interactive(resident_id, session_key)
  )

  @doc "See `Oneiroi.Brain.Tools.ToolFamilyGate.plan/0`."
  defexport(tool_family_gate_plan(), do: ToolFamilyGate.plan())

  @doc "Compares registered evidence without rounding rates before the decision."
  defexport(tool_family_gate_compare(flat, family), do: ToolFamilyGate.compare(flat, family))

  @doc "Compares registered evidence without rounding rates before the decision."
  defexport(tool_family_gate_compare(flat, family, margin),
    do: ToolFamilyGate.compare(flat, family, margin)
  )

  @doc "Reports after web authorization, subject to the current agreement on each read (brain#214)."
  @spec tool_use({:witness | :household, String.t()} | :platform) :: [map()] | nil
  defexport tool_use(audience) do
    case audience do
      {:witness, id} -> ToolUse.witness(id)
      {:household, account} -> ToolUse.household(account)
      :platform -> ToolUse.platform()
    end
  end

  @doc "Every tool's definition as the model is sent it, all families offered."
  defexport(definitions(), span: false, do: Runtime.definitions())

  @doc "Every tool's spec, the surface's own among them."
  defexport(specs(), span: false, do: Runtime.specs())

  @doc "The spec named, or nil."
  defexport(spec(name), span: false, do: Runtime.spec(name))

  @doc "The tool keys this turn is offered, each `family action`."
  defexport(offered_keys(turn), span: false, do: Runtime.offered_keys(turn))
end
