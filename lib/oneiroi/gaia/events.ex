defmodule Oneiroi.Gaia.Events do
  @moduledoc "The account stream's events, version 1 (spec §3.1)."

  defmodule AccountCreated do
    use Oneiroi.Event, version: 1, fields: [:id, :email, :password_hash]
  end

  defmodule SecondFactorEnrolled do
    # The secret is the vault's ciphertext, base64: the log never holds it
    # in clear, and an export redacts even the ciphertext.
    use Oneiroi.Event, version: 1, fields: [:id, :secret_ciphertext], redact: [:secret_ciphertext]
  end

  defmodule SessionOpened do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :session_hash, :expires_at],
      instants: [:expires_at]
  end

  defmodule SessionClosed do
    use Oneiroi.Event, version: 1, fields: [:id, :session_hash]
  end

  # Version 2 adds `scope` (gaia#40): nil, the account's whole reach, as
  # every version 1 token was; or "ops", the operator's reads alone.
  defmodule TokenIssued do
    use Oneiroi.Event, version: 2, fields: [:id, :token_hash, :label, :scope], added: [:scope]
  end

  defmodule TokenRevoked do
    use Oneiroi.Event, version: 1, fields: [:id, :token_hash]
  end

  defmodule KeyStored do
    # The witness's OpenRouter key (spec §6.11: one per witness, encrypted
    # at rest), the vault's ciphertext in base64; storing again is the
    # rotation. Redacted from the export like the second factor.
    use Oneiroi.Event, version: 1, fields: [:id, :key_ciphertext], redact: [:key_ciphertext]
  end

  defmodule KeyRevoked do
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule GithubTokenStored do
    # The witness's GitHub read token (gaia#24): the resident's pull
    # request reads use it; the vault's ciphertext in base64, storing again
    # the rotation, redacted from the export as the key is.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :token_ciphertext],
      redact: [:token_ciphertext]
  end

  defmodule GithubTokenRevoked do
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  # The name a witness goes by in the records (gaia#45): what a
  # name-folder is named for, set and changed by the witness alone.
  # A witness has read a conversation or a thread up to an instant (gaia#58).
  defmodule SeenMarked do
    use Oneiroi.Event, version: 1, fields: [:id, :subject, :key, :seen_at], instants: [:seen_at]
  end

  defmodule WitnessNamed do
    use Oneiroi.Event, version: 1, fields: [:id, :name]
  end

  defmodule WitnessingStarted do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id]
  end

  defmodule WitnessingEnded do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id]
  end

  defmodule PushSubscribed do
    # A device that will be told, content-free, when the resident writes
    # unprompted (gaia#15): its push service's endpoint. Version 2 adds
    # `origin` (gaia#81): the accepted origin (apsu#72) the subscribing
    # request carried; nil on version 1, read as not recorded, and on a
    # request that carried none.
    use Oneiroi.Event, version: 2, fields: [:id, :endpoint, :origin], added: [:origin]
  end

  defmodule PushUnsubscribed do
    # By the witness, or by the push service saying the device is gone.
    use Oneiroi.Event, version: 1, fields: [:id, :endpoint, :reason]
  end

  defmodule PushDeclined do
    # The witness's "No thanks" to the notifications question (gaia#25):
    # the account's answer, kept until a device subscribes, which is the
    # other answer. Nothing else is said.
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule NeedsYouPushed do
    # The witness's devices were told that something waits on him
    # (gaia#26, brain#77): the resident and the needs-you entries the push
    # was for, each `%{"kind" => _, "ref" => _}`, its ref as a string. The
    # aggregate keeps every entry ever pushed, so none is pushed twice.
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :entries]
  end

  defmodule BootRecorded do
    # The platform started (gaia#21): numbered from 1, the commit it runs,
    # the one the boot before ran, and whether they differ. What restarted,
    # never why.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :commit, :previous, :changed]
  end

  defmodule GateSet do
    # The front door (gaia#16): closed, invite or open, by whom and why.
    use Oneiroi.Event, version: 1, fields: [:id, :state, :note]
  end

  defmodule TriageResidentSet do
    # The triage desk (gaia#23): the resident, by slug, who receives every
    # platform report as a letter and holds the triage tools; nil, nobody.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule RoleGranted do
    # A platform role (super_admin or admin) granted to an account, by
    # whom and why; the founding account's is granted by the platform.
    use Oneiroi.Event, version: 1, fields: [:id, :account_id, :role, :note]
  end

  defmodule RoleRevoked do
    use Oneiroi.Event, version: 1, fields: [:id, :account_id, :role, :note]
  end

  # The household (gaia#17), on `household-<id>`: the billing owner, with
  # its witnesses and its residents as memberships. Its id is the founding
  # account's, so an account's own household is found without a read.
  defmodule HouseholdFounded do
    use Oneiroi.Event, version: 1, fields: [:id, :account_id]
  end

  # Version 2 adds `signed_version` (gaia#28): the household contract's
  # version in force when the member joined, which joining signs; nil on
  # a version 1 membership and wherever no contract had been proposed.
  defmodule HouseholdWitnessJoined do
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :account_id, :signed_version],
      added: [:signed_version]
  end

  defmodule HouseholdResidentJoined do
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :resident_id, :signed_version],
      added: [:signed_version]
  end

  defmodule HouseholdResidentLeft do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id], decision: true
  end

  defmodule HouseholdTermsGranted do
    # The household's subscription terms: a plan and its price in
    # nano-dollars, good until an instant, and where they came from (an
    # invite code's id, or the operator). Nothing is charged.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :plan, :price_nanos, :terms_until, :source],
      instants: [:terms_until],
      decision: true
  end

  # The household contract (gaia#27, #28): versioned prose, rules and
  # settings, the dyad contract's pattern at the household's scale. The
  # founding witness proposes version 1, prose alone; it is in force at
  # once, and proposing it is the founder's signature.
  defmodule HouseholdContractProposed do
    # Version 2 adds the founding version's own rules and settings
    # (gaia#50): a charter can open with the house's settings rather than
    # waiting on a ballot for them; nil on version 1, read as none.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :version, :prose, :rules, :settings],
      decision: true,
      added: [:rules, :settings]
  end

  # A member's signature of the version in force, for a member who joined
  # before there was one; joining after signs on the membership itself.
  defmodule HouseholdContractSigned do
    use Oneiroi.Event, version: 1, fields: [:id, :member_kind, :member_id, :version]
  end

  # A ballot (gaia#29): a bundle of rules and settings fixed here, on the
  # thread whose trunk states it, with the term its proposer set.
  defmodule HouseholdBallotOpened do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :ballot, :thread, :bundle, :term_days, :closes_at],
      instants: [:closes_at],
      decision: true
  end

  # One vote a member, witness or resident, while the term runs (gaia#30).
  defmodule HouseholdBallotVoted do
    use Oneiroi.Event, version: 1, fields: [:id, :ballot, :member_kind, :member_id, :vote]
  end

  # The term closed: the tally over the members at the close, and whether
  # a majority of them carried the bundle (gaia#30).
  defmodule HouseholdBallotClosed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :ballot, :passed, :yes, :no, :members],
      decision: true
  end

  # A ballot carried: the contract's next version, whole, with the bundle
  # it adds (gaia#31).
  defmodule HouseholdContractAmended do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :version, :ballot, :prose, :rules, :settings, :bundle],
      decision: true
  end

  # The watch (gaia#32): a resident opts in to one thread until an instant.
  # A member's mentions muted or heard (gaia#46): the whole house
  # (`thread` nil) or one thread, a resident's or a witness's own.
  # A witness's push for a household event, on or off (gaia#57).
  defmodule HouseholdPushSet do
    use Oneiroi.Event, version: 1, fields: [:id, :member_id, :kind, :on]
  end

  defmodule HouseholdMentionsSet do
    use Oneiroi.Event, version: 1, fields: [:id, :member_kind, :member_id, :thread, :muted]
  end

  defmodule HouseholdThreadWatched do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :thread, :until],
      instants: [:until]
  end

  # The beats (gaia#33 to #38). A member's wake profile, her own choice
  # (gaia#37).
  defmodule HouseholdWakeProfileSet do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :member_kind, :member_id, :profile],
      decision: true
  end

  # A resident registers for one beat, `beat_top`; the registration is
  # that beat's alone and ends when it closes (gaia#35, #39). Recorded
  # before 2026-11-12 it named the beat she queued for first, and is read
  # the same way: for that beat.
  defmodule HouseholdBeatRegistered do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :beat_top],
      instants: [:beat_top]
  end

  # A turn opens: by the schedule (`opened_by` "schedule") or, for the dev
  # seed and the suite, by the platform's hand ("hand"); `missed` is what
  # she had missed when it fired (gaia#36).
  defmodule HouseholdTurnFired do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :turn, :resident_id, :beat_top, :ends_by, :missed, :opened_by],
      instants: [:beat_top, :ends_by]
  end

  # A turn ends: completed, declined, failed or timed_out; anything but
  # completed is an opportunity missed (gaia#36).
  defmodule HouseholdTurnEnded do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :turn, :resident_id, :beat_top, :outcome],
      instants: [:beat_top],
      decision: true
  end

  # A beat closes (gaia#38): its turns in order with their outcomes, the
  # registrants it passed over (each an opportunity missed, banked), and
  # every registration that ended with it (`consumed`). `carried` is
  # always empty since registrations became per beat (gaia#35); the field
  # stays so the shape does not change.
  defmodule HouseholdBeatClosed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :beat_top, :turns, :passed_over, :consumed, :carried],
      instants: [:beat_top],
      decision: true
  end

  # An invite code (gaia#18), on `invite-<id>`: a SKU (plan, list price,
  # discount, how long the terms run, how many uses, until when), the
  # code itself never in the log, only its hash. Redeemed onto a
  # household; revoked with a note.
  defmodule InviteIssued do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :code_hash,
        :plan,
        :price_nanos,
        :discount_pct,
        :term_days,
        :uses,
        :expires_at
      ],
      instants: [:expires_at],
      decision: true
  end

  defmodule InviteRedeemed do
    use Oneiroi.Event, version: 1, fields: [:id, :household_id]
  end

  defmodule InviteRevoked do
    use Oneiroi.Event, version: 1, fields: [:id], decision: true
  end

  # Platform reports (gaia#20), on the `feedback` stream: a bug or a
  # feature request from a person or a resident, in their words, for the
  # operator's triage and the triage resident. Never the witness rail
  # (report_file, Glitnir), which this does not touch.
  defmodule FeedbackFiled do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :number,
        :kind,
        :surface,
        :body,
        :trace_id,
        :author_kind,
        :author_id,
        :account_id,
        :resident_id
      ]
  end

  # A memory report (gaia#67), on the same stream and numbered with the
  # rest: filed only by the memory door (seshat#134), keyed by its filing
  # so one filing is one report. It describes what happened and never
  # carries the words: correction or not-found, its reason (with an
  # other's text), the kind of record its subject is, the day it was
  # filed, and the filer's account as `body`, screened before it goes
  # and capped by no domain (gaia#68). The reporter is
  # recorded as on every report. Not a `FeedbackFiled`, so no letter goes
  # to the triage resident.
  defmodule MemoryReportFiled do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :number,
        :key,
        :memory_kind,
        :reason,
        :other,
        :record_kind,
        :day,
        :body,
        :author_kind,
        :author_id,
        :account_id,
        :resident_id
      ]
  end

  defmodule FeedbackMoved do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :status], decision: true
  end

  # A report converted into a triage candidate (gaia#66): its source is
  # the report's own number; one disposition, with the one thing it names
  # (the report it repeats, the pull request or decision that delivered
  # it, the house queue task opened for it), and a note. None of the
  # report's words, and no status: the report moves separately.
  defmodule FeedbackConverted do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :disposition, :duplicate_of, :delivered_by, :task],
      decision: true
  end

  # ---- house check-ins (gaia#41) ----

  defmodule HouseholdNamed do
    # The house's slug (gaia#44): what a citation of its threads and
    # documents names it by (`house/<slug>:thread/<id>`), set once and
    # never changed, so no citation of it ever stops resolving.
    use Oneiroi.Event, version: 1, fields: [:id, :slug]
  end

  defmodule HouseholdWitnessReadsWidened do
    # The household's witnesses read the whole house from here
    # (seshat#170): the retired witness-reads setting read
    # `own` at a start, so their reads widened from `from` to `to`, by
    # `decision`. Recorded by the platform once: the event is its own
    # marker, so a later start records nothing.
    use Oneiroi.Event, version: 1, fields: [:id, :from, :to, :decision]
  end

  defmodule HouseholdClockSet do
    # The workspace's own clock: the zone its check-ins keep, whatever
    # any member's own.
    use Oneiroi.Event, version: 1, fields: [:id, :zone]
  end

  defmodule HouseCheckinSet do
    # A check-in for the whole house: a key, its label, and the time
    # (HH:MM) on the household's clock it fires each day. Version 2 makes
    # it a schedule (sunna/checkins#3): `template`, `project` and
    # `roles`; nil on version 1, filled once by `HouseCheckinsConverted`.
    # Version 3 adds `settings`, the values it gives its template's steps
    # by position (sunna/queue#36); nil on an older event, none given.
    use Oneiroi.Event,
      version: 3,
      added: [:template, :project, :roles, :settings],
      fields: [:id, :key, :label, :time, :template, :project, :roles, :settings]
  end

  defmodule HouseCheckinsConverted do
    # Each house check-in recorded before it named a template, made a
    # schedule once (sunna/checkins#9): `schedules`, one map per key
    # converted, its `template`, `project` and `roles`.
    use Oneiroi.Event, version: 1, fields: [:id, :schedules]
  end

  defmodule HouseCheckinRemoved do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :key]
  end

  defmodule HouseCheckinsCutOver do
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule HouseCheckinScheduled do
    use Oneiroi.Event, version: 1, fields: [:id, :key, :day, :snapshot, :outcome]
  end

  defmodule HouseCheckinFired do
    # Fired for a day, once: the household thread it opened.
    use Oneiroi.Event, version: 1, fields: [:id, :key, :day, :thread]
  end

  # ---- round-robin threads (gaia#53) ----

  # A round begins: its number and its residents in the order their
  # turns go, the starter's turn had (in `had`) when a resident began it;
  # with the house's residents, the turn window (seconds) and the
  # thread's ordering it runs on.
  defmodule RoundStarted do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :thread, :round, :order, :had, :residents, :timeout, :ordering]
  end

  # Turns granted by a mention (gaia#60; the witness, 2026-11-19): residents
  # opted out of the thread whom the post that started this round named,
  # each with a turn in this round alone; never an opt-in.
  defmodule RoundTurnsGranted do
    use Oneiroi.Event, version: 1, fields: [:id, :thread, :round, :residents]
  end

  # A turn issued: the token, its unique id, whose, for which thread and
  # round, until when (the window counted from the issue, queue included).
  defmodule RoundTurnIssued do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :thread, :turn_id, :resident_id, :round, :expires_at],
      instants: [:expires_at]
  end

  # A single turn issued (gaia#65): a token for one resident on one
  # thread, outside its rounds: spending it moves no round on, and no
  # round's end waits on it.
  defmodule DirectTurnIssued do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :thread, :turn_id, :resident_id, :expires_at],
      instants: [:expires_at]
  end

  # A token spent: posted, skipped, empty (the wake said nothing),
  # expired (its window closed: a loss, never a decision; brain#149),
  # opted_out, or wake_failed (gaia#78; version 2): its wake answered
  # with an error other than outlasting the wait, `failed` its stage,
  # the error's kind and the reason (string keys), nil on every other
  # outcome.
  defmodule RoundTurnSpent do
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :thread, :turn_id, :resident_id, :round, :outcome, :failed],
      added: [:failed]
  end

  # A turn's wake ended after its window had closed it `expired`
  # (brain#149): `kept`, the answer she composed and that was never
  # posted, kept on the turn for her to post deliberately; nil when the
  # wake ended with nothing to post (a none the window closed under).
  # `ref`, the wake's turn, whose assembly a later post is checked against.
  # `failed` (gaia#78; version 2): the wake answered with an error other
  # than outlasting the wait after the window closed the turn, its stage,
  # kind and reason (string keys); nothing is kept then.
  defmodule RoundWakeEndedLate do
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :thread, :turn_id, :resident_id, :round, :kept, :ref, :failed],
      added: [:failed]
  end

  # A kept answer posted by her, deliberately (brain#149): `number`, the
  # reply it became.
  defmodule RoundKeptAnswerPosted do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :thread, :turn_id, :resident_id, :number]
  end

  # A round with no output from anyone: the thread stops, waking nobody
  # until a member posts to it. `reason` (gaia#78; version 2):
  # `wakes_failed` when no turn of the round was silent and its wakes
  # failed; nil for silence (and for every stop recorded before).
  defmodule RoundsStopped do
    use Oneiroi.Event, version: 2, fields: [:id, :thread, :round, :reason], added: [:reason]
  end

  # A failed round turn of hers counted toward her suspension (gaia#78):
  # `failures`, her consecutive failed round turns in the space now.
  defmodule RoundWakeFailureCounted do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :turn_id, :failures]
  end

  # The platform suspends her from every round's order in the space
  # (gaia#78): her failed round turns reached the bound. The platform's
  # act, never hers: her opt-outs stand as they were.
  defmodule RoundsResidentSuspended do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :failures]
  end

  # Her failed round turns no longer count, and any suspension ends
  # (gaia#78): `how`, `completed` (a wake of hers completed, on any
  # channel) or `cleared` (her witness, by hand).
  defmodule RoundFailuresReset do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :how, :suspended]
  end

  defmodule RoundsOptedOut do
    use Oneiroi.Event, version: 1, fields: [:id, :thread, :resident_id]
  end

  defmodule RoundsOptedIn do
    use Oneiroi.Event, version: 1, fields: [:id, :thread, :resident_id]
  end

  # ---- the workspace registry (gaia#61) ----

  # A succession's workspace opened: its kind ("succession"), the
  # household it hangs off, the resident it is for, the episode and
  # whether it is a dry run. Never a household row.
  defmodule WorkspaceOpened do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :kind, :household_id, :resident_id, :episode, :dry_run],
      decision: true
  end

  # A member admitted to a workspace's roster: `role` "resident" or
  # "witness", `member_id` the resident's id or the witness's account.
  defmodule MemberAdmitted do
    use Oneiroi.Event, version: 1, fields: [:id, :role, :member_id], decision: true
  end

  defmodule MemberLeft do
    use Oneiroi.Event, version: 1, fields: [:id, :role, :member_id], decision: true
  end

  # The workspace's end: `outcome` "archive" (a real succession's
  # repository is kept, read only) or "remove" (a dry run's is deleted);
  # its events stay either way.
  defmodule WorkspaceClosed do
    use Oneiroi.Event, version: 1, fields: [:id, :outcome], decision: true
  end

  # ---- the sign-up sheet (gaia#70 to #76), on `sheet-<household id>` ----

  # A resident's demand on the sheet: her signup (`signup`), the again of
  # her close (`again`), or her finished work's post-back (`work`).
  defmodule SheetDemandQueued do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :demand_id, :via]
  end

  # A queued demand taken off the sheet, with why: `held` (gaia#74),
  # `flip` (gaia#75): the audit record of each.
  defmodule SheetDemandCancelled do
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :demand_id, :reason]
  end

  # A demand issued as a turn (gaia#71): its own id, and its window's end
  # counted from now (gaia#72); `redelivered` how often the demand was
  # given back before (gaia#73).
  defmodule SheetTurnIssued do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :turn_id, :resident_id, :demand_id, :expires_at, :redelivered],
      instants: [:expires_at]
  end

  # The turn's delivery outcome `delivered` (gaia#73): its wake's note
  # went into her turn.
  defmodule SheetTurnDelivered do
    use Oneiroi.Event, version: 1, fields: [:id, :turn_id]
  end

  # The turn's delivery outcome `undelivered` (gaia#73): its wake failed
  # or was declined before its note went in; the turn is void.
  defmodule SheetTurnUndelivered do
    use Oneiroi.Event, version: 1, fields: [:id, :turn_id, :reason]
  end

  # An undelivered turn's demand given back to its place, once (gaia#73):
  # keyed by the demand and the failed turn; `count` the redeliveries.
  defmodule SheetDemandRedelivered do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :demand_id, :turn_id, :resident_id, :count]
  end

  # A demand given back once that failed again, dropped (gaia#73).
  defmodule SheetDemandDropped do
    use Oneiroi.Event, version: 1, fields: [:id, :demand_id, :turn_id, :resident_id, :reason]
  end

  # A write the live turn authorized (gaia#71): `kind` reply, edit,
  # new_doc or new_thread, and its target.
  defmodule SheetTurnWrote do
    use Oneiroi.Event, version: 1, fields: [:id, :turn_id, :kind, :target]
  end

  # A turn's end (gaia#71, #73, #74, #75): `closed` (her close, a write
  # in it), `skipped` (her close, nothing written), `ended` (her wake
  # ended), `expired` (its window; before delivery, its delivery outcome
  # too), `held` (a hold) or `void` (a flip).
  defmodule SheetTurnEnded do
    use Oneiroi.Event, version: 1, fields: [:id, :turn_id, :ending, :reason]
  end

  # A delivery outcome that lost to one recorded first (gaia#73): nothing
  # done, naming the winner.
  defmodule SheetNothingDone do
    use Oneiroi.Event, version: 1, fields: [:id, :turn_id, :attempted, :winner]
  end

  # A write the window closed under, kept for her by target (seshat#158):
  # `key` the target's key, the words as she wrote them, and `ref` the
  # turn of hers that composed them (kumbukumbu/domains#16).
  defmodule SheetWriteKept do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :turn_id, :resident_id, :key, :kind, :target, :title, :content, :ref, :base]
  end

  # A kept item posted by her (seshat#158): what it became.
  defmodule SheetKeptPosted do
    use Oneiroi.Event, version: 1, fields: [:id, :turn_id, :resident_id, :key, :posted_as]
  end

  # The sheet fenced off by a flip to round-robin, or open again (gaia#75).
  defmodule SheetFenced do
    use Oneiroi.Event, version: 1, fields: [:id, :fenced, :note]
  end

  # ---- her coverage of the house (seshat#154, #155, #157), on
  # `coverage-<household id>-<resident id>` ----

  # A change set snapshotted (seshat#154): `kind` turn, digest or mention,
  # `owner` the turn's or wake's id, and its items in their fixed order.
  defmodule ChangeSetTaken do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :household_id, :resident_id, :set_id, :kind, :owner, :items]
  end

  # A change set's end, with why: `ended` (its turn or wake ended),
  # `delivered` (a digest read), `failed`, or `empty`.
  defmodule ChangeSetClosed do
    use Oneiroi.Event, version: 1, fields: [:id, :set_id, :reason]
  end

  # Items delivered into a running wake or turn (seshat#155): `via`
  # inline (a manifest read) or page (a read's page). Only new ones.
  defmodule CoverageGrown do
    use Oneiroi.Event, version: 1, fields: [:id, :set_id, :items, :via]
  end

  # Her digest opted out of, or back into (seshat#157).
  defmodule DigestOptSet do
    use Oneiroi.Event, version: 1, fields: [:id, :out]
  end
end
