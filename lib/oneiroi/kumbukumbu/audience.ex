defmodule Oneiroi.Kumbukumbu.Audience do
  @moduledoc """
  The audience decision (kumbukumbu#79, kumbukumbu#97; Lily's
  `design/audience-policy.md` @41423231be51, Scarlett's pencil and the
  witness's answers): the one service every composition and delivery asks
  whether its inputs may reach its audience. Domains say what a memory is
  about (`Domains`); this says where it may land.

  **Inputs.** Every actual input is labelled before its words are used:
  its subject domains (`%{person, domain}` pairs, direct and every
  ancestor's, the caller's closure), or `:common_room` (an explicit
  classification, never an empty set), or `:unclassified` (missing,
  conflicting or failed provenance). Labels accumulate; permissions
  narrow (§3).

  **Audiences.** Resolved, never named (§2.3, §2.8): a kind (`dyad`,
  `conversation`, `person`, `household`, `workspace`, `correspondent`,
  `publication`, `processor`, `researcher`; kumbukumbu#97: no export,
  which carries her whole record to her, and no thread, which counts as
  its household's or workspace's), an id, the participants at decision
  time, its visibility and delivery route. The dyad (the resident and her
  witness) and her own private context are always permitted: fail closed
  governs disclosure, never memory itself (§0.2), and unclassified
  material is never disclosed outside them (the witness's answer 3).

  **Policies.** The dyad agreement's `domain_policies` (agathos-daimon#53;
  the witness's call: the dyad holds them). For each label, the domain's
  policy: an explicit deny wins, else an explicit allow, else the
  domain's default (the witness's call, 2026-11-20). A domain with no
  policy is unresolved and denies every audience past the dyad. The
  common room with no policy of its own reaches every audience but a
  publication or a processor, which need one (a configuration point,
  his to change by agreement).

  **Modes.** `:soft` for the resident's own composition: a withheld input
  is named with the domains that conflict, and may be deliberately
  unwrapped (`unwrap/3`, a new decision each time). `:hard` for delivery
  to the audience: a withheld input is the generic `withheld_by_policy`
  and the decision id, nothing more (§5.4).

  **The researcher** (the witness's ruling, 2026-11-20: "let's make the
  researcher an audience"; kumbukumbu#86): the reader's research pass,
  where a research question's words go. A domain with a policy is
  decided by it; one without is decided by
  `KUMBUKUMBU_RESEARCHER_DEFAULT`, `allow` (Lily's lean, his to flip:
  she should have broad freedom to search, and the answers carry the
  asking turn's labels either way) or `deny`.

  Pure but for `decide_for/4`, which reads the policies in force.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu.Conversation,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.Store,
      Oneiroi.Kumbukumbu.Sessions,
      Oneiroi.Kumbukumbu.Error
    ],
    exports: [
      # oneiroi:allow unwrapped_export a behaviour Eunomia implements: a module, not a call
      DisclosureJudge,
      # oneiroi:allow unwrapped_export the scene deriver the library hands to Oneiroi.Derived.step as a module
      SceneFacts
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :audience

  alias Oneiroi.Kumbukumbu.Audience.Decision
  alias Oneiroi.Kumbukumbu.Audience.Domains
  alias Oneiroi.Kumbukumbu.Audience.HousePolicy
  alias Oneiroi.Kumbukumbu.Audience.Ledger
  alias Oneiroi.Kumbukumbu.Audience.SceneFacts
  alias Oneiroi.Kumbukumbu.Audience.TurnReads

  @type label :: Decision.label()
  @type input :: Decision.input()
  @type audience :: Decision.audience()

  defexport(audience(arg1, arg2), do: Decision.audience(arg1, arg2))
  defexport(audience(arg1, arg2, arg3), do: Decision.audience(arg1, arg2, arg3))
  defexport(decide(arg1, arg2, arg3, arg4), do: Decision.decide(arg1, arg2, arg3, arg4))
  defexport(decide_for(arg1, arg2, arg3, arg4), do: Decision.decide_for(arg1, arg2, arg3, arg4))
  defexport(domains_attach(arg1, arg2), do: Domains.attach(arg1, arg2))
  defexport(domains_counterpart(arg1, arg2), span: false, do: Domains.counterpart(arg1, arg2))
  defexport(domains_current(arg1, arg2), do: Domains.current(arg1, arg2))
  defexport(domains_door(arg1, arg2, arg3), span: false, do: Domains.door(arg1, arg2, arg3))
  defexport(domains_in_domain?(arg1, arg2), span: false, do: Domains.in_domain?(arg1, arg2))
  defexport(domains_name(arg1), span: false, do: Domains.name(arg1))
  defexport(domains_of_session(arg1, arg2), do: Domains.of_session(arg1, arg2))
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
  defexport(told(arg1, arg2), do: Decision.told(arg1, arg2))
  defexport(turn_reads_note(arg1, arg2, arg3), do: TurnReads.note(arg1, arg2, arg3))
  defexport(turn_reads_sections(arg1, arg2, arg3), do: TurnReads.sections(arg1, arg2, arg3))

  defexport(turn_reads_shown(arg1, arg2, arg3, arg4, arg5),
    do: TurnReads.shown(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(turn_reads_shown_of(arg1, arg2), do: TurnReads.shown_of(arg1, arg2))
  defexport(unwrap(arg1, arg2, arg3), test: true, do: Decision.unwrap(arg1, arg2, arg3))

  # A system registry (apsu#93): what each turn read deliberately, for its
  # input ledger (kumbukumbu#80), gathered by `Oneiroi.Kumbukumbu`.
  @doc false
  def children, do: [Oneiroi.Kumbukumbu.Audience.TurnReads]

  @doc false
  def processes, do: [{:kumbukumbu_turn_reads, :local}]

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_withheld_by_policy,
       "withheld by policy: what this turn's context holds may not reach that audience, by the dyad's domain policies, and no review released it; nothing was delivered (kumbukumbu#80, #82)",
       remedy:
         "say it where the policies allow (in your own chat, or to an audience they grant), or let the turn's context move on; the policies are the dyad's to change by agreement"},
      {:kumbukumbu_unwrap_refused,
       "an unwrap releases one withheld input from her own composition by her deliberate act, with a note; delivery to an audience has no unwrap (kumbukumbu#79)",
       remedy: "name an input the decision withheld, and say why you release it"}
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
         "which disclosure judge reviews a delivery her turn's ledger held back (kumbukumbu#82, `Oneiroi.Kumbukumbu.Audience.DisclosureJudge`): eunomia, her configured judge model (hers, else EUNOMIA_JUDGE_MODEL), billed under judge to the witness (the witness's ruling, 2026-11-20: every resident already has one); none refuses every review, for a deployment with no judge"},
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
