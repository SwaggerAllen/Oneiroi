defmodule Oneiroi.Sunna.Rules do
  @moduledoc """
  Pure decisions on the queue's and the work line's shapes (systems/sunna/rules.md): no store, no clock, no effects.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error
    ],
    exports: [
      # oneiroi:allow unwrapped_export a struct the subsystems match (%Assignee{kind: :coder}); no function is a pattern
      Assignee,
      # oneiroi:allow unwrapped_export a struct the subsystems match (%Manifest{}); no function is a pattern
      Plugins.Manifest
    ]

  use Oneiroi.Subsystem, system: :sunna, slug: :rules

  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Rules.Errors
  alias Oneiroi.Sunna.Rules.Gates
  alias Oneiroi.Sunna.Rules.Graph
  alias Oneiroi.Sunna.Rules.Input
  alias Oneiroi.Sunna.Rules.Plugins
  alias Oneiroi.Sunna.Rules.Plugins.Checks, as: PluginChecks
  alias Oneiroi.Sunna.Rules.Plugins.Render, as: PluginRender
  alias Oneiroi.Sunna.Rules.QueueRules
  alias Oneiroi.Sunna.Rules.Slots
  alias Oneiroi.Sunna.Rules.WorkDecision

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Assignee.coder/1`."
  defexport(assignee_coder(id), span: false, do: Assignee.coder(id))

  @doc "See `Assignee.coder_of/1`."
  defexport(assignee_coder_of(string), span: false, do: Assignee.coder_of(string))

  @doc "See `Assignee.member?/1`."
  defexport(assignee_member?(string), span: false, do: Assignee.member?(string))

  @doc "See `Assignee.of_actor/1`."
  defexport(assignee_of_actor(actor), span: false, do: Assignee.of_actor(actor))

  @doc "See `Assignee.parse/1`."
  defexport(assignee_parse(other), span: false, do: Assignee.parse(other))

  @doc "See `Assignee.print/1`."
  defexport(assignee_print(assignee), span: false, do: Assignee.print(assignee))

  @doc "See `Assignee.resident/1`."
  defexport(assignee_resident(id), span: false, do: Assignee.resident(id))

  @doc "See `Assignee.resident_id/1`."
  defexport(assignee_resident_id(string), span: false, do: Assignee.resident_id(string))

  @doc "See `Assignee.unknown/0`."
  defexport(assignee_unknown(), span: false, do: Assignee.unknown())

  @doc "See `Assignee.unknown?/1`."
  defexport(assignee_unknown?(string), span: false, do: Assignee.unknown?(string))

  @doc "See `Assignee.valid?/1`."
  defexport(assignee_valid?(string), span: false, do: Assignee.valid?(string))

  @doc "See `Graph.block_verdict/4`."
  defexport(graph_block_verdict(known, waits, blocked_task, target),
    span: false,
    do: Graph.block_verdict(known, waits, blocked_task, target)
  )

  @doc "See `Graph.complete?/2`."
  defexport(graph_complete?(task, acts), span: false, do: Graph.complete?(task, acts))

  @doc "See `Graph.gated_types/0`."
  defexport(graph_gated_types(), span: false, do: Graph.gated_types())

  @doc "See `Graph.guarded_types/0`."
  defexport(graph_guarded_types(), span: false, do: Graph.guarded_types())

  @doc "See `Graph.layer_of/2`."
  defexport(graph_layer_of(task, id), span: false, do: Graph.layer_of(task, id))

  @doc "See `Graph.open_layer/2`."
  defexport(graph_open_layer(task, acts), span: false, do: Graph.open_layer(task, acts))

  @doc "See `Graph.view/3`."
  defexport(graph_view(act, task, acts), span: false, do: Graph.view(act, task, acts))

  @doc "See `Graph.wait_cleared_words/3`."
  defexport(graph_wait_cleared_words(on, task, removed),
    span: false,
    do: Graph.wait_cleared_words(on, task, removed)
  )

  @doc "See `QueueRules.platform_run?/1`."
  defexport(platform_run?(act), span: false, do: QueueRules.platform_run?(act))

  @doc "See `QueueRules.blank_nil/1`."
  defexport(blank_nil(v), span: false, do: QueueRules.blank_nil(v))

  @doc "See `QueueRules.builder_fault/3`."
  defexport(builder_fault(specs, builders, template),
    span: false,
    do: QueueRules.builder_fault(specs, builders, template)
  )

  @doc "See `QueueRules.builder_ok?/3`."
  defexport(builder_ok?(type, assignee, builders),
    span: false,
    do: QueueRules.builder_ok?(type, assignee, builders)
  )

  @doc "See `QueueRules.get/2`."
  defexport(get(map, key), span: false, do: QueueRules.get(map, key))

  @doc "See `QueueRules.listen_words/1`."
  defexport(listen_words(events), span: false, do: QueueRules.listen_words(events))

  @doc "See `QueueRules.opening/2`."
  defexport(opening(c, n), span: false, do: QueueRules.opening(c, n))

  @doc "See `QueueRules.out_of_runs/0`."
  defexport(out_of_runs, span: false, do: QueueRules.out_of_runs())

  @doc "See `QueueRules.out_of_runs?/1`."
  defexport(out_of_runs?(reason), span: false, do: QueueRules.out_of_runs?(reason))

  @doc "See `QueueRules.pr_citation?/1`."
  defexport(pr_citation?(citation), span: false, do: QueueRules.pr_citation?(citation))

  @doc "See `QueueRules.question_fault/1`."
  defexport(question_fault(specs), span: false, do: QueueRules.question_fault(specs))

  @doc "See `QueueRules.shape_fault/2`."
  defexport(shape_fault(layers, excused \\ []),
    span: false,
    do: QueueRules.shape_fault(layers, excused)
  )

  @doc "See `QueueRules.short?/2`."
  defexport(short?(text, max), span: false, do: QueueRules.short?(text, max))

  @doc "See `QueueRules.slug?/1`."
  defexport(slug?(s), span: false, do: QueueRules.slug?(s))

  @doc "See `QueueRules.spec_of/2`."
  defexport(spec_of(spec, id), span: false, do: QueueRules.spec_of(spec, id))

  @doc "See `QueueRules.step_settings/2`."
  defexport(step_settings(settings, id), span: false, do: QueueRules.step_settings(settings, id))

  @doc "See `QueueRules.backlog_place?/1`."
  defexport(backlog_place?(task), span: false, do: QueueRules.backlog_place?(task))

  @doc "See `QueueRules.task_timing/1`."
  defexport(task_timing(task), span: false, do: QueueRules.task_timing(task))

  @doc "See `QueueRules.timing/1`."
  defexport(timing(given), span: false, do: QueueRules.timing(given))

  @doc "See `QueueRules.holder_fault/1`."
  defexport(holder_fault(specs), span: false, do: QueueRules.holder_fault(specs))

  @doc "See `QueueRules.bound_fault/2`."
  defexport(bound_fault(specs, bound), span: false, do: QueueRules.bound_fault(specs, bound))

  @doc "See `Plugins.bound_resident/2`."
  defexport(plugins_bound_resident(unit, asks),
    span: false,
    do: Plugins.bound_resident(unit, asks)
  )

  @doc "See `Plugins.binding_required?/1`."
  defexport(plugins_binding_required?(unit), span: false, do: Plugins.binding_required?(unit))

  @doc "See `Plugins.binding_ask/1`."
  defexport(plugins_binding_ask(unit), span: false, do: Plugins.binding_ask(unit))

  @doc "See `QueueRules.fault_ok/2`."
  defexport(fault_ok(named, refuse), span: false, do: QueueRules.fault_ok(named, refuse))

  @doc "See `QueueRules.enabled_fault/2`."
  defexport(enabled_fault(specs, units), span: false, do: QueueRules.enabled_fault(specs, units))

  @doc "See `QueueRules.settings_fault/3`."
  defexport(settings_fault(specs, source, witness?),
    span: false,
    do: QueueRules.settings_fault(specs, source, witness?)
  )

  @doc "See `QueueRules.settings_seen/3`."
  defexport(settings_seen(settings, holder, viewer),
    span: false,
    do: QueueRules.settings_seen(settings, holder, viewer)
  )

  @doc "See `Plugins.settings/1`."
  defexport(plugins_settings(act), span: false, do: Plugins.settings(act))

  @doc "See `QueueRules.plugin_fault/1`."
  defexport(plugin_fault(specs), span: false, do: QueueRules.plugin_fault(specs))

  @doc "See `QueueRules.task_builders/3`."
  defexport(task_builders(specs, builders, template),
    span: false,
    do: QueueRules.task_builders(specs, builders, template)
  )

  @doc "See `QueueRules.task_head_invalid/1`."
  defexport(task_head_invalid(c), span: false, do: QueueRules.task_head_invalid(c))

  @doc "See `QueueRules.task_head_valid?/1`."
  defexport(task_head_valid?(c), span: false, do: QueueRules.task_head_valid?(c))

  @doc "See `QueueRules.task_layers/2`."
  defexport(task_layers(n, layers), span: false, do: QueueRules.task_layers(n, layers))

  @doc "See `QueueRules.task_shape_ok/3`."
  defexport(task_shape_ok(layers, start, excused \\ []),
    span: false,
    do: QueueRules.task_shape_ok(layers, start, excused)
  )

  @doc "See `QueueRules.template_holders/1`."
  defexport(template_holders(layers), span: false, do: QueueRules.template_holders(layers))

  @doc "See `QueueRules.template_layers/2`."
  defexport(template_layers(layers, drops \\ []),
    span: false,
    do: QueueRules.template_layers(layers, drops)
  )

  @doc "See `QueueRules.words/0`."
  defexport(words(), span: false, do: QueueRules.words())

  @doc "See `QueueRules.words?/2`."
  defexport(words?(text, max), span: false, do: QueueRules.words?(text, max))

  @doc "See `QueueRules.words_fault/2`."
  defexport(words_fault(text, max), span: false, do: QueueRules.words_fault(text, max))

  @doc "See `QueueRules.too_long_words/3`."
  defexport(too_long_words(what, n, max),
    span: false,
    do: QueueRules.too_long_words(what, n, max)
  )

  @doc "See `QueueRules.too_long_words/4`."
  defexport(too_long_words(what, n, max, remedy),
    span: false,
    do: QueueRules.too_long_words(what, n, max, remedy)
  )

  @doc "See `Input.step/1`."
  defexport(input_step(step), span: false, do: Input.step(step))

  @doc "See `Input.task/3`."
  defexport(input_task(steps, mark, spin_offs),
    span: false,
    do: Input.task(steps, mark, spin_offs)
  )

  @doc "See `Slots.allocate/3`."
  defexport(slots_allocate(held, candidates, caps),
    span: false,
    do: Slots.allocate(held, candidates, caps)
  )

  @doc "See `Slots.candidate?/1`."
  defexport(slots_candidate?(s), span: false, do: Slots.candidate?(s))

  @doc "See `Slots.caps/1`."
  defexport(slots_caps(none), span: false, do: Slots.caps(none))

  @doc "See `Slots.line/2`."
  defexport(slots_line(holdings, name), span: false, do: Slots.line(holdings, name))

  @doc "See `Slots.waits/1`."
  defexport(slots_waits(holdings), span: false, do: Slots.waits(holdings))

  @doc "See `Plugins.all/0`."
  defexport(plugins_all(), span: false, do: Plugins.all())

  @doc "See `Plugins.table/0`."
  defexport(plugins_table(), span: false, do: Plugins.table())

  @doc "See `Plugins.manifest/1`."
  defexport(plugins_manifest(ref), span: false, do: Plugins.manifest(ref))

  @doc "See `Plugins.ref/1`."
  defexport(plugins_ref(manifest), span: false, do: Plugins.ref(manifest))

  @doc "See `Plugins.ref_for_type/1`."
  defexport(plugins_ref_for_type(type), span: false, do: Plugins.ref_for_type(type))

  @doc "See `Plugins.resolve/1`."
  defexport(plugins_resolve(act), span: false, do: Plugins.resolve(act))

  @doc "See `Plugins.key/1`."
  defexport(plugins_key(act), span: false, do: Plugins.key(act))

  @doc "See `Plugins.external_action/1`."
  defexport(plugins_external_action(act), span: false, do: Plugins.external_action(act))

  @doc "See `Plugins.gated?/1`."
  defexport(plugins_gated?(act), span: false, do: Plugins.gated?(act))

  @doc "See `Plugins.guarded?/1`."
  defexport(plugins_guarded?(act), span: false, do: Plugins.guarded?(act))

  @doc "See `Plugins.guarded_by/1`."
  defexport(plugins_guarded_by(act), span: false, do: Plugins.guarded_by(act))

  @doc "See `Gates.guard_layer/3`."
  defexport(gates_guard_layer(layers, i, act), span: false, do: Gates.guard_layer(layers, i, act))

  @doc "See `Gates.guarded_after/3`."
  defexport(gates_guarded_after(layers, i, review),
    span: false,
    do: Gates.guarded_after(layers, i, review)
  )

  @doc "See `Gates.gated_after/3`."
  defexport(gates_gated_after(layers, i, review),
    span: false,
    do: Gates.gated_after(layers, i, review)
  )

  @doc "See `Gates.restored/3`."
  defexport(gates_restored(layers, i, act), span: false, do: Gates.restored(layers, i, act))

  @doc "See `Gates.action/1`."
  defexport(gates_action(act), span: false, do: Gates.action(act))

  @doc "See `Gates.destination/1`."
  defexport(gates_destination(act), span: false, do: Gates.destination(act))

  @doc "See `Gates.guards?/2`."
  defexport(gates_guards?(review, act), span: false, do: Gates.guards?(review, act))

  @doc "See `Gates.excused/1`."
  defexport(gates_excused(drops), span: false, do: Gates.excused(drops))

  @doc "See `Gates.standing/2`."
  defexport(gates_standing(drops, act_id), span: false, do: Gates.standing(drops, act_id))

  @doc "See `Gates.signature/1`."
  defexport(gates_signature(spec), span: false, do: Gates.signature(spec))

  @doc "See `Gates.carried/2`."
  defexport(gates_carried(drops, layers), span: false, do: Gates.carried(drops, layers))

  @doc "See `Gates.carried_excused/1`."
  defexport(gates_carried_excused(carried), span: false, do: Gates.carried_excused(carried))

  @doc "See `Gates.reviews/1`."
  defexport(gates_reviews(layers), span: false, do: Gates.reviews(layers))

  @doc "See `Gates.loose_reviews/1`."
  defexport(gates_loose_reviews(layers), span: false, do: Gates.loose_reviews(layers))

  @doc "See `Gates.given_review_change/3`."
  defexport(gates_given_review_change(template_layers, given_layers, slots),
    span: false,
    do: Gates.given_review_change(template_layers, given_layers, slots)
  )

  @doc "See `Gates.template_sheet/3`."
  defexport(gates_template_sheet(layers, drops, viewer_kind),
    span: false,
    do: Gates.template_sheet(layers, drops, viewer_kind)
  )

  @doc "See `Gates.review_change/3`."
  defexport(gates_review_change(old, before_ids, layers),
    span: false,
    do: Gates.review_change(old, before_ids, layers)
  )

  @doc "See `Gates.gate_act_words/1`."
  defexport(gates_gate_act_words(what), span: false, do: Gates.gate_act_words(what))

  @doc "See `Gates.reopen_refused/1`."
  defexport(gates_reopen_refused(act), span: false, do: Gates.reopen_refused(act))

  @doc "See `Gates.reopen_refusal/1`."
  defexport(gates_reopen_refusal(act), span: false, do: Gates.reopen_refusal(act))

  @doc "See `Gates.drop_words/1`."
  defexport(gates_drop_words(act), span: false, do: Gates.drop_words(act))

  @doc "See `Gates.review_drop_words/2`."
  defexport(gates_review_drop_words(review, guarded),
    span: false,
    do: Gates.review_drop_words(review, guarded)
  )

  @doc "See `Gates.suggested/1`."
  defexport(gates_suggested(act), span: false, do: Gates.suggested(act))

  @doc "See `Gates.act_words/4`."
  defexport(gates_act_words(actor, change, id, note),
    span: false,
    do: Gates.act_words(actor, change, id, note)
  )

  @doc "See `Gates.template_change/5`."
  defexport(gates_template_change(layers, drops, attrs, actor, at),
    span: false,
    do: Gates.template_change(layers, drops, attrs, actor, at)
  )

  @doc "See `Plugins.Checkin.templates/0`."
  defexport(checkin_templates(), span: false, do: Plugins.Checkin.templates())

  @doc "See `Plugins.Checkin.project/0`."
  defexport(checkin_project(), span: false, do: Plugins.Checkin.project())

  @doc "See `Plugins.Checkin.resident_schedule/2`."
  defexport(checkin_resident_schedule(resident_id, parts),
    span: false,
    do: Plugins.Checkin.resident_schedule(resident_id, parts)
  )

  @doc "See `Plugins.Checkin.house_schedule/0`."
  defexport(checkin_house_schedule(), span: false, do: Plugins.Checkin.house_schedule())

  @doc "See `Plugins.Checks.problems/2`."
  defexport(plugins_problems(manifest, text),
    span: false,
    do: PluginChecks.problems(manifest, text)
  )

  @doc "See `Plugins.Checks.placeholders/1`."
  defexport(plugins_placeholders(text), span: false, do: PluginChecks.placeholders(text))

  @doc "See `Plugins.Checks.timing/0`."
  defexport(plugins_timing(), span: false, do: PluginChecks.timing())

  @doc "See `Plugins.Render.fill/2`."
  defexport(plugins_fill(text, values), span: false, do: PluginRender.fill(text, values))

  @doc "See `Plugins.Render.block/3`."
  defexport(plugins_block(text, citation, pin),
    span: false,
    do: PluginRender.block(text, citation, pin)
  )

  @doc "See `Plugins.Render.bounded/3`."
  defexport(plugins_bounded(text, budget, continue),
    span: false,
    do: PluginRender.bounded(text, budget, continue)
  )

  @doc "See `Plugins.current_ref/2`."
  defexport(plugins_current_ref(ref, type), span: false, do: Plugins.current_ref(ref, type))

  @doc "See `Plugins.latest/1`."
  defexport(plugins_latest(key), span: false, do: Plugins.latest(key))

  @doc "See `Plugins.ref_fault/2`."
  defexport(plugins_ref_fault(ref, type), span: false, do: Plugins.ref_fault(ref, type))

  @doc "See `Plugins.unit/1`."
  defexport(plugins_unit(ref), span: false, do: Plugins.unit(ref))

  @doc "See `Plugins.builtin_units/0`."
  defexport(plugins_builtin_units(), span: false, do: Plugins.builtin_units())

  @doc "See `Plugins.builtin?/1`."
  defexport(plugins_builtin?(unit), span: false, do: Plugins.builtin?(unit))

  @doc "See `Plugins.of_unit/1`."
  defexport(plugins_of_unit(unit), span: false, do: Plugins.of_unit(unit))

  @doc "See `Plugins.units/0`."
  defexport(plugins_units(), span: false, do: Plugins.units())

  @doc "See `Plugins.holders/1`."
  defexport(plugins_holders(act), span: false, do: Plugins.holders(act))

  @doc "See `Plugins.coder_only?/1`."
  defexport(plugins_coder_only?(act), span: false, do: Plugins.coder_only?(act))

  @doc "See `Plugins.holder_kind_ok?/2`."
  defexport(plugins_holder_kind_ok?(act, kind),
    span: false,
    do: Plugins.holder_kind_ok?(act, kind)
  )

  @doc "See `Plugins.holder_words/1`."
  defexport(plugins_holder_words(act), span: false, do: Plugins.holder_words(act))

  @doc "See `Plugins.close/1`."
  defexport(plugins_close(act), span: false, do: Plugins.close(act))

  @doc "See `Plugins.action/1`."
  defexport(plugins_action(act), span: false, do: Plugins.action(act))

  @doc "See `Plugins.slot_class/1`."
  defexport(plugins_slot_class(act), span: false, do: Plugins.slot_class(act))

  @doc "See `WorkDecision.decide/1`."
  defexport(work_decision_decide(facts), span: false, do: WorkDecision.decide(facts))

  @doc "See `WorkDecision.step_hold/1`."
  defexport(work_decision_step_hold(card), span: false, do: WorkDecision.step_hold(card))
end
