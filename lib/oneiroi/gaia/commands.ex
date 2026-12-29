defmodule Oneiroi.Gaia.Commands do
  @moduledoc "The account aggregate's commands (spec §3.1)."

  defmodule CreateAccount do
    use Oneiroi.Command, fields: [:id, :email, :password_hash]
  end

  defmodule EnrollSecondFactor do
    use Oneiroi.Command, fields: [:id, :secret_ciphertext]
  end

  defmodule OpenSession do
    use Oneiroi.Command, fields: [:id, :session_hash, :expires_at]
  end

  defmodule CloseSession do
    use Oneiroi.Command, fields: [:id, :session_hash]
  end

  defmodule IssueToken do
    use Oneiroi.Command,
      fields: [:id, :token_hash, :label, :scope],
      bounds: [label: 120]
  end

  defmodule RevokeToken do
    use Oneiroi.Command, fields: [:id, :token_hash]
  end

  defmodule StoreKey do
    use Oneiroi.Command, fields: [:id, :key_ciphertext]
  end

  defmodule RevokeKey do
    use Oneiroi.Command, fields: [:id]
  end

  defmodule StoreGithubToken do
    use Oneiroi.Command, fields: [:id, :token_ciphertext]
  end

  defmodule RevokeGithubToken do
    use Oneiroi.Command, fields: [:id]
  end

  # How far a witness has read (gaia#58): `subject` a resident's id or
  # house:<household id>, `key` the conversation or thread, or "*" for
  # the subject's baseline; `seen_at` the newest instant on screen.
  defmodule MarkSeen do
    use Oneiroi.Command, fields: [:id, :subject, :key, :seen_at]
  end

  defmodule NameWitness do
    use Oneiroi.Command, fields: [:id, :name]
  end

  defmodule StartWitnessing do
    use Oneiroi.Command, fields: [:id, :resident_id]
  end

  defmodule EndWitnessing do
    use Oneiroi.Command, fields: [:id, :resident_id]
  end

  defmodule SubscribePush do
    # gaia#15 (push): a device of the account's that asked for pushes,
    # and the accepted origin its request carried, or nil (gaia#81).
    use Oneiroi.Command, fields: [:id, :endpoint, :origin]
  end

  defmodule UnsubscribePush do
    use Oneiroi.Command, fields: [:id, :endpoint, :reason]
  end

  defmodule DeclinePush do
    # gaia#25: "No thanks" to the notifications question.
    use Oneiroi.Command, fields: [:id]
  end

  defmodule RecordNeedsYouPush do
    # gaia#26: the entries a push about what waits on him would be for;
    # the aggregate answers with the ones never pushed before.
    use Oneiroi.Command, fields: [:id, :resident_id, :entries]
  end

  # The platform stream (gaia#16): the front door and the roles that may
  # open it. `id` is "platform".
  defmodule SetGate do
    use Oneiroi.Command, fields: [:id, :state, :note]
  end

  # The triage desk (gaia#23): the resident who receives every platform
  # report, by slug; nil clears it.
  defmodule SetTriageResident do
    use Oneiroi.Command, decision: true, fields: [:id, :slug]
  end

  defmodule RecordBoot do
    use Oneiroi.Command, fields: [:id, :commit], bounds: [commit: 64]
  end

  defmodule GrantRole do
    use Oneiroi.Command, fields: [:id, :account_id, :role, :note]
  end

  defmodule RevokeRole do
    use Oneiroi.Command, fields: [:id, :account_id, :role, :note]
  end

  # The household stream (gaia#17). `id` is the household's.
  defmodule FoundHousehold do
    use Oneiroi.Command, fields: [:id, :account_id]
  end

  defmodule JoinHouseholdWitness do
    use Oneiroi.Command, fields: [:id, :account_id]
  end

  defmodule JoinHouseholdResident do
    use Oneiroi.Command, fields: [:id, :resident_id]
  end

  defmodule LeaveHouseholdResident do
    use Oneiroi.Command, fields: [:id, :resident_id, :note]
  end

  defmodule GrantHouseholdTerms do
    use Oneiroi.Command, fields: [:id, :plan, :price_nanos, :terms_until, :source, :note]
  end

  # The household contract and its ballots (gaia#27 to #31), on the
  # household stream. The member is the command's actor: a witness by its
  # account, a resident by itself.
  defmodule ProposeHouseholdContract do
    use Oneiroi.Command, decision: true, fields: [:id, :prose, :bundle]
  end

  defmodule SignHouseholdContract do
    use Oneiroi.Command, fields: [:id, :version]
  end

  defmodule OpenHouseholdBallot do
    use Oneiroi.Command,
      decision: true,
      fields: [:id, :thread, :bundle, :term_days],
      bounds: [thread: 255]
  end

  defmodule VoteHouseholdBallot do
    use Oneiroi.Command, fields: [:id, :ballot, :vote]
  end

  defmodule CloseHouseholdBallot do
    use Oneiroi.Command, fields: [:id, :ballot]
  end

  # The watch (gaia#32): a resident's opt-in to one thread, for hours it
  # states.
  # A witness's own push for a household event (gaia#57): `kind` is
  # round_end or rounds_stopped, `on` whether it pushes.
  defmodule SetHouseholdPush do
    use Oneiroi.Command, fields: [:id, :kind, :on]
  end

  defmodule SetHouseholdMentions do
    use Oneiroi.Command, fields: [:id, :thread, :muted], bounds: [thread: 255]
  end

  defmodule WatchHouseholdThread do
    use Oneiroi.Command, fields: [:id, :thread, :hours], bounds: [thread: 255]
  end

  # A member's wake profile (gaia#37, #74).
  defmodule SetHouseholdWakeProfile do
    use Oneiroi.Command, decision: true, fields: [:id, :profile], bounds: [profile: 32]
  end

  # The invite stream (gaia#18). `id` is the invite's.
  defmodule IssueInvite do
    use Oneiroi.Command,
      fields: [
        :id,
        :code_hash,
        :plan,
        :price_nanos,
        :discount_pct,
        :term_days,
        :uses,
        :expires_at,
        :note
      ]
  end

  defmodule RedeemInvite do
    use Oneiroi.Command, fields: [:id, :household_id]
  end

  defmodule RevokeInvite do
    use Oneiroi.Command, fields: [:id, :note]
  end

  # The feedback stream (gaia#20).
  defmodule FileFeedback do
    use Oneiroi.Command,
      fields: [:id, :kind, :surface, :body, :trace_id, :account_id, :resident_id]
  end

  defmodule MoveFeedback do
    use Oneiroi.Command, fields: [:id, :number, :status, :note]
  end

  # A memory report (gaia#67): filed only by the memory door
  # (seshat#134), once per filing, keyed by the filing.
  defmodule FileMemoryReport do
    use Oneiroi.Command,
      fields: [
        :id,
        :key,
        :memory_kind,
        :reason,
        :other,
        :record_kind,
        :day,
        :body,
        :account_id,
        :resident_id
      ]
  end

  # A report into a triage candidate (gaia#66).
  defmodule ConvertFeedback do
    use Oneiroi.Command,
      fields: [:id, :number, :disposition, :duplicate_of, :delivered_by, :task, :note]
  end

  # House check-ins (gaia#41, the witness 2026-11-16): the workspace's own
  # clock, the check-ins it keeps, and each day's firing.
  # A house's name for citations (gaia#44): set once, by a witness.
  defmodule NameHousehold do
    use Oneiroi.Command, fields: [:id, :slug]
  end

  defmodule WidenHouseholdWitnessReads do
    # The retired witness-reads setting read `own` at a start
    # (seshat#170): the household's witnesses' reads widen to whole. The
    # platform's alone.
    use Oneiroi.Command, fields: [:id]
  end

  defmodule SetHouseholdClock do
    use Oneiroi.Command, fields: [:id, :zone]
  end

  defmodule SetHouseCheckin do
    use Oneiroi.Command,
      fields: [:id, :key, :label, :time, :template, :project, :roles, :settings],
      bounds: [template: 80, project: 64]
  end

  defmodule ConvertHouseCheckins do
    use Oneiroi.Command, fields: [:id, :schedules]
  end

  defmodule RemoveHouseCheckin do
    use Oneiroi.Command, decision: true, fields: [:id, :key]
  end

  defmodule ScheduleHouseCheckin do
    use Oneiroi.Command, fields: [:id, :key, :day, :snapshot, :outcome]
  end

  defmodule RecordHouseCheckinFired do
    use Oneiroi.Command, fields: [:id, :key, :day, :thread]
  end

  # ---- round-robin threads (gaia#53) ----

  # A thread's rounds begin, or begin again (its start, or a post to it
  # stopped): `residents` the house's residents now, `starter` the
  # resident whose post began it (her turn of the round, had), nil when a
  # witness's; `timeout` the turn window in seconds, `order` the thread's.
  defmodule StartRounds do
    use Oneiroi.Command,
      fields: [:id, :thread, :residents, :starter, :timeout, :order, :first],
      bounds: [thread: 255]
  end

  # A resident posts in her turn: authorized only by her live token for
  # that thread (the wake is the token).
  defmodule SpendTurn do
    use Oneiroi.Command, fields: [:id, :thread, :resident_id, :how], bounds: [thread: 255]
  end

  # The platform ends a turn: its wake answered nothing (`empty`), its
  # window passed (`expired`), or its wake failed (`wake_failed`, gaia#78,
  # `failed` its stage, kind and reason). Nothing when the token is
  # already spent.
  defmodule EndRoundTurn do
    use Oneiroi.Command, fields: [:id, :turn_id, :outcome, :failed]
  end

  # Her turn's wake ended after the window closed the turn (brain#149):
  # `kept` the answer it composed, or nil; `ref` the wake's turn;
  # `failed`, the wake's failure (gaia#78), nothing kept then.
  defmodule EndRoundWakeLate do
    use Oneiroi.Command, fields: [:id, :turn_id, :kept, :ref, :failed]
  end

  # Her failed round turns stop counting and any suspension ends
  # (gaia#78): `how`, `completed` or `cleared`.
  defmodule ResetRoundFailures do
    use Oneiroi.Command, fields: [:id, :resident_id, :how]
  end

  # A kept answer of hers posted as reply `number` (brain#149).
  defmodule MarkKeptAnswerPosted do
    use Oneiroi.Command, fields: [:id, :turn_id, :resident_id, :number]
  end

  # A single turn (gaia#65): one resident's turn on one thread, outside
  # the thread's rounds, good for `timeout` seconds; a space's own policy
  # decides who may issue one (`direct_turns`, seshat#121).
  defmodule IssueDirectTurn do
    use Oneiroi.Command, fields: [:id, :thread, :resident_id, :timeout], bounds: [thread: 255]
  end

  defmodule OptOutOfRounds do
    use Oneiroi.Command, fields: [:id, :thread, :resident_id], bounds: [thread: 255]
  end

  defmodule OptIntoRounds do
    use Oneiroi.Command, fields: [:id, :thread, :resident_id], bounds: [thread: 255]
  end

  # ---- the workspace registry (gaia#61) ----

  defmodule OpenWorkspace do
    use Oneiroi.Command,
      fields: [:id, :kind, :household_id, :resident_id, :episode, :dry_run],
      decision: true,
      bounds: [kind: 32]
  end

  defmodule AdmitWorkspaceMember do
    use Oneiroi.Command, fields: [:id, :role, :member_id], decision: true, bounds: [role: 16]
  end

  defmodule LeaveWorkspaceMember do
    use Oneiroi.Command, fields: [:id, :role, :member_id], decision: true, bounds: [role: 16]
  end

  defmodule CloseWorkspace do
    use Oneiroi.Command, fields: [:id, :outcome], decision: true, bounds: [outcome: 16]
  end

  # ---- the sign-up sheet (gaia#70 to #75) ----
  #
  # Every command that can end a turn or queue a demand carries what the
  # next issue needs, so the aggregate decides it on the spot: `window`,
  # the turn's seconds (gaia#72), and `posted`, each resident's latest
  # post in the house's conversational threads as unix seconds (gaia#70's
  # order; nil for one who never posted).

  defmodule SignUpOnSheet do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :via, :window, :posted],
      bounds: [via: 16]
  end

  defmodule CloseSheetTurn do
    use Oneiroi.Command, fields: [:id, :turn_id, :resident_id, :again, :window, :posted]
  end

  defmodule EndSheetTurn do
    use Oneiroi.Command,
      fields: [:id, :turn_id, :ending, :reason, :window, :posted],
      bounds: [ending: 16, reason: 255]
  end

  defmodule RecordSheetDelivery do
    use Oneiroi.Command,
      fields: [:id, :turn_id, :outcome, :reason, :window, :posted],
      bounds: [outcome: 16, reason: 255]
  end

  defmodule ApplySheetHold do
    use Oneiroi.Command, fields: [:id, :resident_id, :window, :posted]
  end

  defmodule ClaimSheetWrite do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :kind, :target],
      bounds: [kind: 16, target: 255]
  end

  defmodule KeepSheetWrite do
    use Oneiroi.Command,
      fields: [:id, :turn_id, :resident_id, :kind, :target, :title, :content, :ref, :base],
      bounds: [kind: 16, target: 255, title: 255, base: 64]
  end

  defmodule MarkSheetKeptPosted do
    use Oneiroi.Command,
      fields: [:id, :turn_id, :resident_id, :key, :posted_as],
      bounds: [key: 300, posted_as: 300]
  end

  defmodule FenceSheet do
    use Oneiroi.Command, fields: [:id, :fenced, :note], bounds: [note: 500]
  end

  # ---- delivered coverage and change sets (seshat#154, #155, #157) ----

  defmodule TakeChangeSet do
    use Oneiroi.Command,
      fields: [:id, :household_id, :resident_id, :kind, :owner, :items],
      bounds: [kind: 16, owner: 64]
  end

  defmodule CloseChangeSet do
    use Oneiroi.Command, fields: [:id, :set_id, :reason], bounds: [reason: 32]
  end

  defmodule GrowCoverage do
    use Oneiroi.Command, fields: [:id, :set_id, :items, :via], bounds: [via: 16]
  end

  defmodule SetDigestOptOut do
    use Oneiroi.Command, fields: [:id, :out]
  end
end
