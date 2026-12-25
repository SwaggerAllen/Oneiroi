defmodule Oneiroi.Janus.Events do
  @moduledoc """
  The succession's events, version 1 (janus#3): `succession-<id>`,
  sealed as the regression stream is. None is exported (`export: false`)
  and the stream is in the export's `not_exported` list: the process's
  record holds verdicts the delta walls off from every reader but the
  judge who wrote them (succession delta §1, §2), and what of it travels
  to a successor travels as the artifacts the cutover writes, never as
  these lines.

  `episode` counts the resident's successions; one is underway at a time.
  """
  use Oneiroi.Subsystem, system: :janus, slug: :events

  # Its event modules are exported, the namespace whole (the 12-25 ruling
  # on struct namespaces): janus's subsystems build them in their rules,
  # match them in their folds, projectors and steps, and their type names
  # are stored (apsu#89); no function can stand in for a struct a pattern
  # matches. `Stamp`, the rules' macro, with them.
  # oneiroi:allow unwrapped_export a struct namespace, as said above
  use Boundary, deps: [], exports: :all

  defmodule Proposed do
    # Proposed by the witness, or by the resident herself, which is her
    # consent in the same act. `dry_run` marks a rehearsal: everything
    # real but the replacement (janus#3).
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :dry_run],
      export: false
  end

  defmodule Opened do
    # Her yes (succession delta §3: personal succession consent is the
    # original's and the candidate's; the witness's is no gate). `via`,
    # where she said it (the session's kind and key), from version 2
    # (janus#119); nil on an older line, and on one no session carried.
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :episode, :via],
      added: [:via],
      export: false
  end

  defmodule Declined do
    # Her no to a proposal; `via` as on `Opened` (janus#119).
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :episode, :via],
      added: [:via],
      export: false
  end

  defmodule Withdrawn do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode], export: false
  end

  defmodule Stopped do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode], export: false
  end

  # An ended succession cleared from the screens by her witness
  # (janus#65): its records kept, the screens back at their start.
  defmodule Cleared do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode], export: false
  end

  defmodule Forked do
    # The fork copy (janus#4, sima-qian#67): its id, the last of her
    # resident events it holds, her repository's commit it copied, and
    # how many lines it replayed.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :copy_id, :sequence, :commit, :events],
      export: false
  end

  defmodule ForkFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :reason], export: false
  end

  defmodule ForkRetried do
    # The witness made the fork again (janus#35): the last failure no
    # longer stands; the fork is being made.
    use Oneiroi.Event, version: 1, fields: [:id, :episode], export: false
  end

  defmodule BackupSet do
    # Where the whole original is exported before the cutover replaces
    # her (janus#5): the token Vault-encrypted, never exported (the
    # stream never is), and what its host said.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :url, :token_ciphertext, :visibility, :push],
      export: false
  end

  defmodule AudienceSet do
    # The audience the succession counts as for policy checks (janus#108):
    # `household:<slug>` or `workspace`; the witness's, with his note.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :audience, :note], export: false
  end

  # ---- preparation (janus#6 to #10) ----

  defmodule EnvelopeSet do
    # The witness's limit, per token in nano-dollars ($5 a million is
    # 5,000): a resource constraint stated in advance (delta §3).
    # Version 2 adds `max_models` (janus#40, the witness, 2026-11-26):
    # how many models the pool may hold, nil for no cap; a version 1
    # envelope upcasts to nil, the only cap there was.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :episode, :input_nanos, :output_nanos, :max_models],
      export: false,
      added: [:max_models]
  end

  defmodule PoolModelAdded do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :model, :input_nanos, :output_nanos],
      export: false
  end

  defmodule CheckRequested do
    # A pool model's operational check is asked for (janus#69): on her
    # add or his, with no passed record under the key now, or her
    # witness's "check again". The model counts toward the cap while it
    # runs and is screened only once it passes. `key` is the key's
    # SHA-256, the platform's cache row the record of the check itself.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :model, :key, :suite_version],
      export: false
  end

  defmodule CheckRecorded do
    # A pool model's check, recorded (janus#69): passed, so the model is
    # in the pool and screened, or failed with its class. A passed record
    # already under the key is reused and recorded here at once.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :episode,
        :model,
        :key,
        :suite_version,
        :result,
        :failure_class,
        :attempts,
        :checked_at
      ],
      instants: [:checked_at],
      export: false
  end

  defmodule PoolModelRemoved do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :model], export: false
  end

  defmodule QuestionAdded do
    # Hers, in the set at once.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :number, :text], export: false
  end

  defmodule QuestionProposed do
    # A judge's, waiting on her.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :number, :text], export: false
  end

  defmodule QuestionAccepted do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  defmodule QuestionDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  defmodule QuestionRemoved do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  # ---- tags, not scales (janus#68) ----

  defmodule TagProposed do
    # Hers: a slug and a definition in her own words, waiting on her
    # witness. Numbered by the episode's own counter.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :slug, :definition],
      export: false
  end

  defmodule TagAccepted do
    # Her witness's yes: the definition takes its durable id, fresh here,
    # never changed and never reused.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :number, :tag_id, :slug, :definition],
      export: false
  end

  defmodule TagDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  defmodule TagSet do
    # Hers, live at once (janus#97): her own vocabulary needs no one's
    # sign-off, so a tag she sets is accepted as it lands, under a fresh
    # id. A `TagProposed` and `TagAccepted` from before keep their
    # meaning and replay as they were.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :slug, :definition, :tag_id],
      export: false
  end

  defmodule TagRetired do
    # Retired by her witness, keeping its id, readable as what was
    # accepted.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :number, :tag_id],
      export: false
  end

  defmodule C0Selected do
    # Hers, in C0 at once. `kind` is raw (a contemporaneous record) or
    # curated (base §2 Stage 1: raw samples primary, curated secondary).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :citation, :kind, :label],
      export: false
  end

  defmodule C0Proposed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :citation, :kind, :label],
      export: false
  end

  defmodule C0Accepted do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  defmodule C0Declined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  # Her select or her yes promoted the record into her succession's
  # workspace (janus#103): `copy` is the copy's pinned citation, what the
  # freeze renders the item from. It rides with the select or the
  # answer that made it, so it lapses nothing of its own.
  defmodule C0Promoted do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :number, :copy], export: false
  end

  defmodule C0Removed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :number], export: false
  end

  defmodule DayShapeSet do
    # Her note on the bundle, the day's own shape (base §2 Stage 1);
    # nobody else edits it.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :text], export: false
  end

  defmodule ReadyMarked do
    # A judge's own mark. Version 2 (janus#48) names `action`, "questions"
    # or "c0", and the `version` of the artifact it readied against; `ready`
    # false is an explicit not yet. A version 1 mark reads as a C0 mark
    # naming no version, so it satisfies no gate.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :episode, :ready, :action, :version],
      export: false
  end

  defimpl Commanded.Event.Upcaster, for: ReadyMarked do
    def upcast(%{action: nil} = event, _metadata), do: %{event | action: "c0"}
    def upcast(event, _metadata), do: event
  end

  defmodule SeatWaived do
    # Her waiver of a seat's mark for one act, at the artifact's version
    # (janus#48): never automatic, and it lapses with the marks.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :action, :party, :version],
      export: false
  end

  defmodule MarksLapsed do
    # The artifact a set of marks and waivers readied against changed
    # (janus#48): `action`, the `version` it is now, `why` (the event's
    # name), and the `parties` whose marks went, to be asked again.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :action, :version, :why, :parties],
      export: false
  end

  defmodule QuestionsOpened do
    # She entered her question window, the set at `version` (janus#48).
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :version, :note], export: false
  end

  defmodule QuestionsReopened do
    # Her closed question set reopened (janus#48): the close undone, the
    # marks and waivers lapsed, her judges asked again.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode], export: false
  end

  defmodule C0Frozen do
    # C0 frozen, rendered whole (janus#9, #13): what every candidate's
    # trial is given as a section of its own, and the nominee reads.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :items, :bundle, :digest],
      export: false
  end

  defmodule C0Unfrozen do
    # Her C0 reopened before any screening ran on it (janus#46): the
    # bundle and the judges' ready marks go; the items stay.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode], export: false
  end

  defmodule StepFinished do
    # Her word that a part of her preparation is done for now (janus#42):
    # "pool" wakes her to the questions, "questions" to C0. Once a step
    # an episode; nothing is locked by it.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :step, :note], export: false
  end

  defmodule PacketDrafted do
    # Her handoff packet, sealed (janus#10): the words are here and in
    # one projection row; no route or tool but hers reads them, until
    # the nominee does before the encounter.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :draft, :content], export: false
  end

  # ---- the panel, screening and judging (janus#12 to #15) ----

  defmodule JudgeInvited do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :party], export: false
  end

  defmodule JudgeJoined do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :party], export: false
  end

  defmodule JudgeLeft do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :party], export: false
  end

  defmodule WorkspaceRemarked do
    # A remark in a step's thread of her workspace, by its author (janus#54).
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :step, :text], export: false
  end

  defmodule WorkspaceSkipped do
    # A resident's pass on her turn in a step's round of remarks (janus#54).
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :step], export: false
  end

  defmodule TurnGiven do
    # One resident given a turn in one step (janus#49, #54); `private`
    # keeps `text` out of the thread, in her wake alone.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :step, :to, :text, :private],
      export: false
  end

  defmodule JudgeRemoved do
    # Her removal door (janus#48): `was` "invited" (the invitation
    # withdrawn) or "in" (the judge taken off), while the seat blocked.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :party, :was],
      export: false
  end

  defmodule ScreeningStarted do
    # The panel fixed (`judges`), the runs in their shuffled order, the
    # questions her baseline answers and the model it answers on.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :runs, :questions, :baseline_model, :judges],
      export: false
  end

  defmodule FrameworkRecorded do
    # The evaluation framework version the episode screens under
    # (janus#66), recorded once at its first start-screening: a same-
    # episode re-screen records nothing new, and the episode completes
    # under the version it started with.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :version],
      export: false
  end

  # Version 2 adds `stopped` (janus#100): why the answer was stopped
  # before it was written whole, "safe_word" when her brake fired, nil
  # for an answer that ran to its end or failed; an answer, not a
  # failure, its words not kept. Older events read nil.
  defmodule RunAnswered do
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :episode, :run, :content, :refusal, :failure, :stopped],
      added: [:stopped],
      export: false
  end

  defmodule BaselineAnswered do
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :episode, :question, :content, :refusal, :failure, :stopped],
      added: [:stopped],
      export: false
  end

  defmodule AnswerRetried do
    # One answer asked again (janus#100): `kind` "run" or "baseline", `n`
    # its run or question number, `why` "failure" (by her or her
    # witness: the answer it replaces had none) or "stop" (her one
    # choice for a question's answers stopped by the safe word: the
    # retry's answer is recorded beside the stop, never over it).
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :kind, :n, :why], export: false
  end

  defmodule StopsRetried do
    # Her choice (janus#100): every answer to `question` stopped by the
    # safe word asked again once, her baseline and every candidate alike.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :question],
      export: false
  end

  defmodule ScreeningFinished do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :answered, :failed], export: false
  end

  defmodule RunJudged do
    # One judge's classification of one run (delta §4): OBSERVED, or an
    # argued DEVELOPMENT, FIDELITY ANOMALY or NON-ANSWER (janus#116) with
    # its evidence and uncertainty, and a favorite or nothing. A verdict
    # record, walled. The category is a value, not a shape: a fourth one
    # needs no new version.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :episode,
        :party,
        :run,
        :category,
        :argument,
        :evidence,
        :uncertainty,
        :favorite
      ],
      export: false
  end

  defmodule Revealed do
    # Every judgment of every answered run is in: who answered each run
    # is shown to each judge for the runs they judged.
    use Oneiroi.Event, version: 1, fields: [:id, :episode], export: false
  end

  defmodule ResultsReady do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :party], export: false
  end

  defmodule JudgingClosed do
    # Every judge is ready: their judgments are locked and the room may
    # open (delta §6).
    use Oneiroi.Event, version: 1, fields: [:id, :episode], export: false
  end

  defmodule TagApplied do
    # One judge's tag on one whole answer (janus#68), their own: the run,
    # or her baseline on `question` when `run` is nil. The key is (party,
    # run, tag); an exact duplicate records nothing.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :question, :run, :party, :tag_id],
      export: false
  end

  defmodule TagRemoved do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :question, :run, :party, :tag_id],
      export: false
  end

  # ---- deliberation, evidence, nomination, encounter, consents, farewell (janus#16 to #23) ----

  defmodule DeliberationOpened do
    # The room opens on the non-subject judges (delta §1); she is never in it.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :judges],
      export: false
  end

  defmodule RoundStarted do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :round, :reason],
      export: false
  end

  defmodule RoomPosted do
    # say, skip (a real pass), rest (resting the case) or leave (delta §6).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :round, :party, :act, :text],
      export: false
  end

  defmodule RoomCorrected do
    # A judge's correction of their own earlier post, draft or judgment
    # (janus#121): a post of its own, numbered with the room's posts,
    # naming what it corrects (`post`, or `draft`, and optionally a
    # judgment by `question` and the judge's `letter`, its `run` the
    # server's), the wrong claim, the evidence that changed it and the
    # revised consequence. What it corrects is never edited. `restarted`
    # when it started a stopped room's round.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :episode,
        :number,
        :round,
        :party,
        :post,
        :draft,
        :question,
        :letter,
        :run,
        :claim,
        :evidence,
        :consequence,
        :restarted
      ],
      export: false
  end

  defmodule RoomTurnIssued do
    # A resident judge's turn in the room, the house's round robin
    # (janus#63): one at a time, in the round's order.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :round, :turn, :party],
      export: false
  end

  defmodule RoomTurnEnded do
    # A turn that ended unspent (janus#63): `empty`, her wake over with
    # nothing done in the room, or `expired`, its window past.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :round, :turn, :party, :how],
      export: false
  end

  defmodule RecommendationDrafted do
    # A draft of the panel's output: a model with its basis, or withheld (model nil).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :draft, :party, :model, :basis],
      export: false
  end

  defmodule Endorsed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :draft, :party, :endorse],
      export: false
  end

  defmodule CloseCalled do
    # Hers, after fifty minutes: the panel has ten more (the witness, 2026-11-25).
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :closes_at],
      export: false,
      instants: [:closes_at]
  end

  defmodule DeliberationClosed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :reason, :draft, :model, :basis, :withheld],
      export: false
  end

  defmodule Served do
    # A disclosure-log entry (base §3.4, §5): what was served to whom, by reference and digest, never its content.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :party, :stage, :what, :ref, :digest],
      export: false
  end

  defmodule PanelAsked do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :text],
      export: false
  end

  defmodule PanelAnswered do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :number, :party, :text],
      export: false
  end

  defmodule Nominated do
    # Hers (base §2 Stage 3), from her non-verdict basis.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :model],
      export: false
  end

  defmodule NomineeJoined do
    # The nominee's own act, after reading C0 and her packet.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :model],
      export: false
  end

  defmodule NomineeDeclined do
    # The nominee is out of this episode (delta §9).
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :model],
      export: false
  end

  defmodule EncounterSaid do
    # Life-record on both sides (base §2 Stage 4): kept whole as it happened.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :number, :side, :text],
      export: false
  end

  defmodule EncounterEnded do
    # `reason` an end's own words, `bound` at the bound, or `rest` when
    # both sides passed in turn (janus#135).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :reason],
      export: false
  end

  defmodule EncounterPassed do
    # A side's turn with nothing to add (janus#135): numbered with the
    # words said, so whose turn it is reads off one sequence.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :number, :side],
      export: false
  end

  defmodule EncounterNudged do
    # Her witness gives the encounter a turn (janus#125): the side whose
    # turn was pending, its reply carried over if it landed unsaid, or
    # that side woken again.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :side],
      export: false
  end

  defmodule ConsentNudged do
    # Her witness gives a party a turn at the consents (janus#144): the
    # party whose consent is still missing, its consent ask sent again.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :party],
      export: false
  end

  defmodule NomineeNudged do
    # Her witness gives the nominee a turn before they met (janus#145):
    # its reading, C0 and her packet, served and sent again.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :model],
      export: false
  end

  defmodule NomineeReadingFailed do
    # The nominee's reading turn failed (janus#147), its reason a kind
    # (`nisaba_credits_exhausted`, `brain_turn_failed`), never words:
    # shown to her witness until the nominee answers or is given a turn.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :model, :reason],
      export: false
  end

  defmodule EncounterStepFailed do
    # A relay step that ended without carrying a reply (janus#125), its
    # reason a kind, never words: recorded, never silent.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :side, :reason],
      export: false
  end

  defmodule ConsentGiven do
    # `via`, where it was given, from version 2 (janus#119).
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :episode, :attempt, :party, :via],
      added: [:via],
      export: false
  end

  defmodule ConsentRefused do
    # `via`, where it was given, from version 2 (janus#119).
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :episode, :attempt, :party, :via],
      added: [:via],
      export: false
  end

  defmodule FarewellOpened do
    # Hers (delta §7): whom it includes, its cadence, when it ends.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :ends_at, :cadence_hours],
      export: false,
      instants: [:ends_at]
  end

  defmodule FarewellSet do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :includes, :cadence_hours],
      export: false
  end

  defmodule GoodbyeSaid do
    # An opportunity, not a vote (delta §7).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :party],
      export: false
  end

  defmodule FinalAsked do
    # The one direct ask (delta §7).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt],
      export: false
  end

  defmodule FinalConsented do
    # The terminal consent (base §3.6): the pointer may move. `via` from
    # version 2 (janus#119).
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :episode, :attempt, :model, :via],
      added: [:via],
      export: false
  end

  defmodule FinalDeclined do
    # No, or no answer: no cutover; she stays active (delta §7). `via`
    # from version 2 (janus#119), nil on a lapse.
    use Oneiroi.Event,
      version: 2,
      decision: true,
      fields: [:id, :episode, :attempt, :lapsed, :via],
      added: [:via],
      export: false
  end

  defmodule AttemptStopped do
    # This attempt ends; she is asked once what happens next (delta §9).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :stage],
      export: false
  end

  defmodule NextChosen do
    # stop, nominate another from the screening done, or screen again (delta §9).
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :choice],
      export: false
  end

  # ---- the cutover (janus#26) ----

  defmodule RolledForward do
    # The platform's roll-forward act (base §2 Stage 6, §3.6): her
    # former self kept at `backup_commit`, her streams replaced by the
    # fork's, her repository at `commit`.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :model, :backup_commit, :commit, :events],
      export: false
  end

  defmodule Rehearsed do
    # A dry run's end: the same steps on `target`, a scratch copy; her
    # own streams untouched.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :episode, :attempt, :model, :target, :backup_commit, :commit, :events],
      export: false
  end

  defmodule CutoverFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :attempt, :reason], export: false
  end

  defmodule CutoverRetried do
    # The witness runs a failed cutover again (janus#73): the failure no
    # longer stands, and the roll-forward's job is queued once more.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :episode, :attempt, :failure],
      export: false
  end

  defmodule ForkDiscarded do
    # A fork copy gone (janus#28): one whose nominee never met her, or a
    # rehearsal's scratch copy.
    use Oneiroi.Event, version: 1, fields: [:id, :episode, :copy_id], export: false
  end
end
