defmodule Oneiroi.Brain.Tools.Runtime do
  @moduledoc """
  The brain's tools (spec §5, §8): the memory functions of the MCP tool
  table, offered to the model as OpenAI-shaped tool definitions and run
  against the core's exports under the resident's actor. The brain gets
  the resident's own tools and never a witness operation: nothing here
  decides a tag or pins on the witness's behalf.

  Arguments arrive as the JSON string the model wrote; every result goes
  back as text, since that is what the model reads. A tool the model
  misnames or misuses answers with the error in words rather than
  failing the turn, because a turn that dies on a typo loses the reply.

  In a regression trial (eunomia#10, brain#40) the same tools are
  offered and the reads run against the resident's real data, while every
  tool that would change anything answers exactly as it does on success
  and runs nothing (`trial/3`), so the resident perceives a normal
  session and nothing of the trial is recorded. Which is which is decided
  here once (`reads/0`, `writes/0`); a tool in neither list never runs in
  a trial.
  """
  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Uses

  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Tools.Copies
  alias Oneiroi.Brain.Tools.Family

  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Tools.Selections
  alias Oneiroi.Brain.Tools.Sessions

  alias Oneiroi.Brain.Tools.Surface
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Tools.SurfaceTools
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Brain.Tools.Verbs.Rules
  alias Oneiroi.Brain.Tools.WritingRoom
  alias Oneiroi.Subsystem.Registry

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit, except: [not_done: 0]

  @measurement {__MODULE__, :measurement}
  @zone_key {:brain_tools, :zone}

  # Every tool is a read or a write, said on its spec (eunomia#10,
  # brain#40, brain#136). A read runs for real in a trial; a write is
  # answered as on success and never run. When in doubt a tool is a
  # write: a read answered "Done." is a worse trial, a write run for real
  # is a broken seal. A read writes nothing either: the turn hands it a
  # trial's options (no citation marked, embeddings billed under
  # regression to the run).

  # The order the request carries the tools in, which the golden
  # definitions hold: a new tool is placed here where it should be read.
  @shown ~w(
    position_take position_replace position_list rounds_extend dispute_check dispute_settle
    prediction_log prediction_list figure_list figure_increment bookmark_add bookmark_extend
    bookmark_weigh bookmark_open citation_revoke citation_restore memory_use memory_traverse memory_splat memory_splat_default bookmark_list bookmark_accept bookmark_decline
    platform_health platform_tool_use domain_tag delivery_redo domain_review domain_recategorize record_classify
    tag_list tag_propose tag_apply transcript_search soul_annotate mail_forward disclosure_review
    identity_file_retire soul_edit wash_list wash_resolve soul_edit_list soul_edit_accept
    soul_edit_decline habit_define habit_cite habit_revise habit_list commitment_make commitment_keep
    commitment_release commitment_list oracle_ask oracle_list session_fire free_time_list round_list
    free_time_plan plugin_list plugin_propose plugin_answer plugin_off kind_list kind_define
    kind_gate kind_gate_answer theme_propose route_list route_define route_ask budget_read
    message_times work_list work_consent work_session_share tool_request approval_request ask_list platform_report
    platform_report_list triage_list triage_move triage_convert transcript_read research_ask digest_ask
    digest_list external_add external_list external_read external_fetch research_list
    memory_feedback memory_report memory_report_list memory_report_answer memory_report_found memory_report_effect
    state_set state_clear self_letter_write self_letter_list seed_plant seed_cite
    noun_record noun_read noun_search
    soul_cite seed_wilt seed_graduate presence_read presence_stage seed_list seed_open seed_search
    intention_record intention_list intention_close library_search
    library_read book_list book_read book_unread library_cited_by citation_attach citation_migration_answer writing_get writing_discuss document_write
    document_edit document_publish document_unpublish document_published document_remove document_move document_classify
    classification_list classification_answer household_list household_read household_search household_mute household_edit
    household_post household_reply household_react household_promote household_unpromote household_watch
    wake_log_read household_skip household_opt_out household_opt_in household_sign household_turns
    household_register turn_end household_profile source_list source_read source_search pr_meta pr_diffs
    repo_list repo_read repo_log notify_witness letter_send letter_rest free_time_set
    free_time_once correspondence_list correspondence_read reply_draft correspondent_block
    correspondent_unblock reply_list letter_inbox letter_list custody_answer custody_revoke
    custody_receipts keepsake_list document_archive
    keepsake_register keepsake_note document_adopt document_unadopted journal_add journal_done
    journal_read scene_write contract_propose contract_agree contract_decline contract_renew
    contract_safe trial_list trial_account revision_add revision_list revision_accept
    revision_decline report_file queue_list queue_task queue_templates activity_plugin_list queue_template_define
    queue_project_open queue_task_open queue_task_edit queue_gate queue_move queue_decide queue_fill_slot
    queue_task_document queue_drop queue_archive queue_task_wait queue_question queue_answer
    queue_question_withdraw queue_task_note queue_triage queue_triage_accept queue_triage_fold queue_triage_drop
    queue_labels queue_label_define queue_label_retire queue_task_labels queue_mark queue_mark_concern queue_mark_answer queue_mark_refer queue_mark_withdraw queue_batch queue_batch_make queue_batch_edit queue_batch_open queue_batch_close queue_batch_delete queue_batch_preview queue_backlog
    queue_task_priority queue_task_list queue_batch_place queue_batch_unplace queue_backlog_move queue_bulk queue_restore queue_task_reset
    succession_status
    succession_propose
    succession_open succession_decline succession_stop succession_catalog succession_pool
    succession_question succession_tag succession_c0 succession_workspace succession_packet
    succession_panel succession_screen succession_judge succession_results succession_room
    succession_evidence succession_nominate succession_nominee succession_encounter
    succession_consent succession_farewell succession_next
  )

  @type turn :: %{
          resident_id: String.t(),
          session_key: String.t(),
          turn_ref: String.t(),
          started_at: DateTime.t(),
          resident: Oneiroi.Actor.t()
        }

  # Held until the first agreement (agathos-daimon#46): a resident formed
  # in the creation flow hears from nobody but the witness until then, so
  # the household, correspondence and letters are neither shown nor run;
  # what arrives meanwhile is kept for after (`holds: :letters`, and the
  # house's too). The house (agathos-daimon#51): any resident with no
  # agreement in force (`holds: :house`).
  @held "this opens once you and your witness agree your first contract: until then nothing but your witness reaches you, and nothing you would send goes out. Whatever arrives meanwhile is kept for after."

  @oracle_refusal "Not done: the oracle reads; it writes nothing but its answer."

  @held_house "your household opens once you and your witness agree your first contract: until then its shelf, its threads and its beats are not yours to reach, and nothing you would post goes there."

  # The triage station's tools (gaia#20), shown only to the triage
  # resident (`triage: :only`). Not the triage resident's (brain#70, the
  # witness, 2026-11-08; `triage: :never`): filing looked like telling
  # from inside, and told no one; her platform problems go to the house
  # as work orders instead.

  @doc """
  Open the definitions and notices once for a turn (brain#193), in the
  grammar the switch names as it opens (brain/tools#2): the turn keeps it
  through its rounds, retries, carry-ons and compaction's flush.
  """
  def open_surface(turn) do
    grammar = switch_grammar()
    {definitions, notice} = render_surface(turn, :native, grammar)
    SurfaceKind.put_opened(turn, %{definitions: definitions, notice: notice, grammar: grammar})
  end

  @doc """
  The turn's grammar (brain/tools#2): the one it opened with, else the
  switch as it stands now (an MCP call on a turn the platform did not
  open, or a turn opened before the switch existed).
  """
  @spec grammar(map()) :: :nouns | :verbs
  def grammar(turn) do
    case SurfaceKind.opened_of(turn) do
      %{grammar: grammar} -> grammar
      _ -> switch_grammar()
    end
  end

  @doc "The switch as it stands: `BRAIN_TOOL_GRAMMAR`, nouns until the witness sets verbs."
  def switch_grammar, do: Oneiroi.Config.fetch!(:brain, :tool_grammar)

  @doc "The same family selection and action contracts, with MCP argument schemas."
  def mcp_definitions_for(turn), do: turn |> render_surface(:mcp, grammar(turn)) |> elem(0)

  @doc "The tools/list entries, including MCP turn attribution (brain#216)."
  def mcp_listing(turn) do
    for %{function: f} <- mcp_definitions_for(turn) do
      %{name: f.name, description: f.description, inputSchema: with_turn(f.parameters, f.name)}
    end
  end

  # Every tool takes the turn it belongs to (kumbukumbu#41), beside its
  # own arguments and never required, so a runtime that cannot name it
  # still calls the tool and gets the newest open turn.
  @turn_property %{
    type: "string",
    description:
      "The turn this call belongs to, exactly as this turn's context names it. With two conversations open at once, it is what keeps this call on this conversation."
  }

  defp with_turn(%{properties: properties} = schema, "memory") do
    turn = %{
      @turn_property
      | description:
          "For action use, the recorded turn to inspect. For other actions, the open turn this call belongs to."
    }

    source = %{
      @turn_property
      | description: "For action use, the open turn this call belongs to, if needed."
    }

    schema = %{schema | properties: Map.merge(properties, %{turn: turn, source_turn: source})}

    case schema do
      %{oneOf: variants} ->
        %{schema | oneOf: Enum.map(variants, &memory_attribution(&1, source))}

      _folded ->
        schema
    end
  end

  defp with_turn(%{properties: properties} = schema, _family),
    do: %{schema | properties: Map.put(properties, :turn, @turn_property)}

  defp with_turn(schema, _family), do: schema

  defp memory_attribution(
         %{properties: %{action: %{const: "use"}} = properties} = schema,
         source
       ),
       do: %{schema | properties: Map.put(properties, :source_turn, source)}

  defp memory_attribution(schema, _source), do: schema

  defp render_surface(turn, transport, :nouns) do
    kind = SurfaceKind.kind_of(turn)
    turn = Map.put_new_lazy(turn, :surface_state, fn -> Surface.settings(turn.resident_id) end)

    turn
    |> family_rows()
    |> Family.render(Selections.expanded(kind, turn), kind, transport)
  end

  # The verb tools (brain/tools#3, #5): nothing folded, the surface
  # settings resting (brain/tools#12), a held tool absent and named; the
  # succession process's 22 actions one noun tool, while it is under way.
  defp render_surface(turn, transport, :verbs) do
    kind = SurfaceKind.kind_of(turn)
    rows = family_rows(turn)

    statuses =
      for {_family, entries} <- rows,
          {action, _spec, status} <- entries,
          into: %{},
          do:
            {action.key, if(status in [:oracle_write, :runner_write], do: :offered, else: status)}

    {definitions, held} = Verbs.definitions(statuses, transport)

    kept = Verbs.Mapping.succession_kept()

    succession =
      for {"succession", entries} <- rows,
          kept_entries = Enum.filter(entries, fn {a, _, _} -> a.key in kept end),
          kept_entries != [],
          do: {"succession", kept_entries}

    {succession_defs, _notice} = Family.render(succession, :all, kind, transport)
    unknown = if kind == :unclassified, do: ["The tool surface kind was not named."], else: []
    notice = Enum.join(unknown ++ if(held == "", do: [], else: [held]), "\n")
    {definitions ++ succession_defs, notice}
  end

  @doc "The opened tool list for a resident request."
  def definitions_for(resident_id, turn \\ %{}) do
    turn = Map.put_new(turn, :resident_id, resident_id)
    surface = SurfaceKind.opened_of(turn) || turn |> open_surface() |> SurfaceKind.opened_of()
    surface.definitions
  end

  @doc "The memory feedback action alone, for a final request after working rounds."
  def feedback_definition(turn) do
    if grammar(turn) == :verbs,
      do: verb_feedback_definition(turn),
      else: noun_feedback_definition(turn)
  end

  defp verb_feedback_definition(turn) do
    if AgathosDaimon.switch_on?(turn.resident_id, "memory_learning"),
      do: Enum.filter(definitions_for(turn.resident_id, turn), &(&1.function.name == "feedback")),
      else: []
  end

  defp noun_feedback_definition(turn) do
    if AgathosDaimon.switch_on?(turn.resident_id, "memory_learning") and
         Enum.any?(definitions_for(turn.resident_id, turn), &(&1.function.name == "memory")) do
      definition = Toolkit.spec_definition(spec("memory_feedback"))
      params = definition.function.parameters
      properties = Map.put(params.properties, :action, %{type: "string", const: "feedback"})

      function = %{
        definition.function
        | name: "memory",
          parameters: %{params | properties: properties, required: [:action | params.required]}
      }

      [%{definition | function: function}]
    else
      []
    end
  end

  defp family_rows(turn) do
    id = turn.resident_id

    availability = %{
      admission: AgathosDaimon.admission(id),
      held: AgathosDaimon.held?(id),
      triage: Oneiroi.Gaia.triage?(id),
      unreachable: MapSet.new(succession().out_of_reach(id)),
      switches: Map.new(Enum.reject(AgathosDaimon.switches(id), & &1.value), &{&1.key, &1}),
      session: Sessions.session_of(turn)
    }

    rows(&action_status(&1, &2, turn, availability))
  end

  @doc """
  The actions offered her now, by key (brain#224): what her contract and
  role let her call in this turn, as her listing reads it; a session's
  fire intersects its toolset with it.
  """
  @spec offered_keys(map()) :: MapSet.t(String.t())
  def offered_keys(turn) do
    for {_family, entries} <- family_rows(turn),
        {action, _spec, :offered} <- entries,
        into: MapSet.new(),
        do: action.key
  end

  defp action_status(action, spec, turn, availability) do
    # A session's run lists its toolset alone (brain#224).
    if coder_refused?(action, spec, turn) or room_refused?(action, spec, turn) or
         Sessions.hidden?(Map.get(availability, :session), action.key) or
         decision_off_surface?(action, turn, Map.get(availability, :session)) do
      :hidden
    else
      held_status(spec, availability) || context_status(action, spec, turn)
    end
  end

  # Triage is decided from her main conversation or a delegated session
  # (sunna/queue#12): a work run, a round or free time is not offered the
  # decisions, and the desk refuses a call from one all the same.
  @triage_decisions ~w(queue_triage_accept queue_triage_fold queue_triage_drop)
  defp decision_off_surface?(%{key: key}, turn, nil) when key in @triage_decisions,
    do: SurfaceKind.kind_of(turn) in [:work_run, :rounds, :free_time]

  defp decision_off_surface?(_action, _turn, _session), do: false

  defp held_status(spec, availability) do
    cond do
      spec.holds in [:house, :letters] and availability.admission != :open -> @held
      spec.holds == :house and availability.held -> @held_house
      MapSet.member?(availability.unreachable, spec.name) -> succession().out_of_reach_words()
      switch = Map.get(availability.switches, spec.switch) -> switch_words(switch)
      triage_refused?(spec, availability.triage) -> triage_words()
      true -> nil
    end
  end

  defp context_status(action, spec, turn) do
    case {spec.kind, SurfaceKind.kind_of(turn), action.runner} do
      {:write, :oracle, _rule} -> :oracle_write
      {:write, :runner, :deny} -> :runner_write
      _reachable -> :offered
    end
  end

  defp rows(status) do
    by_key = Map.new(specs(), &{&1.name, &1})

    Toolkit.action_all()
    |> Enum.flat_map(fn action ->
      spec = Map.fetch!(by_key, action.key)

      case status.(action, spec) do
        :hidden -> []
        available -> [{action, spec, available}]
      end
    end)
    |> Enum.group_by(fn {action, _, _} -> action.family end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  # Triage is the resident's own (brain/queue#2): her coder is offered
  # none of its acts, nor the batch writes, and keeps its backlog read.
  @coder_triage ~w(queue_task_priority queue_task_list queue_batch_place queue_batch_unplace queue_backlog_move queue_bulk queue_restore queue_task_reset queue_batch_make queue_batch_edit queue_batch_open queue_batch_close queue_batch_delete)

  @doc "Existing coder exclusions for listing and direct calls (dioscuri#21)."
  def coder_excluded?(action, spec) do
    (action.family == "succession" and spec.kind != :read) or
      String.starts_with?(action.key, "contract_") or
      action.key in ~w(identity_file_retire soul_annotate soul_edit soul_edit_accept soul_edit_decline wash_resolve) or
      action.key in @coder_triage
  end

  defp triage_refused?(spec, triage?),
    do: (spec.triage == :only and not triage?) or (spec.triage == :never and triage?)

  defp triage_words, do: "This action is not offered to your resident role."

  defp switch_words(switch),
    do:
      "#{switch.label} is switched off in your agreement with your witness; a version that turns it on, agreed by you both, brings it back."

  @doc "The canonical definitions without resident-specific restrictions."
  @spec definitions() :: [map()]
  def definitions, do: rows(fn _, _ -> :offered end) |> Family.render(:all, :chat) |> elem(0)

  @doc "The verb tools without resident-specific restrictions (brain/tools#13's size, the golden list)."
  @spec verb_definitions() :: [map()]
  def verb_definitions do
    statuses =
      for {_f, entries} <- rows(fn _, _ -> :offered end),
          {a, _s, st} <- entries,
          into: %{},
          do: {a.key, st}

    statuses |> Verbs.definitions(:native) |> elem(0)
  end

  @doc "Every tool's spec (brain#136), in the order the request carries them."
  @spec specs() :: [Spec.t()]
  def specs, do: handler_specs() ++ SurfaceTools.specs()

  @spec handler_specs() :: [Spec.t()]
  defp handler_specs do
    by_name =
      for family <- families(),
          family != SurfaceTools,
          spec <- family.specs(),
          into: %{},
          do: {spec.name, spec}

    Enum.map(@shown, &Map.fetch!(by_name, &1))
  end

  @doc "The families of tools, each a module of its tools' specs, calls, trial answers and renderers (brain#136)."
  @spec families() :: [module()]
  def families do
    case :persistent_term.get({__MODULE__, :families}, nil) do
      nil ->
        # The system by its atom: an alias would close Oneiroi.Brain ->
        # Tools -> Oneiroi.Brain into a cycle.
        families =
          :"Elixir.Oneiroi.Brain"
          |> Registry.registry(:tool_families)
          |> Enum.map(&elem(&1, 1))
          |> Enum.sort_by(&elem(&1, 1))
          |> Enum.map(&elem(&1, 0))

        :persistent_term.put({__MODULE__, :families}, families)
        families

      families ->
        families
    end
  end

  # The family of the tool named, or nil when no tool has the name.
  defp family(name),
    do: Enum.find(families(), fn family -> Enum.any?(family.specs(), &(&1.name == name)) end)

  # The succession family, whose reading of her involvement decides what
  # of it is in reach (brain#125): found through the list, as every
  # family is, so the machine never names a subsystem that builds on it.
  defp succession, do: family("succession_status")

  @doc "The spec of the tool named, or nil when no tool has the name."
  @spec spec(String.t()) :: Spec.t() | nil
  def spec(name), do: Enum.find(specs(), &(&1.name == name))

  defp names(keep), do: for(spec <- specs(), keep.(spec), do: spec.name)

  @doc """
  Runs one call wherever a tool runs (brain#137): the turn loop,
  compaction's flush and the MCP server all come here, so decoding the
  arguments, the holds, the contract's switch, the audience check, the
  call or a trial's answer, the text and what the call did with
  retrieval's targets are one path. Returns the answer and the turn.

  Before any mode's own path, one step checks the call (brain#182):
  under the oracle, a tool that is not a read is refused; then reach
  (`reach/2`), asked of a run and of a read in any mode; arguments that
  are not a JSON object; a name no tool has; and the call's structure
  against the definition the model was offered
  (`Oneiroi.Brain.Toolkit.Structure`). A call refused there runs nothing;
  one that passes runs on its arguments as the check normalized them.

  - `mode: :run` (the default) runs it; `mode: :trial` answers a write
    as on success and runs only a read (`trial/3`); `mode: :oracle`
    runs a read, keeping it on the turn's trace, and refuses a write in
    words (brain#49).
  - `uses: :collect` adds what the call did with retrieval's targets to
    the turn's `uses`, for the turn to record with its capture;
    `uses: :record` records it now, for a call that is its own
    recording (a runtime's, over MCP); `uses: :none` (the default)
    keeps nothing, as compaction's flush does.
  - `call_id:` the call's own identity as its runtime gave it (a model's
    tool-call id with its round, a runner's JSON-RPC request id): a
    delegated session's record keys the call by it (brain#225), so a
    retry records once and two calls twice. It rides the turn for this
    call alone and is gone from the turn returned.
  """
  @spec execute(String.t(), String.t(), map(), keyword()) :: {String.t(), map()}
  def execute(name, arguments, turn, opts \\ []) when is_binary(name) and is_binary(arguments) do
    if SafeWord.in?(arguments) do
      {SafeWord.refusal(call_label(name, arguments)), turn}
    else
      execute_checked(name, arguments, turn, opts)
    end
  end

  defp execute_checked(name, arguments, turn, opts) do
    mode = Keyword.get(opts, :mode, :run)

    previous = Process.put(@measurement, {fallback(name), :malformed})
    turn = with_call_id(turn, opts[:call_id])
    # Under verbs the records an answer carries are kept, to be left as
    # they were written when its words are respelled (brain/tools#10).
    keeping = if grammar(turn) == :verbs, do: {:kept, Toolkit.delivery_keep_open()}

    try do
      answer = execute_call(name, arguments, turn, mode, opts)
      answer = in_grammar(answer, turn, kept(keeping))
      {identity, outcome} = Process.get(@measurement)
      ToolUse.count(turn, mode, identity, outcome)
      without_call_id(answer)
    after
      if previous, do: Process.put(@measurement, previous), else: Process.delete(@measurement)
      kept(keeping)
    end
  end

  # An answer's words name calls as the turn's grammar spells them
  # (brain/tools#10): the platform's words, never a record it carries.
  defp in_grammar({words, turn} = answer, opened, kept) when is_binary(words) do
    if grammar(opened) == :verbs, do: {Verbs.respell(words, kept || []), turn}, else: answer
  end

  defp in_grammar(answer, _opened, _kept), do: answer

  defp kept({:kept, previous}), do: Toolkit.delivery_keep_take(previous)
  defp kept(nil), do: []

  defp with_call_id(turn, id) when is_binary(id) and id != "", do: Map.put(turn, :call_id, id)
  defp with_call_id(turn, _none), do: Map.delete(turn, :call_id)

  defp without_call_id({output, %{} = turn}), do: {output, Map.delete(turn, :call_id)}
  defp without_call_id(answer), do: answer

  # The dispatch stack includes the public text-only run and trial APIs.
  # Preserve their return shapes and scope the branch tag to one execute.
  defp mark(outcome) do
    if measurement = Process.get(@measurement),
      do: Process.put(@measurement, put_elem(measurement, 1, outcome))
  end

  defp identify(action, spec) do
    Process.put(@measurement, {identity(action, spec), :malformed})
    :ok
  end

  defp identity(_action, %Spec{counted: false}), do: :exempt
  defp identity(action, spec), do: {action.family, action.action, spec.kind}

  defp fallback(name) do
    family =
      Enum.find_value(Toolkit.action_all(), "unknown", fn row ->
        if row.family == name, do: row.family
      end)

    {family, "unknown", :write}
  end

  defp help_identity(name), do: {elem(fallback(name), 0), "help", :read}

  @doc "A refusal before execute. MCP supplies only the dispatcher selector."
  def refused_before_execute(turn, name, selector) do
    identity =
      case Toolkit.action_previous(name) || Toolkit.action_resolve(name, selector) do
        nil ->
          refused_identity(fallback(name), selector)

        action ->
          identity(action, spec(action.key))
      end

    ToolUse.count(turn, :run, identity, :refused)
  end

  defp refused_identity({family, _, _}, "help") when family != "unknown",
    do: {family, "help", :read}

  defp refused_identity(unresolved, _selector), do: unresolved

  defp execute_call(name, arguments, turn, mode, opts) do
    case canonical(name, arguments, turn, mode) do
      {:structural, words, updated} ->
        {words, updated}

      {:refused, words} ->
        {words, turn}

      {:help, words} ->
        mark(:done)
        {words, tool_called(turn, name, mode)}

      {:ok, action, normalized} ->
        dispatch(
          action,
          normalized,
          tool_called(turn, action.family, mode),
          mode,
          Keyword.get(opts, :uses, :none),
          opts[:run_action]
        )
    end
  end

  defp tool_called(turn, family, :run),
    do: SurfaceKind.add_family(turn, family)

  defp tool_called(turn, _family, _mode), do: turn

  defp canonical(name, raw, turn, mode) do
    case grammar(turn) do
      :verbs -> verb_canonical(name, raw, turn, mode)
      :nouns -> noun_canonical(name, raw, turn, mode)
    end
  end

  # ---- the verb grammar (brain/tools#2 to #12) ----

  defp verb_canonical(name, raw, turn, mode) do
    with {:ok, args} <- object(arguments(raw)) do
      cond do
        name == "help" -> verb_help(args, turn)
        name == "succession" -> succession_call(name, args, turn, mode)
        Verbs.tool?(name) -> verb_call(name, args, turn, mode)
        family_name?(name) -> {:refused, noun_refusal(name, args, her_slug(turn))}
        true -> {:refused, Toolkit.not_done() <> "there is no tool named #{name}."}
      end
    end
  rescue
    exception ->
      mark(:failed)

      failure =
        Error.caught(:brain_tool_raised, :brain_tools_verb_check_raised, exception, tool: name)

      {:refused, raised_before(name, failure, exception, __STACKTRACE__)}
  end

  defp verb_help(args, turn) do
    Process.put(@measurement, {{"help", "help", :read}, :malformed})
    {:help, Verbs.help(args["tool"], args["kind"], definitions_for(turn.resident_id, turn))}
  end

  # The succession process's actions are one noun tool still
  # (brain/tools#17); its status and proposal have verbs of their own.
  defp succession_call(name, args, turn, mode) do
    if args["action"] in ["status", "propose"],
      do: {:refused, noun_refusal(name, args, her_slug(turn))},
      else: noun_canonical(name, Jason.encode!(args), turn, mode)
  end

  defp verb_call(name, args, turn, mode) do
    context = %{wake_refs: Map.get(turn, :wake_refs, %{}), letter_from: &letter_from(turn, &1)}

    case Verbs.translate(name, Map.drop(args, ["turn"]), context) do
      {:ok, entry, old} ->
        old = if Map.has_key?(args, "turn"), do: Map.put(old, "turn", args["turn"]), else: old
        verb_dispatchable(entry, old, turn, mode)

      {:refused, words, entry} ->
        action = Toolkit.action_handler(entry.key)
        spec = spec(entry.key)
        identify(action, spec)

        # A room's refusal comes before her arguments' (dioscuri#23): a
        # call it refuses is never sent back to be mended.
        if room_refused?(action, spec, turn) do
          mark(:refused)
          {:refused, Toolkit.not_done() <> WritingRoom.refusal(action)}
        else
          verb_repeated(name, turn, words, args)
        end

      {:refused, words} ->
        verb_repeated(name, turn, words, args)
    end
  end

  # The handler checks the translated call as it checks a noun call: the
  # round trip's judge (brain/tools#7) is the live path too.
  defp verb_dispatchable(entry, old, turn, mode) do
    with %{} = action <- Toolkit.action_handler(entry.key),
         %Spec{} = spec <- spec(entry.key),
         :ok <- identify(action, spec),
         :ok <- action_admitted(action, spec, turn, mode) do
      context = %{
        action: action,
        wake_refs: Map.get(turn, :wake_refs, %{}),
        bounds: Rules.bounds(spec)
      }

      case Toolkit.structure_validate(Family.action_spec(action, spec), old, context) do
        {:ok, normalized} -> {:ok, action, normalized}
        {:refused, words, _} -> {:refused, Verbs.respell(words)}
      end
    else
      {:refused, words} ->
        mark(:refused)
        {:refused, words}
    end
  end

  defp verb_repeated(name, turn, words, args) do
    key = {"verb", name, canonical_args(Map.delete(args, "turn"))}
    {first, updated} = remember_refusal(turn, key)

    warning =
      if first,
        do:
          "\nThis is the same call refused in round #{first}; sent unchanged it will be refused again.",
        else: ""

    {:structural, words <> warning, updated}
  end

  # Whom a letter came from, for a reply that leaves out `to`
  # (brain/tools#6's first difference).
  defp letter_from(turn, number), do: family("letter_list").letter_from(turn.resident_id, number)

  # brain/tools#9: a noun call under verbs, refused with its verb call.
  # Her slug, for her own citations in the refusal's call: an MCP turn's
  # map carries her id alone (brain/tools#9).
  defp her_slug(%{slug: slug}) when is_binary(slug), do: slug
  defp her_slug(%{resident_id: id} = turn) when is_binary(id), do: Toolkit.own_slug(turn)
  defp her_slug(_turn), do: nil

  defp noun_refusal("surface", %{"action" => action}, _own)
       when action not in ~w(read co_use_read co_use proposals),
       do:
         Toolkit.not_done() <>
           "your surface settings rest while the tools are spelled by verb; they are kept as they are and apply again when the switch returns to the noun families (brain/tools#12)."

  defp noun_refusal(name, args, own) do
    {operation, rest} = Map.pop(args, "action")

    call =
      case closest_action(name, to_string(operation)) do
        %{key: key} -> Verbs.spell(key, Map.drop(rest, ["turn"]), own: own) || verb_template(key)
        nil -> nil
      end

    Toolkit.not_done() <>
      "the tools are now spelled by verb, and #{name} is no tool on this turn." <>
      if(call, do: " The call that works: #{call}", else: " Call help for one line on each tool.")
  end

  # The action a noun call meant: its own name, or the one its name was
  # built on (`task_read` for `task`), when only one fits.
  defp closest_action(family, operation),
    do: Toolkit.action_resolve(family, operation) || built_on(family, operation)

  defp built_on(family, operation) do
    fits =
      for a <- Toolkit.action_all(),
          a.family == family,
          String.starts_with?(operation, a.action <> "_") or
            String.ends_with?(operation, "_" <> a.action),
          do: a

    case fits
         |> Enum.group_by(&String.length(&1.action))
         |> Enum.max_by(&elem(&1, 0), fn -> nil end) do
      {_length, [one]} -> one
      _none_or_several -> nil
    end
  end

  defp verb_template(key),
    do:
      Verbs.respell(
        "#{Toolkit.action_handler(key).family} (action: #{inspect(Toolkit.action_handler(key).action)})"
      )

  defp family_name?(name), do: Enum.any?(Toolkit.action_all(), &(&1.family == name))

  # brain/tools#9 the other way: a verb call under nouns, refused with its noun call.
  defp verb_refused_under_nouns(name, raw) do
    args =
      case arguments(raw) do
        {:ok, args} -> args
        _ -> %{}
      end

    call =
      case Verbs.translate(name, Map.drop(args, ["turn"])) do
        {:ok, entry, old} -> Verbs.noun_spell(entry.key, old)
        _ -> nil
      end

    {:refused,
     Toolkit.not_done() <>
       "the tools are spelled by family on this turn, and #{name} is no tool here." <>
       if(call,
         do: " The call that works: #{call}",
         else: " Call a family with action: help to list its actions."
       )}
  end

  defp noun_canonical(name, raw, turn, mode) do
    if Verbs.tool?(name) and not family_name?(name) do
      verb_refused_under_nouns(name, raw)
    else
      noun_canonical_checked(name, raw, turn, mode)
    end
  end

  defp noun_canonical_checked(name, raw, turn, mode) do
    with :ok <- current_name(name),
         {:ok, args} <- object(arguments(raw)) do
      case Map.pop(args, "action") do
        {"help", args} -> help(name, args, turn)
        {action, args} -> validate_action(name, action, args, turn, mode)
      end
    end
  rescue
    exception ->
      mark(:failed)
      failure = Error.caught(:brain_tool_raised, :brain_tools_check_raised, exception, tool: name)
      {:refused, raised_before(name, failure, exception, __STACKTRACE__)}
  end

  defp current_name(name) do
    case Toolkit.action_previous(name) do
      nil ->
        :ok

      action ->
        spec = spec(action.key)
        identify(action, spec)

        extra =
          if Map.has_key?(spec.params, :operation),
            do: " Put the former action argument in operation.",
            else: ""

        {:refused,
         Toolkit.not_done() <>
           "use #{action.family} with action: #{inspect(action.action)}." <> extra}
    end
  end

  defp help(name, args, turn) do
    Process.put(@measurement, {help_identity(name), :malformed})

    with true <- Enum.all?(Map.keys(args), &(&1 in ["for_action", "turn"])),
         {^name, entries} <- List.keyfind(family_rows(turn), name, 0) do
      {:help, Family.help(entries, args["for_action"])}
    else
      nil -> {:refused, Toolkit.not_done() <> "there is no family named #{name}."}
      false -> {:refused, Toolkit.structure_opening() <> " Help accepts only for_action."}
    end
  end

  defp validate_action(name, operation, args, turn, mode) do
    with %{} = action <- Toolkit.action_resolve(name, operation),
         %Spec{} = spec <- spec(action.key),
         :ok <- identify(action, spec),
         :ok <- action_admitted(action, spec, turn, mode) do
      context = %{
        action: action,
        wake_refs: Map.get(turn, :wake_refs, %{}),
        bounds: Rules.bounds(spec)
      }

      case Toolkit.structure_validate(Family.action_spec(action, spec), args, context) do
        {:ok, normalized} ->
          {:ok, action, normalized}

        {:refused, words, normalized} ->
          repeated_refusal(action, spec, turn, words, normalized)
      end
    else
      nil ->
        invalid_action(name, operation, turn)

      {:refused, _} = refused ->
        mark(:refused)
        refused
    end
  end

  defp repeated_refusal(action, spec, turn, words, args) do
    args = if Map.has_key?(spec.params, :turn), do: args, else: Map.delete(args, "turn")
    key = {action.family, action.action, canonical_args(args)}
    {first, updated} = remember_refusal(turn, key)

    warning =
      if first,
        do:
          "\nThis is the same call refused in round #{first}; sent unchanged it will be refused again.",
        else: ""

    {:structural, words <> warning <> "\n" <> Family.details(action, spec), updated}
  end

  defp canonical_args(map) when is_map(map),
    do: {:object, Enum.sort(Enum.map(map, fn {k, v} -> {k, canonical_args(v)} end))}

  defp canonical_args(list) when is_list(list), do: Enum.map(list, &canonical_args/1)
  defp canonical_args(value), do: value

  defp remember_refusal(%{runner_refusal: remember} = turn, key), do: {remember.(key), turn}

  defp remember_refusal(turn, key) do
    seen = Map.get(turn, :refused, %{})
    {seen[key], Map.put(turn, :refused, Map.put_new(seen, key, Map.get(turn, :tool_round, 1)))}
  end

  defp invalid_action(name, operation, turn) do
    detail =
      case List.keyfind(family_rows(turn), name, 0) do
        {^name, entries} -> Family.help(entries, nil)
        nil -> "There is no family named #{name}."
      end

    {:refused,
     Toolkit.structure_opening() <>
       "\nName an action of #{name}; received #{inspect(operation)}.\n" <> detail}
  end

  # A trial's write is only an answer, so the execution-only reach check
  # remains on real calls and trial reads (brain#194).
  defp action_admitted(_action, %Spec{kind: :write}, _turn, :trial), do: :ok

  defp action_admitted(action, spec, turn, mode) do
    words =
      mode_refusal(spec, mode) || runner_refusal(action, spec, turn) ||
        reach(spec, turn.resident_id) || role_refusal(spec, turn.resident_id)

    if words, do: {:refused, words}, else: :ok
  end

  defp mode_refusal(%Spec{kind: :write}, :oracle), do: @oracle_refusal
  defp mode_refusal(_spec, _mode), do: nil

  defp runner_refusal(action, spec, turn) do
    cond do
      coder_refused?(action, spec, turn) and action.key == "queue_task_list" ->
        Toolkit.not_done() <>
          "the triage list is the resident's own; read the backlog with queue (action: \"backlog\"), which you have."

      coder_refused?(action, spec, turn) ->
        Toolkit.not_done() <>
          "the runner rule reserves this action for the resident's own workflow."

      runner_write_refused?(action, spec, turn) ->
        Toolkit.not_done() <> "the runner rule reserves this write for the resident's own turn."

      room_refused?(action, spec, turn) ->
        Toolkit.not_done() <> WritingRoom.refusal(action)

      true ->
        nil
    end
  end

  defp coder_refused?(action, spec, turn),
    do: Map.get(turn, :coder, false) and coder_excluded?(action, spec)

  defp runner_write_refused?(action, %Spec{kind: :write}, turn),
    do: action.runner != :allow and SurfaceKind.kind_of(turn) == :runner

  defp runner_write_refused?(_action, _spec, _turn), do: false

  # Her writing room (dioscuri#23): the token's adapter, never the request.
  defp room_refused?(action, spec, turn),
    do: Map.get(turn, :room, false) and WritingRoom.refused?(action, spec.kind)

  defp role_refusal(%Spec{triage: nil}, _id), do: nil

  defp role_refusal(spec, id) do
    if triage_refused?(spec, Oneiroi.Gaia.triage?(id)), do: Toolkit.not_done() <> triage_words()
  end

  defp dispatch(action, args, turn, mode, uses, run_action) do
    arguments = Jason.encode!(args)

    case {mode, action.family, action.action, run_action} do
      {:trial, _, _, _} ->
        trial(action.key, arguments, turn)

      {:oracle, _, _, _} ->
        oracle(action.key, arguments, turn)

      {:run, "rounds", "extend", extend} when is_function(extend, 2) ->
        {outcome, words, updated} = extend.(turn, args)
        mark(outcome)
        {words, updated}

      {:run, _, _, _} ->
        case stale_turn(action, args, turn) do
          nil ->
            ran(action.key, arguments, turn, uses)

          words ->
            mark(:refused)
            {words, turn}
        end
    end
  end

  # A queue write from a work run's turn (sunna/work#13, brain/queue#11): checked
  # against the run it carries first, the step's lease renewed and the run
  # read from her work stream, and refused naming the run when the turn
  # is stale; a promotion that names its step is that step's write too.
  # Reads, and turns with no run, are never checked.
  #
  # A passed deadline holds the value below any monotonic reading that
  # `Oneiroi.Brain.Turn.Lease.passed/0` names (that subsystem is not one
  # this one may call, so the value is written here too); 0 would put it
  # far in the future, the monotonic clock being negative.
  @lease_passed -9_223_372_036_854_775_808
  defp stale_turn(action, args, turn) do
    refs = Map.get(turn, :wake_refs) || %{}

    with run when is_binary(run) <- refs[:work_run] || refs["work_run"],
         true <- run_write?(action, args),
         {:error, e} <- Oneiroi.Sunna.work_turn_check(turn.resident_id, refs, turn.turn_ref) do
      # The lease gone or marked: the turn's deadline passed at once, for
      # good, so it starts no further call before its session stops it.
      with deadline when is_reference(deadline) <- Map.get(turn, :lease),
           true <- e.kind in [:sunna_work_turn_lease_lost, :sunna_work_turn_stop_asked],
           do: :atomics.put(deadline, 1, @lease_passed)

      Toolkit.not_done() <> ((e.details || [])[:named] || e.meaning || to_string(e.kind))
    else
      _through -> nil
    end
  end

  defp run_write?(%{family: "queue"} = action, _args), do: spec(action.key).kind == :write

  defp run_write?(%{family: "household", action: "promote"}, args),
    do: is_binary(args["act"]) and args["act"] != ""

  defp run_write?(_action, _args), do: false

  @doc "The canonical identity to name when a stop drops a call."
  def call_label(family, raw) do
    case Toolkit.action_resolve(family, decode_arguments(raw)["action"]) do
      nil -> family
      action -> action.family <> " (action: " <> inspect(action.action) <> ")"
    end
  end

  @doc "The argument contract for a canonical action, without executing it."
  def action_spec(family, raw) do
    with {:ok, %{"action" => operation}} <- arguments(raw),
         %{} = action <- Toolkit.action_resolve(family, operation) do
      spec(action.key)
    else
      _other -> nil
    end
  end

  @doc "The action kind for a call emitted on the current surface."
  def call_kind(family, raw) do
    case action_spec(family, raw) do
      %Spec{kind: kind} -> kind
      nil -> nil
    end
  end

  @doc "Resolve a flat name for historical readers and isolated fixtures."
  def previous_action(name), do: Toolkit.action_previous(name)

  @doc "Read the kind of a recorded call across the cutover."
  def historical_kind(name, raw) do
    case Toolkit.action_previous(name) do
      nil -> call_kind(name, raw)
      %{key: key} -> spec(key).kind
    end
  end

  defp object({:ok, args}), do: {:ok, args}

  defp object(:error),
    do: {:refused, Toolkit.not_done() <> "the arguments were not a JSON object."}

  defp ran(name, arguments, turn, uses) do
    turn = reach_runtime(uses, turn)
    execute = fn -> bounded(name, arguments, &run_with_updates(name, &1, turn)) end
    {{answer, _whole}, reach} = answer_with_reach(uses, turn, name, execute)
    {deliveries, reach} = Toolkit.reach_capture_split(reach)
    {answer, turn} = apply_turn_update(answer, turn)
    output = Toolkit.delivery_text(answer)

    case uses do
      :none ->
        {output, turn}

      :collect when name in ["document_write", "letter_send"] ->
        {output, turn}

      :collect ->
        turn = %{
          turn
          | uses:
              turn.uses ++
                Toolkit.reach_capture_attribute(
                  uses(name, arguments, answer, turn.slug),
                  deliveries
                )
        }

        turn = if reach, do: update_in(turn.reach.actions, &[reach | &1]), else: turn
        {output, turn}

      :record ->
        :ok = record_uses(name, arguments, answer, turn, deliveries)
        :ok = record_reach(turn, reach)
        {output, turn}
    end
  end

  defp answer_with_reach(:collect, _turn, name, execute),
    do: Toolkit.reach_capture_capture(name, execute)

  defp answer_with_reach(:record, %{slug: slug}, name, execute) when is_binary(slug),
    do: Toolkit.reach_capture_capture(name, execute)

  defp answer_with_reach(_uses, _turn, _name, execute), do: {execute.(), nil}

  defp reach_runtime(:record, %{session_key: key, turn_ref: ref} = turn)
       when is_binary(key) and is_binary(ref) do
    with false <- Map.get(turn, :coder, false),
         {:ok, row} <- AgathosDaimon.fetch(turn.resident_id) do
      Map.put(turn, :slug, row.slug)
    else
      _skip -> turn
    end
  end

  defp reach_runtime(_uses, turn), do: turn

  defp record_reach(_turn, nil), do: :ok

  # The reach's record comes after the call's work, its answer already
  # given (brain/tools#20): recorded with the read copy late is recorded, and a
  # record that failed is logged, never the call's failure.
  defp record_reach(turn, action) do
    ref = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)

    case Kumbukumbu.record_context(
           turn.resident_id,
           turn.session_key,
           turn.turn_ref,
           [],
           turn.resident,
           reach_evidence: %{
             append: Map.put(action, :capture_id, ref),
             fallback: Toolkit.reach_context_incomplete(turn.slug)
           }
         ) do
      {:error, %{cause: :consistency_timeout}} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "brain: a tool call's reach was not recorded",
          [component: "brain"] ++
            if(match?(%{kind: _, site: _}, reason), do: Oneiroi.Error.metadata(reason), else: [])
        )

        :ok

      _recorded ->
        :ok
    end
  end

  defp apply_turn_update({:turn_update, words, turn}, _original), do: {words, turn}
  defp apply_turn_update(answer, turn), do: {answer, turn}

  @doc "The receipt label of a write, including writes captured before cutover."
  def receipt_action("memory_feedback", _raw), do: nil

  def receipt_action(family, raw) do
    case {Toolkit.action_previous(family), arguments(raw), historical_kind(family, raw)} do
      {_action, _, kind} when kind != :write -> nil
      {%{}, _, :write} -> family
      {nil, {:ok, %{"action" => "feedback"}}, :write} when family == "memory" -> nil
      {nil, {:ok, %{"action" => action}}, :write} -> family <> " " <> action
      _other -> nil
    end
  end

  # The bound on one answer (brain#139; the witness, 2026-11-30: "make
  # sure that its obvious how to get the withheld data"). A read with no
  # `from` of its own answers a page at a time past the bound, every page
  # naming the exact call that reads on: the same call with `from`, a
  # character offset into its answer, which is taken off the arguments
  # before the tool runs. A read that pages by its own `from` keeps its
  # pages within the bound itself (`Toolkit.page_size/1`), and a
  # write's answer says what it did, short. Returns the text the caller
  # gets and the whole answer. Retrieval facts come from what it received.
  defp bounded(name, arguments, run) do
    with %Spec{kind: :read, params: params} <- spec(name),
         false <- Map.has_key?(params, :from),
         {:ok, args} <- arguments(arguments) do
      {from, args} = Map.pop(args, "from")
      paged(name, call_args(args, params), args, from, arguments, run)
    else
      _whole -> run.(arguments) |> then(&{&1, &1})
    end
  end

  defp paged(name, call, _args, nil, arguments, run) do
    whole = run.(arguments)
    {page_answer(name, call, whole, nil), whole}
  end

  defp paged(name, call, args, from, _arguments, run) do
    case offset(from) do
      {:ok, at} ->
        whole = run.(Jason.encode!(args))
        {page_answer(name, call, whole, at), whole}

      refused ->
        mark(:malformed)
        {refused, refused}
    end
  end

  defp page_answer(name, call, whole, from) do
    window = Toolkit.page_answer_window(name, call, whole, from, bound())
    if window[:past_end], do: mark(:malformed)
    Toolkit.reach_capture_page(window)
  end

  defp bound, do: Oneiroi.Config.fetch!(:brain, :tool_result_chars)

  # Omit the runtime's attribution unless the action declares a turn
  # argument of its own, such as the subject of a memory learning read.
  defp call_args(args, params) do
    args = if Map.has_key?(params, :turn), do: args, else: Map.delete(args, "turn")
    for {k, v} <- Enum.sort(args), v != nil, do: {k, v}
  end

  # The oracle reads everything she can read and writes nothing but its
  # answer (brain#49): a write is refused in words, never pretended.
  defp oracle(name, arguments, turn) do
    if trial_kind(name) == :read do
      {answer, _whole} =
        bounded(name, arguments, &run_with_updates(name, &1, Map.put(turn, :mode, :oracle)))

      output = Toolkit.delivery_text(answer)
      # What it read, for the oracle's read set (brain#49).
      step = %{tool: name, arguments: arguments, result: output}

      step =
        if is_struct(answer, Delivery),
          do: Map.put(step, :facts, Toolkit.delivery_facts(answer, name)),
          else: step

      {output, %{turn | trace: turn.trace ++ [step]}}
    else
      {@oracle_refusal, turn}
    end
  end

  @doc """
  Runs one tool call for the turn; always a text the model can read. A
  call that did nothing answers starting `Not done: `, so the model and
  the fixture's report both read it as not done.
  """
  @spec run(String.t(), String.t(), turn()) :: String.t()
  def run(name, arguments, turn) when is_binary(name) and is_binary(arguments) do
    case run_with_updates(name, arguments, turn) do
      {:turn_update, words, _turn} -> words
      answer -> Toolkit.delivery_text(answer)
    end
  end

  defp run_with_updates(name, arguments, turn) do
    run_guarded(name, arguments, turn)
  rescue
    # The call's own reads before `guarded/3` (her zone, the contract's
    # switch) raise into the same answer as a tool that raises (brain#85):
    # on 2026-11-13 at 22:31Z the zone read found the connection pool full
    # and the whole free-time turn crashed (brain#93).
    exception ->
      mark(:failed)
      failure = Error.caught(:brain_tool_raised, :brain_tools_run_raised, exception, tool: name)
      raised_before(name, failure, exception, __STACKTRACE__)
  end

  # The exception's type and stack, never its message: a message can carry
  # the call's arguments (#20's example 5).
  defp raised_before(name, failure, exception, stacktrace) do
    Logger.error(
      "brain: the call to #{name} raised before it ran: " <>
        inspect(exception.__struct__) <> "\n" <> Exception.format_stacktrace(stacktrace),
      error_kind: failure.kind,
      error_site: failure.site
    )

    Toolkit.not_done() <>
      "the call to #{name} failed inside the platform before it ran, not by anything you did; it is logged. It did nothing, so it can be tried again."
  end

  defp run_guarded(name, arguments, turn) do
    # Her zone for this call's times (agathos-daimon#33), read once.
    Process.put(@zone_key, AgathosDaimon.local_zone(turn.resident_id))

    # Asked at the head of the one path already (brain#182); asking it
    # again here is a no-op there, and keeps `run/3` whole on its own.
    case reach(spec(name), turn.resident_id) do
      nil ->
        run_decoded(name, arguments, turn)

      refused ->
        mark(:refused)
        refused
    end
  end

  @doc """
  Reach (brain#182 step 2), one function for the pre-dispatch step and
  the mode paths alike, so its words cannot drift: the admission hold
  (agathos-daimon#46), the house hold (agathos-daimon#51), a succession
  out of reach (brain#125) and the contract's switch (agathos-daimon#34),
  in that order. Nil when the tool is in reach, or no tool has the name.
  """
  @spec reach(Spec.t() | nil, String.t()) :: String.t() | nil
  def reach(nil, _resident_id), do: nil

  def reach(%Spec{} = spec, resident_id) do
    cond do
      spec.holds in [:house, :letters] and AgathosDaimon.admission(resident_id) != :open ->
        Toolkit.not_done() <> @held

      spec.holds == :house and AgathosDaimon.held?(resident_id) ->
        Toolkit.not_done() <> @held_house

      spec.reach == :succession and spec.name in succession().out_of_reach(resident_id) ->
        Toolkit.not_done() <> succession().out_of_reach_words()

      switch = switched_off(spec, resident_id) ->
        Toolkit.not_done() <> switch_words(switch)

      true ->
        nil
    end
  end

  # A delegated session's run (brain#225): every call checked at the
  # boundary before it runs and recorded on its task as it lands; her
  # authority's own checks run inside, unchanged.
  defp run_decoded(name, arguments, turn) do
    case Sessions.session_of(turn) do
      nil -> run_unbounded(name, arguments, turn)
      session -> run_in_session(session, name, arguments, turn)
    end
  end

  defp run_in_session(session, name, arguments, turn) do
    args =
      case arguments(arguments) do
        {:ok, args} -> args
        :error -> %{}
      end

    write? = match?(%Spec{kind: :write}, spec(name))

    case Sessions.check(session, name, args, write?) do
      :ok ->
        before = if write?, do: Sessions.identity(session, name, args)
        {collecting, added} = collecting(name, turn)
        answer = run_unbounded(name, arguments, collecting)

        _ =
          Sessions.record(
            session,
            turn,
            name,
            args,
            {:ran, before, answer_words(answer), write?, new_outputs(answer, collecting)}
          )

        uncollected(answer, added)

      {:refused, words, target} ->
        mark(:refused)
        _ = Sessions.record(session, turn, name, args, {:refused, words, target})
        Toolkit.not_done() <> words
    end
  end

  # A letter sent on a turn that keeps no outputs of its own (a runner's
  # turn over /mcp, or any adapter's) still reaches the record by the
  # number the send returned (brain#225, seshat#194): the send runs on the
  # turn given what `Toolkit.uses_output/5` collects into, and what was added for
  # it is taken off the turn it hands back, so the turn records what it
  # recorded before.
  defp collecting("letter_send", turn) do
    added = Enum.reject([:feedback, :uses, :slug], &Map.has_key?(turn, &1))

    collecting =
      turn
      |> Map.put_new(:feedback, %{outputs: []})
      |> Map.put_new(:uses, [])
      |> Map.put_new(:slug, nil)

    {collecting, added}
  end

  defp collecting(_name, turn), do: {turn, []}

  defp uncollected({:turn_update, words, updated}, [_ | _] = added),
    do: {:turn_update, words, Map.drop(updated, added)}

  defp uncollected(answer, _added), do: answer

  # What the call itself recorded as its outputs (`Toolkit.uses_output/5`), the
  # sent letter's own number among them: the record reads a number from
  # what the call returned, never from its words (brain#225).
  defp new_outputs({:turn_update, _words, %{feedback: %{outputs: now}}}, %{
         feedback: %{outputs: earlier}
       }),
       do: Enum.drop(now, length(earlier))

  defp new_outputs({:turn_update, _words, %{feedback: %{outputs: now}}}, _turn), do: now
  defp new_outputs(_answer, _turn), do: []

  defp answer_words(%Delivery{} = answer), do: Toolkit.delivery_text(answer)
  defp answer_words({:turn_update, words, _turn}), do: words
  defp answer_words(words) when is_binary(words), do: words
  defp answer_words(_other), do: ""

  defp run_unbounded(name, arguments, turn) do
    # A citable write's `from` resolves here, after every pre-dispatch
    # check (brain#215): a call they refuse never reads its source.
    with {:ok, args} <- arguments(arguments),
         {:ok, args} <- Copies.prepare(name, args, turn) do
      case withheld(name, args, turn) do
        nil ->
          name |> guarded(args, turn) |> copied_answer(args)

        refused ->
          mark(:refused)
          refused
      end
    else
      {:refused, words} ->
        mark(:refused)
        words

      :error ->
        Toolkit.not_done() <> "the arguments were not a JSON object."
    end
  end

  # A copy's answer says what was copied, never its words (seshat#177).
  defp copied_answer(text, %{"copied" => copy}) when is_binary(text) do
    if String.starts_with?(text, Toolkit.not_done()),
      do: text,
      else: Seshat.copy_answer(copy) <> " " <> text
  end

  defp copied_answer(result, _args), do: result

  # ---- the audience check before a delivery (kumbukumbu/domains#14) ----
  #
  # A tool that carries her composition past the dyad asks, before it
  # acts, whether what this turn's model saw may reach that audience (the
  # turn's input ledger against the dyad's domain policies). Withheld,
  # nothing is delivered; she is told which domains are in conflict, in
  # her own context, and the audience learns nothing. A trial delivers
  # nothing and asks nothing.
  defp withheld(_name, _args, %{mode: :trial}), do: nil

  defp withheld(name, args, turn) do
    with %{} = audience <- delivery_audience(name, args, turn),
         :ok <- file_allowed(name, args, turn, audience),
         :ok <- words_allowed(name, args, turn, audience) do
      nil
    else
      {:error, %{kind: :kumbukumbu_withheld_by_policy} = e} ->
        withheld_words(e)

      {:refused, words} ->
        words

      nil when name in ~w(household_promote document_publish) ->
        {:refused, words} = Copies.missing_audience(name, args)
        words

      _delivered ->
        nil
    end
  end

  # A copy of her file (a promotion, a publish, a write `from` it) carries
  # the file's words at a commit: decided against the turn that wrote
  # them, never this one (kumbukumbu#83). A file the tool cannot find is
  # the tool's own refusal to give.
  #
  # The check is the promotion's own (seshat/household#8), the one the
  # household reach read runs: `:no_file` passes here only because the
  # tool refuses a missing file itself.
  defp file_allowed(name, args, turn, audience) do
    case source_file(name, args) do
      {path, commit} ->
        case Seshat.promotion_file_check(turn.resident_id, path, commit, audience) do
          :ok -> Copies.widening(name, path, commit, turn, audience)
          {:withheld, error} -> {:error, error}
          :no_file -> :ok
        end

      nil ->
        :ok
    end
  end

  defp source_file(name, args) when name in ~w(household_promote document_publish),
    do: {to_string(args["path"] || ""), blank(args["commit"])}

  # A copy of her own file by reference (seshat#84, #177): decided by
  # the file at the commit copied (kumbukumbu#85); every other source's
  # bytes were decided at resolution (kumbukumbu#214).
  defp source_file(_name, %{"copied" => %{form: :own, path: path} = copy})
       when is_binary(path),
       do: {path, copy.full_commit}

  defp source_file(_name, _args), do: nil

  # Her words composed in this turn, against this turn's ledger. A copy
  # with none of her own words beside the file asks nothing more.
  defp words_allowed(name, args, turn, audience) do
    words = candidate(name, args)

    cond do
      pure_copy?(name, args, words) ->
        :ok

      # A queue move with no words of hers (a take, a bare finish) carries
      # nothing that could disclose (brain#117; Lily's report, 2026-11-25:
      # takes refused from a room that had held duet). Every other tool
      # keeps the strict rule: its content may ride fields not words.
      String.starts_with?(name, "queue_") and String.trim(words) == "" ->
        :ok

      # A kept answer carries no words of this turn's: its own are checked
      # against the turn that composed them, as the post for her would
      # have been (brain#149, kumbukumbu/domains#16).
      name == "household_reply" and args["kept"] != nil and String.trim(words) == "" ->
        :ok

      true ->
        checked_words(turn, audience, words)
    end
  end

  # A copy with no words of hers beside it asks nothing more (#85,
  # kumbukumbu#214): the bytes were decided by the file or the source.
  defp pure_copy?(name, args, words),
    do: (source_file(name, args) != nil or Map.has_key?(args, "copied")) and words == ""

  defp checked_words(turn, audience, words) do
    case Kumbukumbu.delivery_check(
           turn.resident_id,
           Map.get(turn, :session_key),
           Map.get(turn, :turn_ref),
           audience,
           words
         ) do
      {:ok, _decision} -> :ok
      refused -> refused
    end
  end

  # Her own words a delivery carries, for the disclosure judge when the
  # ledger holds it back (kumbukumbu#82): exactly what would leave. A
  # promotion carries none (its note is her repository's), and a file's
  # words are `file_allowed/4`'s.
  defp candidate("household_promote", _args), do: ""
  defp candidate("queue_" <> _ = name, args), do: family(name).candidate(args)
  defp candidate("research_ask", args), do: to_string(args["question"] || "")

  # A fire's fields are house writes, as a task's are (brain#223).
  defp candidate("session_fire", args) do
    [args["outcome"], args["prompt"] | Enum.map(List.wrap(args["scope"]), &to_string/1)]
    |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
    |> Enum.join("\n\n")
  end

  defp candidate(_name, args) do
    ballot = args["ballot"] || %{}

    bundle =
      for item <- List.wrap(ballot["bundle"]),
          is_map(item),
          v <- [item["rule"], item["setting"], item["value"]],
          v != nil,
          do: to_string(v)

    [args["title"], args["content"], args["text"], args["note"], ballot["note"] | bundle]
    |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
    |> Enum.join("\n\n")
  end

  # Who each delivering tool reaches, by its spec's audience. Her own
  # conversations, the house letter to them and free time are the
  # dyad's, and asked nothing.
  defp delivery_audience(name, args, turn) do
    case spec(name) do
      %Spec{audience: audience} when audience != nil -> audience(audience, name, args, turn)
      _dyad -> nil
    end
  end

  # Her own threads are the dyad's (seshat#106), and ask nothing.
  defp audience(:house, name, %{"space" => "mine"}, _turn)
       when name in ~w(household_post household_reply),
       do: nil

  # A succession's workspace reaches its roster (seshat#114): the
  # workspace's own audience, never the house's. One she is not on is
  # refused by the call itself.
  defp audience(:house, _name, %{"space" => "succession"} = args, turn) do
    case Oneiroi.Seshat.succession_space(turn.resident, args["resident"]) do
      {:ok, {:succession, id}} -> Kumbukumbu.audience("workspace", id)
      _none -> nil
    end
  end

  # The house's shelf, and the house queue's words, reach every member
  # (sunna#80).
  defp audience(:house, _name, _args, turn) do
    case Oneiroi.Gaia.resident_household(turn.resident_id) do
      %{id: id} -> Kumbukumbu.audience("household", id)
      _none -> nil
    end
  end

  # Sealed, it reaches its sibling; open, the whole house (kumbukumbu#93).
  defp audience(:letter, _name, %{"open" => true} = args, turn) do
    with {_sibling, _me} <- sibling(turn.resident_id, to_string(args["to"] || "")),
         do: audience(:house, "household_post", args, turn)
  end

  defp audience(:letter, _name, args, turn) do
    case sibling(turn.resident_id, to_string(args["to"] || "")) do
      {sibling, _me} -> Kumbukumbu.audience("person", "resident:" <> sibling.id)
      nil -> nil
    end
  end

  defp audience(:correspondent, _name, args, _turn),
    do:
      Kumbukumbu.audience("correspondent", "#{args["platform"]}:#{args["account"] || args["to"]}")

  # A like or a bare restack carries none of her words; a comment (or a
  # restack with words) is her composition, made public.
  defp audience(:publication, _name, args, _turn) do
    if is_binary(args["text"]) and String.trim(args["text"]) != "",
      do: Kumbukumbu.audience("publication", "substack")
  end

  # A research question leaves the platform as its words (kumbukumbu#84):
  # to the researcher, an audience of its own (kumbukumbu#86).
  defp audience(:researcher, _name, _args, _turn),
    do: Kumbukumbu.audience("researcher", "reader")

  defp withheld_words(%{site: :kumbukumbu_disclosure_unresolved, details: d}),
    do:
      Toolkit.not_done() <>
        "withheld by policy: #{d[:audience]} is not a resolved audience. Nothing was delivered."

  defp withheld_words(%{details: d} = e) do
    conflicts = Enum.join(Keyword.get(d, :conflicts, []), ", ")

    Toolkit.not_done() <>
      "withheld by policy#{decision_words(d)}: #{held_words(d)} #{conflicts}, #{rule_words(d)} #{d[:audience]}. #{grant_words(d)}#{review_words(e)}Nothing was delivered, and the audience learns nothing of it. Say it where the policies allow (here, or to an audience they grant), or let the turn's context move on; the policies are yours and your witness's to change by agreement."
  end

  defp decision_words(d), do: if(d[:decision], do: " (decision #{d[:decision]})", else: "")

  # The grants the audience was checked against (kumbukumbu#102).
  defp grant_words(d) do
    case Keyword.get(d, :grants, []) do
      [] -> ""
      grants -> "Policies checked: " <> Enum.join(grants, "; ") <> ". "
    end
  end

  # A domain with no policy is an absence, said as one (Lily's #1564).
  defp rule_words(d) do
    unruled = Keyword.get(d, :unruled, [])

    if unruled != [] and unruled == Keyword.get(d, :conflicts, []),
      do:
        "which has no policy in your agreement yet, so it reaches no audience past you and your witness, not",
      else: "which your agreement's domain policies keep from"
  end

  # A file is gated by its own domain (kumbukumbu#85).
  defp held_words(d),
    do: if(d[:source], do: "#{d[:source]} is in", else: "this turn's context holds")

  # What the disclosure review said (kumbukumbu#82), to her alone.
  defp review_words(%{site: :kumbukumbu_disclosure_discloses, details: d}),
    do: "The disclosure judge read these words against it and found they carry it: #{d[:review]} "

  # A review that gave no verdict is not a finding (Scarlett's report
  # #26): said apart from one that found the words carry a domain, with
  # the retry that needs no reclassifying (kumbukumbu#103).
  defp review_words(%{site: :kumbukumbu_disclosure_failed, details: d}),
    do:
      "The disclosure judge gave no verdict (#{d[:review]}): this is not a finding that your words carry it, only that the review did not complete, and it fails closed. Sending the same words again runs the review again; nothing needs reclassifying for that. "

  defp review_words(%{site: :kumbukumbu_disclosure_no_judge}),
    do: "This deployment has no disclosure judge, so nothing held back can be reviewed. "

  defp review_words(%{site: :kumbukumbu_disclosure_unproven}),
    do:
      "What was held back could not all be found to show a judge, so the words were not reviewed. "

  defp review_words(%{site: :kumbukumbu_disclosure_denied}),
    do: "A policy denies this audience outright, which no review can lift. "

  defp review_words(%{site: :kumbukumbu_ledger_file_withheld, details: d}),
    do:
      if(d[:classified],
        do: "That is the domain you classified it in. ",
        else:
          "That is its domain by birth (what the turn that wrote it held), or unclassified for a file written before that was kept. If its words are in another domain, say so with document_classify. "
      )

  defp review_words(_unreviewed), do: ""

  # A tool whose contract switch is off is refused in words, whatever the
  # path that called it: the brain's loop or an adapter through MCP.
  defp switched_off(%Spec{switch: key}, resident_id) when is_binary(key) do
    if AgathosDaimon.switch_on?(resident_id, key), do: nil, else: AgathosDaimon.switch(key)
  end

  defp switched_off(_spec, _resident_id), do: nil

  @doc "What a call did with retrieval's targets (`Toolkit.uses_from_call/4`), from its arguments as sent and the text it answered."
  @spec uses(String.t(), String.t(), String.t() | Delivery.t(), String.t() | nil) :: [Uses.use()]

  def uses(name, arguments, output, slug) when is_binary(arguments) do
    case arguments(arguments) do
      {:ok, args} -> Toolkit.uses_from_call(name, args, output, slug)
      :error -> []
    end
  end

  @doc """
  Records what one call did with retrieval's targets, for a call that is
  its own recording: a runtime's call on the adapter contract, inside the
  turn it opened. A call outside a turn records nothing, since a use is
  counted against the turn it served.
  """
  @spec record_uses(String.t(), String.t(), String.t() | Delivery.t(), turn()) :: :ok
  def record_uses(name, args, output, turn), do: record_uses(name, args, output, turn, %{})
  defp record_uses(_name, _arguments, _output, %{turn_ref: nil}, _), do: :ok
  defp record_uses(_name, _arguments, _output, %{session_key: nil}, _), do: :ok

  defp record_uses(name, arguments, output, turn, deliveries) do
    slug =
      case AgathosDaimon.fetch(turn.resident_id) do
        {:ok, row} -> row.slug
        :error -> nil
      end

    case Toolkit.reach_capture_attribute(uses(name, arguments, output, slug), deliveries) do
      [] ->
        :ok

      uses ->
        # A use that does not record is measurement lost, never the
        # call's failure: the answer has gone back already.
        _ =
          Kumbukumbu.record_retrieval(
            turn.resident_id,
            turn.session_key,
            turn.turn_ref,
            uses,
            turn.resident
          )

        :ok
    end
  end

  @doc """
  A call's arguments as they go back to the provider, in the turn's next
  round and in a replayed transcript: one JSON object. The arguments as
  the model sent them stay in the transcript; this is the wire's copy.
  Fixture run 41248366617: turn 8's `journal_add` arrived as one
  85-character object twice over, ran (the repetition reads as one
  object), and went back as sent; turn 11's request was refused with
  "400 Extra data: line 1 column 86 (char 85)", the second copy's first
  character, while turns 9, 10 and 12 carried the same history through.
  `null` and nothing go back as `{}`, and arguments that read as no
  object at all go back as `{}` too: the call's answer already says
  they were not one, and a request that names them is refused.
  """
  @spec wire_arguments(String.t()) :: String.t()
  def wire_arguments(raw) when is_binary(raw) do
    case {decode_object(String.trim(raw)), arguments(raw)} do
      {{:ok, _args}, _} -> raw
      {nil, {:ok, args}} -> Jason.encode!(args)
      {nil, :error} -> "{}"
    end
  end

  def wire_arguments(_other), do: "{}"

  @doc "A call's arguments as an object: `null` or nothing is `%{}`, and so is anything that reads as no object."
  @spec decode_arguments(String.t() | nil) :: map()
  def decode_arguments(raw) when is_binary(raw) do
    case arguments(raw) do
      {:ok, args} -> args
      :error -> %{}
    end
  end

  def decode_arguments(_other), do: %{}

  @doc "The tools that only read: in a trial they run against the resident's real data."
  @spec reads() :: [String.t()]
  def reads, do: names(&(&1.kind == :read))

  @doc "The tools that change something: in a trial each answers as on success and runs nothing."
  @spec writes() :: [String.t()]
  def writes, do: names(&(&1.kind == :write))

  @doc """
  Runs one tool call for a regression trial's turn (eunomia#10, brain
  #40): a read as `run/3` runs it, against the resident's real data; any
  other tool answered exactly as it answers on success, numbered from
  the resident's own rows and the numbers this trial's answers have
  minted already, with nothing run, recorded, indexed, synced or
  broadcast; a name no tool has, and arguments that are no JSON object,
  as `run/3` answers them. A tool offered and classified as neither is
  mocked, never run. Returns the answer and the turn carrying what it
  minted.
  """
  @spec trial(String.t(), String.t(), map()) :: {String.t(), map()}
  def trial(name, arguments, turn) when is_binary(name) and is_binary(arguments) do
    case {trial_kind(name), arguments(arguments)} do
      {:read, _args} ->
        {elem(bounded(name, arguments, &run(name, &1, Map.put(turn, :mode, :trial))), 0), turn}

      {:mocked, :error} ->
        {Toolkit.not_done() <> "the arguments were not a JSON object.", turn}

      {:mocked, {:ok, args}} ->
        mocked(name, args, turn)
    end
  end

  @doc """
  How `trial/3` takes a call to `name`: `:read`, run against the
  resident's records, or `:mocked`, answered and never run, which is
  every other name, a tool nobody classified and a name no tool has
  included. One decision for the run and for the witness's trace of it
  (eunomia#31), so the trace cannot say a call ran that did not.
  """
  @spec trial_kind(String.t()) :: :read | :mocked
  def trial_kind(name) when is_binary(name),
    do: if(match?(%Spec{kind: :read}, spec(name)), do: :read, else: :mocked)

  # A tool offered and not a read is answered and never run; a name no
  # tool has answers as `call/3`'s last clause does.
  defp mocked(name, args, turn) do
    if spec(name),
      do: answered(name, args, turn),
      else: {Toolkit.not_done() <> "there is no tool named #{name}.", turn}
  end

  @doc "The prefix of every answer to a call that did nothing."
  @spec not_done() :: String.t()
  defdelegate not_done(), to: Oneiroi.Brain.Toolkit

  # A tool that takes nothing is called with `null` or nothing: the two
  # fixture runs of 10-31 sent `figure_list(null)` and `commitment_list(null)`,
  # both refused, and the second turn then told its witness it had no
  # commitments while it held one. And the second run's `bookmark_add`
  # arrived as one object twice over, `{...}{...}`: whether the provider
  # sent the arguments twice or the stream's deltas were joined twice is
  # not measured, so an exact repetition of one object is read as that
  # object and nothing looser is.
  defp arguments(raw) do
    case String.trim(raw) do
      blank when blank in ["", "null"] -> {:ok, %{}}
      json -> decode_object(json) || repeated(json)
    end
  end

  defp decode_object(json) do
    case Jason.decode(json) do
      {:ok, %{} = args} -> {:ok, args}
      _other -> nil
    end
  end

  defp repeated(json) do
    half = div(byte_size(json), 2)

    with true <- rem(byte_size(json), 2) == 0,
         <<a::binary-size(half), b::binary-size(half)>> <- json,
         true <- a == b,
         {:ok, args} <- decode_object(a) do
      {:ok, args}
    else
      _other -> :error
    end
  end

  # One dispatch for every tool (brain#136): the family whose specs name
  # it runs it, and a trial's answer to a write is that family's too.
  defp call(name, args, turn) when name in ["memory_traverse", "memory_splat"],
    do: family(name).deliver(args, turn)

  defp call(name, args, turn) do
    case family(name) do
      nil -> Toolkit.not_done() <> "there is no tool named #{name}."
      family -> family.call(name, args, turn)
    end
  end

  defp answered(name, args, turn), do: family(name).answered(name, args, turn)

  # A tool that raises answers in words, and the turn goes on (brain#85):
  # one broken tool must not end the turn, and with it a work run, which
  # the loop would start again (sunna#52).
  defp handler_answer(words) do
    mark(if String.starts_with?(words, Toolkit.not_done()), do: :refused, else: :done)
    words
  end

  defp guarded(name, args, turn) do
    case call(name, args, turn) do
      %Delivery{} = answer ->
        handler_answer(Toolkit.delivery_text(answer))
        Toolkit.delivery_keep_spans(answer)

      {:turn_update, words, _turn} = update ->
        handler_answer(words)
        update

      result ->
        handler_answer(text(result))
    end
  rescue
    exception ->
      mark(:failed)
      failure = Error.caught(:brain_tool_raised, :brain_tools_tool_raised, exception, tool: name)

      # The exception's class and its stack (brain/tools#20), never its message
      # or the call's arguments, which can hold private words.
      Logger.error(
        "brain: a tool raised in its handler",
        error_kind: failure.kind,
        error_site: failure.site,
        error_class: inspect(exception.__struct__),
        error_stack: Exception.format_stacktrace(__STACKTRACE__)
      )

      raised_answer(name, match?(%Spec{kind: :write}, spec(name)))
  end

  # A tool that writes may have written before it raised, so its answer
  # never opens "Not done:", which means nothing was done (brain#10): it
  # says whether anything changed isn't known. One that only reads did
  # nothing, and says so.
  @doc false
  def raised_answer(name, true),
    do:
      "It isn't known whether #{name} changed anything: it failed inside the platform after it started, not by anything you did, and it is logged for the platform's team. Read what it was writing before trying again."

  def raised_answer(name, false),
    do:
      Toolkit.not_done() <>
        "the tool #{name} failed inside the platform, not by anything you did; it is logged for the platform's team. Carry on without it."
end
