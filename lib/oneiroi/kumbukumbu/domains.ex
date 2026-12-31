defmodule Oneiroi.Kumbukumbu.Domains do
  @moduledoc """
  The domain system's one write decision (kumbukumbu/domains#13): every
  composition and delivery asks whether its inputs may reach the audience
  its words are written to. Domains say what a memory is about (`Rooms`);
  this says where it may land.

  **Inputs.** Every actual input is labelled before its words are used:
  its subject domains (`%{person, domain}` pairs, direct and every
  ancestor's, the caller's closure), or `:common_room` (an explicit
  classification, never an empty set), or `:unclassified` (missing,
  conflicting or failed provenance). Labels accumulate; permissions
  narrow.

  **Owners.** Each label is decided by its own owner's policy: a domain of
  her dyad's by the dyad agreement in force (agathos-daimon#76), a house's
  (`house/<id>`) by its catalogue in force (gaia#86), read the same way:
  an explicit deny wins, else an explicit allow, else the domain's
  default; a domain with no policy denies; an owner's common room with no
  policy of its own reaches every audience but a publication or a
  processor. The researcher is decided by a policy that names it, else by
  `KUMBUKUMBU_RESEARCHER_DEFAULT` (kumbukumbu#86), for every owner. A
  house's labels written back into that house are not leaving it.

  **Audiences.** Who a write reaches, resolved, never named: a person, a
  household, a workspace, a correspondent, a publication, a processor or
  the researcher. The dyad and her conversations are no audience: nothing
  inside the dyad is decided, so no caller builds one.

  **One decision.** The audience is told only that something was withheld
  by policy, with the decision id (`told/2`); she is told in her own
  context which input and which domains conflict (`named/2`). Nothing
  releases a withheld input: a held write goes to the disclosure judge or
  is written again.

  Pure but for `decide_for/3`, which reads the policies in force.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu.Conversation,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.Sessions,
      Oneiroi.Kumbukumbu.Error
    ],
    exports: [
      # oneiroi:allow unwrapped_export a behaviour Eunomia implements: a module, not a call
      DisclosureJudge,
      # oneiroi:allow unwrapped_export the scene deriver the library hands to Oneiroi.Derived.step as a module
      SceneFacts
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :domains

  alias Oneiroi.Kumbukumbu.Domains.Decision
  alias Oneiroi.Kumbukumbu.Domains.HousePolicy
  alias Oneiroi.Kumbukumbu.Domains.Ledger
  alias Oneiroi.Kumbukumbu.Domains.Rooms
  alias Oneiroi.Kumbukumbu.Domains.SceneFacts
  alias Oneiroi.Kumbukumbu.Domains.TurnReads

  @type label :: Decision.label()
  @type input :: Decision.input()
  @type audience :: Decision.audience()

  defexport(audience(arg1, arg2), do: Decision.audience(arg1, arg2))
  defexport(audience(arg1, arg2, arg3), do: Decision.audience(arg1, arg2, arg3))
  defexport(decide(arg1, arg2, arg3), do: Decision.decide(arg1, arg2, arg3))
  defexport(kinds(), span: false, do: Decision.kinds())
  defexport(decide_for(arg1, arg2, arg3), do: Decision.decide_for(arg1, arg2, arg3))
  defexport(rooms_attach(arg1, arg2), do: Rooms.attach(arg1, arg2))
  defexport(rooms_counterpart(arg1, arg2), span: false, do: Rooms.counterpart(arg1, arg2))
  defexport(rooms_for_turn(id, key, ref), do: Rooms.for_turn(id, key, ref))
  defexport(rooms_current(arg1, arg2), do: Rooms.current(arg1, arg2))
  defexport(rooms_door(arg1, arg2, arg3), span: false, do: Rooms.door(arg1, arg2, arg3))
  defexport(rooms_in_domain?(arg1, arg2), span: false, do: Rooms.in_domain?(arg1, arg2))
  defexport(rooms_name(arg1), span: false, do: Rooms.name(arg1))
  defexport(rooms_of_session(arg1, arg2), do: Rooms.of_session(arg1, arg2))
  defexport(house_policy_domains(arg1), do: HousePolicy.domains(arg1))

  defexport(ledger_assemble(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Ledger.assemble(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(ledger_bookmark_input(arg1, arg2), do: Ledger.bookmark_input(arg1, arg2))
  defexport(ledger_soul_guidance(arg1, arg2), do: Ledger.soul_guidance(arg1, arg2))
  defexport(ledger_bookmark_labels(arg1, arg2), do: Ledger.bookmark_labels(arg1, arg2))
  defexport(ledger_check(arg1, arg2, arg3, arg4), do: Ledger.check(arg1, arg2, arg3, arg4))

  defexport(ledger_check(arg1, arg2, arg3, arg4, arg5),
    do: Ledger.check(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(ledger_check_file(arg1, arg2, arg3, arg4),
    do: Ledger.check_file(arg1, arg2, arg3, arg4)
  )

  defexport(ledger_decode(arg1), do: Ledger.decode(arg1))
  defexport(ledger_encode(arg1), do: Ledger.encode(arg1))
  defexport(ledger_inputs(arg1, arg2, arg3), do: Ledger.inputs(arg1, arg2, arg3))
  defexport(ledger_inputs(arg1, arg2, arg3, arg4), do: Ledger.inputs(arg1, arg2, arg3, arg4))
  defexport(ledger_label_set(arg1), do: Ledger.label_set(arg1))
  defexport(ledger_labels_ledger(arg1), do: Ledger.labels_ledger(arg1))
  defexport(ledger_message_inputs(arg1, arg2), do: Ledger.message_inputs(arg1, arg2))
  defexport(ledger_message_inputs(arg1, arg2, arg3), do: Ledger.message_inputs(arg1, arg2, arg3))
  defexport(ledger_metadata(arg1, arg2), do: Ledger.metadata(arg1, arg2))
  defexport(ledger_metadata_many(arg1, arg2), do: Ledger.metadata_many(arg1, arg2))
  defexport(ledger_piece_inputs(arg1, arg2), do: Ledger.piece_inputs(arg1, arg2))

  defexport(ledger_read_inputs(arg1, arg2, arg3, arg4),
    do: Ledger.read_inputs(arg1, arg2, arg3, arg4)
  )

  defexport(ledger_restricted_sections, do: Ledger.restricted_sections())

  defexport(ledger_review_soul(arg1, arg2, arg3, arg4, arg5),
    do: Ledger.review_soul(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(ledger_timeline_labels(arg1), do: Ledger.timeline_labels(arg1))
  defexport(ledger_turn_label_set(arg1, arg2), do: Ledger.turn_label_set(arg1, arg2))

  defexport(ledger_withheld_domains(arg1, arg2, arg3),
    do: Ledger.withheld_domains(arg1, arg2, arg3)
  )

  defexport(scene_facts_covered_terms(arg1, arg2),
    span: false,
    do: SceneFacts.covered_terms(arg1, arg2)
  )

  defexport(scene_facts_for_scenes(arg1, arg2), do: SceneFacts.for_scenes(arg1, arg2))
  defexport(scene_facts_label(arg1), span: false, do: SceneFacts.label(arg1))
  defexport(scene_facts_normalize(arg1), span: false, do: SceneFacts.normalize(arg1))
  defexport(scene_facts_owner(arg1), span: false, do: SceneFacts.owner(arg1))
  defexport(scene_facts_range(arg1, arg2), span: false, do: SceneFacts.range(arg1, arg2))
  defexport(scene_facts_scene_bounds(arg1, arg2), do: SceneFacts.scene_bounds(arg1, arg2))
  defexport(scene_facts_scene_labels(arg1, arg2), do: SceneFacts.scene_labels(arg1, arg2))
  defexport(named(arg1, arg2), do: Decision.named(arg1, arg2))
  defexport(told(arg1, arg2), do: Decision.told(arg1, arg2))
  defexport(turn_reads_note(arg1, arg2, arg3), do: TurnReads.note(arg1, arg2, arg3))
  defexport(turn_reads_sections(arg1, arg2, arg3), do: TurnReads.sections(arg1, arg2, arg3))

  defexport(turn_reads_shown(arg1, arg2, arg3, arg4, arg5),
    do: TurnReads.shown(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(turn_reads_shown_of(arg1, arg2), do: TurnReads.shown_of(arg1, arg2))

  # A system registry (apsu#93): what each turn read deliberately, for its
  # input ledger (kumbukumbu/domains#14), gathered by `Oneiroi.Kumbukumbu`.
  @doc false
  def children, do: [Oneiroi.Kumbukumbu.Domains.TurnReads]

  @doc false
  def processes, do: [{:kumbukumbu_turn_reads, :local}]

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_withheld_by_policy,
       "withheld by policy: what this turn's context holds may not reach that audience, by the domain policies of its owners (her dyad's agreement, a house's catalogue), and no review released it; nothing was delivered (kumbukumbu/domains#13, kumbukumbu#82)",
       remedy:
         "say it where the policies allow (in your own chat, or to an audience they grant), redo it without what held it (delivery_redo), or let the turn's context move on; the policies are their owners' to change by agreement or ballot"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:disclosure_judge, "KUMBUKUMBU_DISCLOSURE_JUDGE",
       cast: &__MODULE__.cast_judge/1,
       default: "eunomia",
       usage:
         "which disclosure judge reviews a delivery her turn's ledger held back (kumbukumbu#82, `Oneiroi.Kumbukumbu.Domains.DisclosureJudge`): eunomia, her configured judge model (hers, else EUNOMIA_JUDGE_MODEL), billed under judge to the witness (the witness's ruling, 2026-11-20: every resident already has one); none refuses every review, for a deployment with no judge"},
      {:researcher_default, "KUMBUKUMBU_RESEARCHER_DEFAULT",
       cast: &__MODULE__.cast_allow/1,
       default: "allow",
       usage:
         "whether a domain with no policy of its own may reach the researcher, the reader's research pass a question goes to (kumbukumbu#86, the witness's ruling 2026-11-20): allow (Lily's lean: broad freedom to search, the answers labelled with the asking turn either way) or deny; a domain's own policy always decides first"},
      {:disclosure_judge_ms, "KUMBUKUMBU_DISCLOSURE_JUDGE_MS",
       cast: :integer,
       default: "60000",
       tag: :bound,
       usage:
         "how long the disclosure judge may take over one candidate before the review fails and the delivery fails closed (kumbukumbu#82); a bound, not measured"}
    ]
  end

  @doc false
  def cast_judge("none"), do: {:ok, :none}
  def cast_judge("eunomia"), do: {:ok, :"Elixir.Oneiroi.Eunomia"}

  # oneiroi:allow error_site: a config cast's contract is {:error, report_line}, printed at boot (Oneiroi.Config)
  def cast_judge(other), do: {:error, "is #{inspect(other)}, expected \"none\" or \"eunomia\""}

  @doc false
  def cast_allow(v) when v in ["allow", "deny"], do: {:ok, v}

  # oneiroi:allow error_site: a config cast's contract is {:error, report_line}, printed at boot (Oneiroi.Config)
  def cast_allow(other), do: {:error, "is #{inspect(other)}, expected \"allow\" or \"deny\""}
end
