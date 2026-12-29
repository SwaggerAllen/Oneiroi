defmodule Oneiroi.Brain.Toolkit do
  @moduledoc """
  The kit tool families are written against (`systems/brain/toolkit.md`):
  argument reads, the shared phrasing, the answer's units and pages, the
  spec struct, the action table and its structural check, the reach and
  read-access rules, the cut and the citable table. This module is the
  subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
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
      # oneiroi:allow unwrapped_export the answer struct families build and the library and tools match
      Delivery,
      # oneiroi:allow unwrapped_export the tool spec struct the tools' runtime matches by field
      Spec
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :toolkit

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:tool_result_chars, "BRAIN_TOOL_RESULT_CHARS",
       cast: :integer,
       default: "16000",
       tag: :bound,
       usage:
         "the most characters any one tool call answers, wherever it runs (a turn, compaction, MCP): past it a read answers a page at a time, each page naming the call that reads on (brain#139), and a pager keeps its pages within it; about 4,000 tokens, room for a library page; a bound, not measured. Unbounded, one search answered 2.4M characters and a turn asked a model for 1.9M tokens (2026-11-03)"}
    ]

  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Args
  alias Oneiroi.Brain.Toolkit.Citable
  alias Oneiroi.Brain.Toolkit.Common
  alias Oneiroi.Brain.Toolkit.Cut
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Page
  alias Oneiroi.Brain.Toolkit.Ports
  alias Oneiroi.Brain.Toolkit.ReachCapture
  alias Oneiroi.Brain.Toolkit.ReachContext
  alias Oneiroi.Brain.Toolkit.ReadAccess
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Toolkit.Uses

  ## Args

  @doc "See `Oneiroi.Brain.Toolkit.Args.blank/1`."
  defexport(blank(arg1), span: false, do: Args.blank(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Args.day/2`."
  defexport(day(arg1, name), span: false, do: Args.day(arg1, name))

  @doc "See `Oneiroi.Brain.Toolkit.Args.integer/1`."
  defexport(integer(n), span: false, do: Args.integer(n))

  @doc "See `Oneiroi.Brain.Toolkit.Args.integer_or/2`."
  defexport(integer_or(n, default), span: false, do: Args.integer_or(n, default))

  @doc "See `Oneiroi.Brain.Toolkit.Args.not_done/0`."
  defexport(not_done(), span: false, do: Args.not_done())

  @doc "See `Oneiroi.Brain.Toolkit.Args.numbered/1`."
  defexport(numbered(s), span: false, do: Args.numbered(s))

  @doc "See `Oneiroi.Brain.Toolkit.Args.offset/1`."
  defexport(offset(arg1), span: false, do: Args.offset(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Args.trimmed/1`."
  defexport(trimmed(v), span: false, do: Args.trimmed(v))

  ## Common

  @doc "See `Oneiroi.Brain.Toolkit.Common.cited_turn/2`."
  defexport(cited_turn(args, turn), span: false, do: Common.cited_turn(args, turn))

  @doc "See `Oneiroi.Brain.Toolkit.Common.classified_words/2`."
  defexport(classified_words(path, domain),
    span: false,
    do: Common.classified_words(path, domain)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Common.highest/1`."
  defexport(highest(rows), span: false, do: Common.highest(rows))

  @doc "See `Oneiroi.Brain.Toolkit.Common.library_path/1`."
  defexport(library_path(path), span: false, do: Common.library_path(path))

  @doc "See `Oneiroi.Brain.Toolkit.Common.line_end/2`."
  defexport(line_end(chunk, size), span: false, do: Common.line_end(chunk, size))

  @doc "See `Oneiroi.Brain.Toolkit.Common.local_day/1`."
  defexport(local_day(at), span: false, do: Common.local_day(at))

  @doc "See `Oneiroi.Brain.Toolkit.Common.local_stamp/1`."
  defexport(local_stamp(at), span: false, do: Common.local_stamp(at))

  @doc "See `Oneiroi.Brain.Toolkit.Common.mint/3`."
  defexport(mint(turn, kind, current), span: false, do: Common.mint(turn, kind, current))

  @doc "See `Oneiroi.Brain.Toolkit.Common.movement/1`."
  defexport(movement(args), span: false, do: Common.movement(args))

  @doc "See `Oneiroi.Brain.Toolkit.Common.named_audience/3`."
  defexport(named_audience(arg1, to, turn), do: Common.named_audience(arg1, to, turn))

  @doc "See `Oneiroi.Brain.Toolkit.Ports.impl/1`: the facade providing a port."
  defexport(port(name), span: false, do: Ports.impl(name))

  @doc "See `Oneiroi.Brain.Toolkit.Common.oracle_audience/3`."
  defexport(oracle_audience(none, to, turn), do: Common.oracle_audience(none, to, turn))

  @doc "See `Oneiroi.Brain.Toolkit.Common.own_slug/1`."
  defexport(own_slug(turn), do: Common.own_slug(turn))

  @doc "See `Oneiroi.Brain.Toolkit.Common.pinned_since/3`."
  defexport(pinned_since(notices, tool, asked),
    span: false,
    do: Common.pinned_since(notices, tool, asked)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Common.present/1`."
  defexport(present(s), span: false, do: Common.present(s))

  @doc "See `Oneiroi.Brain.Toolkit.Common.resident?/2`."
  defexport(resident?(member, id), span: false, do: Common.resident?(member, id))

  @doc "See `Oneiroi.Brain.Toolkit.Common.revision_line/1`."
  defexport(revision_line(r), span: false, do: Common.revision_line(r))

  @doc "See `Oneiroi.Brain.Toolkit.Common.sentence/1`."
  defexport(sentence(text), span: false, do: Common.sentence(text))

  @doc "See `Oneiroi.Brain.Toolkit.Common.sibling/2`."
  defexport(sibling(resident_id, to), do: Common.sibling(resident_id, to))

  @doc "See `Oneiroi.Brain.Toolkit.Common.sibling?/3`."
  defexport(sibling?(member, id, name), span: false, do: Common.sibling?(member, id, name))

  @doc "See `Oneiroi.Brain.Toolkit.Common.stored/1`."
  defexport(stored(arg1), span: false, do: Common.stored(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Common.tagged_domain/1`."
  defexport(tagged_domain(domain), span: false, do: Common.tagged_domain(domain))

  @doc "See `Oneiroi.Brain.Toolkit.Common.text/1`."
  defexport(text(arg1), span: false, do: Common.text(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Common.upcase_first/1`."
  defexport(upcase_first(text), span: false, do: Common.upcase_first(text))

  @doc "See `Oneiroi.Brain.Toolkit.Common.whose_words/1`."
  defexport(whose_words(arg1), span: false, do: Common.whose_words(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Common.whose_words/2`."
  defexport(whose_words(arg1, id), span: false, do: Common.whose_words(arg1, id))

  @doc "See `Oneiroi.Brain.Toolkit.Common.witness_person/1`."
  defexport(witness_person(resident_id), do: Common.witness_person(resident_id))

  ## Delivery

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.bytes/3`."
  defexport(delivery_bytes(answer, start, words),
    span: false,
    do: Delivery.bytes(answer, start, words)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.facts/2`."
  defexport(delivery_facts(answer, via), span: false, do: Delivery.facts(answer, via))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.held/2`."
  defexport(delivery_held(answer, arg2), span: false, do: Delivery.held(answer, arg2))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.join/1`."
  defexport(delivery_join(parts), span: false, do: Delivery.join(parts))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.join/2`."
  defexport(delivery_join(parts, sep), span: false, do: Delivery.join(parts, sep))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.listed/3`."
  defexport(delivery_listed(rows, kind, render),
    span: false,
    do: Delivery.listed(rows, kind, render)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.slice/3`."
  defexport(delivery_slice(answer, from, size),
    span: false,
    do: Delivery.slice(answer, from, size)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.text/1`."
  defexport(delivery_text(arg1), span: false, do: Delivery.text(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.unit/3`."
  defexport(delivery_unit(words, target, stage),
    span: false,
    do: Delivery.unit(words, target, stage)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.unit/4`."
  defexport(delivery_unit(words, target, stage, provenance),
    span: false,
    do: Delivery.unit(words, target, stage, provenance)
  )

  ## Page

  @doc "See `Oneiroi.Brain.Toolkit.Page.answer/5`."
  defexport(page_answer(tool, call, text, from, bound),
    span: false,
    do: Page.answer(tool, call, text, from, bound)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Page.answer_window/5`."
  defexport(page_answer_window(tool, call, text, from, bound),
    span: false,
    do: Page.answer_window(tool, call, text, from, bound)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Page.bad_from/1`."
  defexport(page_bad_from(given), span: false, do: Page.bad_from(given))

  @doc "See `Oneiroi.Brain.Toolkit.Page.bad_from/2`."
  defexport(page_bad_from(given, unit), span: false, do: Page.bad_from(given, unit))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.stored/1`."
  defexport(delivery_stored(text), span: false, do: Delivery.stored(text))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.keep_open/0`."
  defexport(delivery_keep_open(), span: false, do: Delivery.keep_open())

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.keep_take/1`."
  defexport(delivery_keep_take(previous), span: false, do: Delivery.keep_take(previous))

  @doc "See `Oneiroi.Brain.Toolkit.Delivery.keep_spans/1`."
  defexport(delivery_keep_spans(answer), span: false, do: Delivery.keep_spans(answer))

  @doc "See `Oneiroi.Brain.Toolkit.Page.cut/1`."
  defexport(page_cut(arg1), span: false, do: Page.cut(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.Page.header/1`."
  defexport(page_header(page), span: false, do: Page.header(page))

  @doc "See `Oneiroi.Brain.Toolkit.Page.next_from/3`."
  defexport(page_next_from(from, size, total), span: false, do: Page.next_from(from, size, total))

  @doc "See `Oneiroi.Brain.Toolkit.Page.past_end/3`."
  defexport(page_past_end(from, what, total), span: false, do: Page.past_end(from, what, total))

  @doc "See `Oneiroi.Brain.Toolkit.Page.past_end/4`."
  defexport(page_past_end(from, what, total, unit),
    span: false,
    do: Page.past_end(from, what, total, unit)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Page.past_end?/2`."
  defexport(page_past_end?(from, total), span: false, do: Page.past_end?(from, total))

  @doc "See `Oneiroi.Brain.Toolkit.Page.size/1`."
  defexport(page_size(own), span: false, do: Page.size(own))

  ## Action

  @doc "See `Oneiroi.Brain.Toolkit.Action.all/0`."
  defexport(action_all(), span: false, do: Action.all())

  @doc "See `Oneiroi.Brain.Toolkit.Action.handler/1`."
  defexport(action_handler(key), span: false, do: Action.handler(key))

  @doc "See `Oneiroi.Brain.Toolkit.Action.operational_names/1`."
  defexport(action_operational_names(text), span: false, do: Action.operational_names(text))

  @doc "See `Oneiroi.Brain.Toolkit.Action.previous/1`."
  defexport(action_previous(name), span: false, do: Action.previous(name))

  @doc "See `Oneiroi.Brain.Toolkit.Action.resolve/2`."
  defexport(action_resolve(family, action), span: false, do: Action.resolve(family, action))

  ## Spec

  @doc "See `Oneiroi.Brain.Toolkit.Spec.definition/1`."
  defexport(spec_definition(spec), span: false, do: Spec.definition(spec))

  @doc "See `Oneiroi.Brain.Toolkit.Spec.new/5`."
  defexport(spec_new(name, description, params, required, rules),
    span: false,
    do: Spec.new(name, description, params, required, rules)
  )

  ## Structure

  @doc "See `Oneiroi.Brain.Toolkit.Structure.details/1`."
  defexport(structure_details(spec), span: false, do: Structure.details(spec))

  @doc "See `Oneiroi.Brain.Toolkit.Structure.opening/0`."
  defexport(structure_opening(), span: false, do: Structure.opening())

  @doc "See `Oneiroi.Brain.Toolkit.Structure.rule/1`."
  defexport(structure_rule(constraint), span: false, do: Structure.rule(constraint))

  @doc "See `Oneiroi.Brain.Toolkit.Structure.given?/1`."
  defexport(structure_given?(value), span: false, do: Structure.given?(value))

  @doc "See `Oneiroi.Brain.Toolkit.Structure.validate/3`."
  defexport(structure_validate(spec, args, context),
    span: false,
    do: Structure.validate(spec, args, context)
  )

  ## ReachCapture

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.answer/2`."
  defexport(reach_capture_answer(text, records),
    span: false,
    do: ReachCapture.answer(text, records)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.attribute/2`."
  defexport(reach_capture_attribute(uses, deliveries),
    span: false,
    do: ReachCapture.attribute(uses, deliveries)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.capture/2`."
  defexport(reach_capture_capture(name, run), span: false, do: ReachCapture.capture(name, run))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.citation/2`."
  defexport(reach_capture_citation(citation, slug),
    span: false,
    do: ReachCapture.citation(citation, slug)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.citation/3`."
  defexport(reach_capture_citation(citation, slug, options),
    span: false,
    do: ReachCapture.citation(citation, slug, options)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.document/1`."
  defexport(reach_capture_document(path), span: false, do: ReachCapture.document(path))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.document/2`."
  defexport(reach_capture_document(path, options),
    span: false,
    do: ReachCapture.document(path, options)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.filing/1`."
  defexport(reach_capture_filing(number), span: false, do: ReachCapture.filing(number))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.fragments/1`."
  defexport(reach_capture_fragments(parts), span: false, do: ReachCapture.fragments(parts))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.local/1`."
  defexport(reach_capture_local(target), span: false, do: ReachCapture.local(target))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.local/2`."
  defexport(reach_capture_local(target, options),
    span: false,
    do: ReachCapture.local(target, options)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.page/1`."
  defexport(reach_capture_page(arg1), span: false, do: ReachCapture.page(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.record/2`."
  defexport(reach_capture_record(kind, id), span: false, do: ReachCapture.record(kind, id))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.record/3`."
  defexport(reach_capture_record(kind, id, options),
    span: false,
    do: ReachCapture.record(kind, id, options)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.report/3`."
  defexport(reach_capture_report(record, arg2, arg3),
    span: false,
    do: ReachCapture.report(record, arg2, arg3)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.split/1`."
  defexport(reach_capture_split(arg1), span: false, do: ReachCapture.split(arg1))

  @doc "See `Oneiroi.Brain.Toolkit.ReachCapture.transcript/2`."
  defexport(reach_capture_transcript(key, ref),
    span: false,
    do: ReachCapture.transcript(key, ref)
  )

  ## ReachContext

  @doc "See `Oneiroi.Brain.Toolkit.ReachContext.build/4`."
  defexport(reach_context_build(resident_id, slug, injections, index),
    do: ReachContext.build(resident_id, slug, injections, index)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReachContext.incomplete/1`."
  defexport(reach_context_incomplete(slug), do: ReachContext.incomplete(slug))

  ## ReadAccess

  @doc "See `Oneiroi.Brain.Toolkit.ReadAccess.admit/2`."
  defexport(read_access_admit(turn, rows), do: ReadAccess.admit(turn, rows))

  @doc "See `Oneiroi.Brain.Toolkit.ReadAccess.allowed?/2`."
  defexport(read_access_allowed?(turn, target), do: ReadAccess.allowed?(turn, target))

  @doc "See `Oneiroi.Brain.Toolkit.ReadAccess.allowed?/3`."
  defexport(read_access_allowed?(turn, target, deliberate),
    do: ReadAccess.allowed?(turn, target, deliberate)
  )

  @doc "See `Oneiroi.Brain.Toolkit.ReadAccess.dyad?/1`."
  defexport(read_access_dyad?(turn), do: ReadAccess.dyad?(turn))

  @doc "See `Oneiroi.Brain.Toolkit.ReadAccess.labels?/2`."
  defexport(read_access_labels?(turn, labels), do: ReadAccess.labels?(turn, labels))

  @doc "See `Oneiroi.Brain.Toolkit.ReadAccess.messages?/2`."
  defexport(read_access_messages?(turn, messages), do: ReadAccess.messages?(turn, messages))

  ## Cut

  @doc "See `Oneiroi.Brain.Toolkit.Cut.around/3`."
  defexport(cut_around(text, phrase, around), span: false, do: Cut.around(text, phrase, around))

  @doc "See `Oneiroi.Brain.Toolkit.Cut.cut/2`."
  defexport(cut_cut(text, limit), span: false, do: Cut.cut(text, limit))

  ## Citable

  @doc "See `Oneiroi.Brain.Toolkit.Citable.from_param/0`."
  defexport(citable_from_param(), span: false, do: Citable.from_param())

  @doc "See `Oneiroi.Brain.Toolkit.Citable.from_sentence/0`."
  defexport(citable_from_sentence(), span: false, do: Citable.from_sentence())

  ## Uses

  @doc "See `Oneiroi.Brain.Toolkit.Uses.feedback/2`."
  defexport(uses_feedback(arg1, ref), span: false, do: Uses.feedback(arg1, ref))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.from_call/4`."
  defexport(uses_from_call(name, args, arg3, slug),
    span: false,
    do: Uses.from_call(name, args, arg3, slug)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Uses.from_injections/1`."
  defexport(uses_from_injections(injections), span: false, do: Uses.from_injections(injections))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.from_injections/2`."
  defexport(uses_from_injections(injections, opts),
    span: false,
    do: Uses.from_injections(injections, opts)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Uses.from_reply/2`."
  defexport(uses_from_reply(text, slug), span: false, do: Uses.from_reply(text, slug))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.memory?/1`."
  defexport(uses_memory?(injections), span: false, do: Uses.memory?(injections))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.memory?/2`."
  defexport(uses_memory?(injections, uses), span: false, do: Uses.memory?(injections, uses))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.output/5`."
  defexport(uses_output(turn, kind, ref, body, words),
    span: false,
    do: Uses.output(turn, kind, ref, body, words)
  )

  @doc "See `Oneiroi.Brain.Toolkit.Uses.present/1`."
  defexport(uses_present(injections), span: false, do: Uses.present(injections))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.report/3`."
  defexport(uses_report(n, target, how), span: false, do: Uses.report(n, target, how))

  @doc "See `Oneiroi.Brain.Toolkit.Uses.target/2`."
  defexport(uses_target(arg1, arg2), span: false, do: Uses.target(arg1, arg2))
end
