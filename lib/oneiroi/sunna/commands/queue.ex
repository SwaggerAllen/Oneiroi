defmodule Oneiroi.Sunna.Commands.Queue do
  @moduledoc """
  The house queue's commands (sunna#80, lily:design/queue-ia rev 5):
  `id` is the household's. The household's own go to `queue-<household_id>`
  (`QueueRouter`); a task's to `task-<household_id>-<task>` (`TaskRouter`,
  sunna#124), and `OpenTask` to both, numbered by the first and opened by
  the second. A task is named by its number, an activity by its id
  (`"<task>.<k>"`), a project by its slug. Membership is checked before
  dispatch (`Oneiroi.Sunna.Queue.Service`); the aggregates check the queue's own
  rules.
  """

  defmodule ChangeTaskProject do
    use Oneiroi.Command, fields: [:id, :task, :project, :move_id, :note, :context, :prepared]
  end

  defmodule CompleteTaskProjectMove do
    use Oneiroi.Command, fields: [:id, :task, :move_id, :note, :verified]
  end

  defmodule OpenProject do
    use Oneiroi.Command, fields: [:id, :slug, :name, :owner], bounds: [slug: 64, name: 120]
  end

  defmodule CloseProject do
    use Oneiroi.Command, fields: [:id, :slug], decision: true
  end

  # A template as data (§7): a name, a title, and its layers, each an
  # array of activity specs (type, role, artifact slot, destination,
  # action, optional, throwback).
  # `gate` is set by the gate act alone (sunna/queue#29): the one change
  # to the template's reviews it makes, `%{change: "add" | "drop",
  # review, drop, note}`; any other definition leaves its reviews as
  # they are. `drops`, the template's drops after (sunna/queue#30).
  defmodule DefineTemplate do
    use Oneiroi.Command,
      fields: [:id, :name, :title, :layers, :builders, :gate, :drops],
      bounds: [name: 64, title: 120]
  end

  # A task opened from layers already resolved (a template's roles made
  # members, its slots made citations): `start_layer` is where the work
  # stands, every layer before it imported as done (§6.2), `links` what
  # already exists, by citation. `task` is nil to the household, which
  # numbers it, and the number to the task's own stream (sunna#124).
  defmodule OpenTask do
    use Oneiroi.Command,
      fields: [
        :id,
        :task,
        :project,
        :slug,
        :title,
        :outcome,
        :owner,
        :index,
        :template,
        :layers,
        :start_layer,
        :links,
        :builders,
        :source,
        :template_version,
        :checkin,
        :session,
        # its template's recorded drops, carried (sunna/queue#30)
        :drops,
        :timing,
        :settings,
        :opened_by,
        :enabled,
        :filing
      ],
      bounds: [slug: 64, title: 200, template: 64]
  end

  # A delegated session's call recorded on its task (brain#225,
  # seshat#194): `key` the call's own, so a retry or a replay records it
  # once; `entry` its outcome as the boundary read it.
  defmodule RecordSessionCall do
    use Oneiroi.Command, fields: [:id, :task, :act, :key, :entry], bounds: [key: 200]
  end

  # One turn of a session's run counted against its ceiling (sunna#267):
  # `key` the run and its turn, counted once; refused at `ceiling`.
  defmodule CountSessionTurn do
    use Oneiroi.Command, fields: [:id, :task, :act, :key, :ceiling], bounds: [key: 200]
  end

  # The terminal letter written for a session's end (sunna#268): `ended`
  # the end's key, `letter` its number, `to` where it went.
  defmodule RecordSessionLetter do
    use Oneiroi.Command, fields: [:id, :task, :ended, :letter, :to], bounds: [ended: 200]
  end

  # A question asked on the step that asks it (sunna#197): `asks` the
  # asking step's id, `answerer` a member, `decision` the exact decision
  # needed, `lean` what the decision will be if it goes unanswered
  # (required), `subject` a document citation and `discussion` a thread's
  # (each optional), `supersedes` an open question beside the same step
  # it replaces (optional); `members` the household's assignees as the
  # caller read them, against which the answerer is checked.
  defmodule AddQuestion do
    use Oneiroi.Command,
      fields: [
        :id,
        :task,
        :asks,
        :answerer,
        :decision,
        :lean,
        :subject,
        :discussion,
        :supersedes,
        :members
      ],
      bounds: [asks: 32, answerer: 120, supersedes: 48]
  end

  # A question answered by its answerer alone (sunna#197): `question` its
  # citation or an old alias, `answer` the decision and the maintained
  # documents it changes, or that it changes none.
  defmodule AnswerQuestion do
    use Oneiroi.Command, fields: [:id, :task, :question, :answer], bounds: [question: 48]
  end

  # A question withdrawn by its asker, the task's owner or a witness
  # (sunna#197): `note` why, required and refused by name when missing, so
  # this is no decision command, whose missing note the middleware would
  # refuse first.
  defmodule WithdrawQuestion do
    use Oneiroi.Command, fields: [:id, :task, :question, :note], bounds: [question: 48]
  end

  # A question passed by its resident answerer to a witness (sunna#178):
  # `act` the question's citation or an old alias (sunna#197), `assignee`
  # the witness, `note` why it is his decision and what she recommends;
  # `members` the household's assignees as the caller read them, against
  # which the witness is checked. The note is the aggregate's to refuse by
  # name, so this is no decision command, whose missing note the
  # middleware would refuse first.
  defmodule RouteQuestion do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :assignee, :note, :members],
      bounds: [assignee: 120]
  end

  # A release step settled by the platform (sunna#161, brain#164): `sha`
  # the merge commit main contains.
  defmodule SettleRelease do
    use Oneiroi.Command, fields: [:id, :task, :act, :sha]
  end

  # A note-only move on a task (sunna#159): the owner's or a witness's,
  # with its note.
  defmodule NoteTask do
    use Oneiroi.Command, fields: [:id, :task], decision: true
  end

  # A pushed, uncounted notice on a witness's bell (sunna#189, #190),
  # the platform's alone.
  defmodule NoticeWitness do
    use Oneiroi.Command, fields: [:id, :task, :account, :ref, :kind, :about]
  end

  # Her own active step set listening for named arrivals (sunna#216):
  # `events` checked by the caller, `listen` a fresh id, `deadline_at`
  # within an hour to a week of `at`.
  defmodule ListenActivity do
    use Oneiroi.Command, fields: [:id, :task, :act, :listen, :events, :deadline_at]
  end

  # A listen's end by the platform (sunna#216): `cause` arrival (with
  # `letter`) or deadline (with the block's `reason`). Nothing when the
  # listen has already ended.
  defmodule EndListen do
    use Oneiroi.Command, fields: [:id, :task, :act, :listen, :cause, :letter, :reason]
  end

  # A step's run ended (sunna#225): the platform's, `run` the run. It
  # rests if one of its own questions is open; nothing otherwise.
  defmodule RestStep do
    use Oneiroi.Command, fields: [:id, :task, :act, :run]
  end

  # Something arrived for these resting steps from outside the task's
  # stream (sunna#225): a post or a line (`post`, `line`, `arrival`,
  # `answer`) or a letter to her coder citing the step (`letter`). Each
  # that rests is lifted; the rest are nothing.
  defmodule LiftRest do
    use Oneiroi.Command, fields: [:id, :task, :acts, :cause]
  end

  # A take by her primary coder from one of its conversations carries
  # that conversation's binding as the edge worked it out (sunna#219):
  # `resident_id`, `runtime`, `session_key`, `title` and the step's
  # `letters` routed there; all nil for any other take.
  defmodule TakeActivity do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :head, :resident_id, :runtime, :session_key, :title, :letters]
  end

  # `pin` is the revision acted on; `head` the artifact's head as the
  # platform resolved it at execution (Scarlett's first guard), nil when
  # the artifact has no head the platform can read. `promoted`: the house
  # copy a promotion made, set only by the promotion itself (her second
  # guard: the library's audience check runs there, never skipped here);
  # `cited`, that copy's house citation, to which the later activities on
  # the same document are repointed (sunna#133).
  defmodule FinishActivity do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :pin, :head, :result, :note, :promoted, :cited, :base]
  end

  defmodule SkipActivity do
    use Oneiroi.Command, fields: [:id, :task, :act], decision: true
  end

  # The platform's one act skipping the steps whose plugins found nothing
  # to do as their layer opened (sunna/queue#35): `skips` in order, each
  # `%{"act", "words"}`, a gated step before the review guarding it.
  defmodule SkipNothingToDo do
    use Oneiroi.Command, fields: [:id, :task, :skips, :note]
  end

  # `waits`: the house's tasks and what each waits on, as the caller read
  # them (`%{known: [n], waits: %{n => [m]}}`, sunna#124), against which a
  # block naming another task is checked for cycles.
  # A block is a stuck step with its reason; `waits_on` is carried only to
  # be refused by name (sunna#145).
  defmodule BlockActivity do
    use Oneiroi.Command, fields: [:id, :task, :act, :reason, :waits_on]
  end

  # A task set waiting on another task (sunna#144), its owner's or a
  # witness's, with a reason; `waits` the house's waits as the caller
  # read them, for the cycle check (sunna#127).
  defmodule SetTaskWait do
    # `spin_off` the wait's kind, decided by the caller from the relation
    # (the task waited on names this task as its source, sunna/queue#11);
    # `by` the permission it is set with when that is not the owner's or
    # a witness's: "filer" (the filer, as she files) or "platform" (a
    # fold moving a wait, sunna/queue#8).
    use Oneiroi.Command, fields: [:id, :task, :on, :reason, :waits, :spin_off, :by]
  end

  # A task's wait cleared: by a person (`how` "removed", with a note), or
  # by the release manager when the task waited on completes or is
  # dropped (`how` "done" or "dropped"). `heads` the task's held
  # approvals' artifact heads read now, by step (sunna/queue#7), for a
  # held close the clearing frees; a close it frees with no head read
  # (the release manager's, which reads nothing) stays held until one is
  # (`TakeHeldClose`), sent by the move that caused the clearing.
  defmodule ClearTaskWait do
    use Oneiroi.Command, fields: [:id, :task, :on, :how, :heads], decision: true
  end

  defmodule ReopenActivity do
    use Oneiroi.Command, fields: [:id, :task, :act], decision: true
  end

  # An activity moved out of its layer into a new layer of its own,
  # directly after it (sunna#131): the owner's or a witness's, with a note.
  defmodule MoveToOwnLayer do
    use Oneiroi.Command, fields: [:id, :task, :act], decision: true
  end

  # A Claude Code activity handed to it (sunna#117): by the resident whose
  # Claude Code it is, at the end of her handoff turn, or by a witness.
  # The handoff binds the step to one of her primary's conversations
  # (sunna#219): `resident_id`, `runtime`, `session_key` (nil: pending,
  # none open) and its `title`, worked out at the command's edge.
  defmodule HandOffActivity do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :resident_id, :runtime, :session_key, :title, :letters],
      decision: true
  end

  # The binding's transitions (sunna#219), each from the conversation's
  # own event: its end, its resumption, a pending binding settled.
  defmodule EndBinding do
    use Oneiroi.Command, fields: [:id, :task, :act, :session_key, :reason]
  end

  defmodule ResumeBinding do
    use Oneiroi.Command, fields: [:id, :task, :act, :session_key]
  end

  defmodule MoveBinding do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :from_key, :session_key, :title, :cause_id]
  end

  defmodule SettleBinding do
    use Oneiroi.Command, fields: [:id, :task, :act, :session_key, :title, :wake_id, :letters]
  end

  # Her primary's usage limit blocks a bound step once, idempotent on the
  # step and the turn (sunna#219): `source` names the turn.
  defmodule BlockForLimit do
    use Oneiroi.Command, fields: [:id, :task, :act, :reason, :source]
  end

  # The platform saw the pull request a review approved merged (sunna#118):
  # `sha` the head it merged at, `base` the branch it merged into
  # (sunna#161), nil when it could not be read.
  # `witness` the household's first witness, asked beside the review when
  # a task on the resolve-conflicts version merged at a head its
  # approvals did not pin (sunna#200).
  defmodule SettleMerge do
    use Oneiroi.Command, fields: [:id, :task, :act, :sha, :base, :witness]
  end

  # The platform merged a task's pull request into staging (sunna#182):
  # `sha` the head merged, `gate` the words naming what let it.
  defmodule SettleAutoMerge do
    use Oneiroi.Command, fields: [:id, :task, :act, :sha, :gate]
  end

  # Why the platform has not merged it yet (sunna#182): `kind` the check,
  # `line` its words.
  defmodule HoldAutoMerge do
    use Oneiroi.Command, fields: [:id, :task, :act, :kind, :line]
  end

  # ---- the merge pass (sunna#199 to #204), the platform's alone ----

  # A return (sunna#202): `act` the merge's review; `reason` conflict
  # or failing_checks (sunna/merge_pass#5); `head` the head read, `failed_base`
  # staging's tip, `ahead` the pull request merged ahead, when known;
  # `witness` the household's first witness, asked on the third return
  # (sunna#203).
  defmodule ReturnPr do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :reason, :head, :failed_base, :ahead, :witness]
  end

  # A refusal that is not a return (sunna#201, #204).
  defmodule HoldMergePass do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :reason, :head, :failed_base, :words]
  end

  # A head's one re-run of its failed Actions jobs (sunna#201).
  defmodule RecordRerun do
    use Oneiroi.Command, fields: [:id, :task, :act, :head, :runs]
  end

  # The reviews' approvals lapsed on a head moved by more than a clean
  # merge of staging (sunna#200).
  defmodule LapseApprovals do
    use Oneiroi.Command, fields: [:id, :task, :act, :head]
  end

  # ---- the reset buttons (sunna#205, #206), a witness's ----

  # `kind` template or documents; `layers` the template's current
  # layers resolved for the task (a template reset), `version` its
  # current version; `documents` the task's attached documents as the
  # caller read them, `%{citation, role}`; `reason` optional;
  # `template` the template a template reset is onto when the witness
  # named one, nil for the task's own (sunna#205); `bound`: unit → the
  # resident its enable binds its tasks to (xenia#26).
  defmodule ResetTask do
    use Oneiroi.Command,
      fields: [
        :id,
        :task,
        :kind,
        :template,
        :layers,
        :version,
        :documents,
        :reason,
        :builders,
        :bound,
        :house
      ]
  end

  defmodule FailActivity do
    use Oneiroi.Command, fields: [:id, :task, :act, :what]
  end

  defmodule AssignActivity do
    # `bound`: unit → the resident its enable binds its tasks to (xenia#26).
    use Oneiroi.Command, fields: [:id, :task, :act, :assignee, :note, :builders, :bound]
  end

  # `outcome` approved, changes, declined or waived (§1, §7, sunna#180);
  # `pin` the revision the reviewer saw, `head` the platform's read of it
  # now; `return_to` the activity a refusal sends the work back to;
  # `withhold` an approval that keeps the artifact where it is ("keep
  # private", §7); `waive_rest` an approval or waiver that also waives
  # the reviewer's later reviews on the task (sunna#181).
  defmodule DecideReview do
    use Oneiroi.Command,
      fields: [
        :id,
        :task,
        :act,
        :outcome,
        :pin,
        :head,
        :return_to,
        :withhold,
        :waive_rest,
        :base
      ],
      decision: true,
      bounds: [outcome: 16]
  end

  # An artifact slot a template left open (`slot:pr`) filled with its
  # citation, on every activity of the task holding it.
  # `base`, for a pull request's citation, its base branch read now (nil
  # when it cannot be read): a merge's review on the slot naming another
  # destination refuses it (sunna#161).
  # A reviewer's standing waiver set from the task itself (sunna#184):
  # every review of hers on it waived, those live now and each as it
  # becomes ready.
  defmodule StandWaiver do
    use Oneiroi.Command, fields: [:id, :task], decision: true
  end

  # A reviewer takes her waiver back (sunna#184): her standing waiver on
  # the task withdrawn, and, `act` naming a review she waived, that review
  # open again for her to decide; `act` nil withdraws the standing waiver
  # alone.
  defmodule WithdrawWaiver do
    use Oneiroi.Command, fields: [:id, :task, :act], decision: true
  end

  defmodule FillSlot do
    use Oneiroi.Command,
      fields: [:id, :task, :slot, :artifact, :base],
      bounds: [slot: 64, artifact: 300]
  end

  # A pull request attached to a review whose approval lets it merge
  # (sunna#139): `artifact` its citation, replacing whatever the review
  # named; `head` the pull request's head read now, the revision an
  # approval already given stands for.
  # `base` the pull request's base branch read now, or nil when it cannot
  # be read: a review naming a destination refuses a pull request into
  # another (sunna#161).
  defmodule AttachPr do
    use Oneiroi.Command,
      fields: [:id, :task, :act, :artifact, :head, :base],
      bounds: [artifact: 300]
  end

  # The citation migration's respelling of a task's legacy pull request
  # citations (sunna#212, seshat#150): `changes`, each
  # `%{"act", "field", "from", "to"}`, `field` artifact or result. The
  # platform's alone; a value no longer `from` is left as it is.
  defmodule RespellArtifacts do
    use Oneiroi.Command, fields: [:id, :task, :changes]
  end

  # A task's layers edited after it is open (the witness, 2026-11-22):
  # `layers` is the whole new arrangement, each entry an existing
  # activity by `id` (with any fields to change while it is pending) or a
  # new activity's spec.
  # The gate act on a task (sunna/queue#29): `change` "add" or "drop";
  # for a drop, `review` the review's id; for an add, `guards` the
  # activity it goes in front of, or `position` (1-based, the layer it
  # makes) with `spec` (its holder, name, artifact, destination and
  # action); `note` required.
  defmodule ChangeGate do
    use Oneiroi.Command,
      fields: [:id, :task, :change, :review, :guards, :position, :spec, :builders],
      decision: true
  end

  defmodule EditLayers do
    use Oneiroi.Command,
      fields: [:id, :task, :layers, :builders, :enabled, :bound],
      decision: true
  end

  # A document beside the task's activities' (sunna#91): a source, or a
  # slot's document named before an activity takes it.
  defmodule AttachDocument do
    use Oneiroi.Command,
      fields: [:id, :task, :citation, :role],
      bounds: [citation: 300, role: 64]
  end

  defmodule DetachDocument do
    use Oneiroi.Command, fields: [:id, :task, :citation], bounds: [citation: 300]
  end

  # `unstarted` a bulk drop's: refused when the task has started, by the
  # template reset's check (sunna/queue#20).
  defmodule DropTask do
    use Oneiroi.Command, fields: [:id, :task, :unstarted], decision: true
  end

  # A dropped task restored (sunna/queue#19): `house` whether the queue
  # is the house's; `waits` the service's read of each own wait's
  # target, `on => {"stands" | "cleared", words}`, or
  # `on => {"moved", source, reason}` for a target folded into
  # `source` while it was dropped (sunna/queue#8); `withdrawn` the
  # questions its drop withdrew, open as its record stood at the drop;
  # `released` the tasks its drop released.
  defmodule RestoreTask do
    use Oneiroi.Command, fields: [:id, :task, :house, :waits, :withdrawn, :released, :enabled]
  end

  defmodule ArchiveTask do
    use Oneiroi.Command, fields: [:id, :task], decision: true
  end

  defmodule PauseQueue do
    use Oneiroi.Command, fields: [:id], decision: true
  end

  defmodule ResumeQueue do
    use Oneiroi.Command, fields: [:id, :expected_revision], decision: true
  end

  # The household's M (sunna#265, #179): a witness of the household's,
  # held to its bounds, read at the edge: never below `floor`
  # (SUNNA_WORK_PARALLEL_RUNS) nor `residents` (its resident count), never
  # above `max` (SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX).
  # An activity plugin enabled by a witness (sunna/queue#34): `key` its
  # enable unit, `asks` what its enable asks, `preconditions` each
  # requirement as its plugin reads it now (`%{key, words, met}`), read
  # at the edge.
  defmodule EnablePlugin do
    use Oneiroi.Command,
      fields: [:id, :key, :asks, :preconditions],
      decision: true,
      bounds: [key: 64]
  end

  # An activity plugin disabled by a witness (sunna/queue#34): `holding`
  # the open tasks holding one of its activities, `schedules` each
  # schedule and the template it names (`%{schedule, template}`), read
  # at the edge.
  defmodule DisablePlugin do
    use Oneiroi.Command,
      fields: [:id, :key, :holding, :schedules],
      decision: true,
      bounds: [key: 64]
  end

  defmodule SetHouseholdRuns do
    use Oneiroi.Command, fields: [:id, :runs, :floor, :residents, :max], decision: true
  end

  defmodule ChangeMark do
    use Oneiroi.Command,
      fields: [:id, :task, :action, :args, :witness, :members, :previous, :merged, :pins]
  end

  defmodule MigrateBatches do
    use Oneiroi.Command, fields: [:id, :finished, :empty, :revision, :expected_revision]
  end

  defmodule ChangeBoard do
    use Oneiroi.Command,
      fields: [
        :id,
        :action,
        :data,
        :revision,
        :expected_revision,
        :owner,
        :holders,
        :witness,
        :inputs,
        :context
      ]
  end

  defmodule MakeBatch do
    use Oneiroi.Command, fields: [:id, :name], bounds: [name: 80]
  end

  defmodule SortBatch do
    use Oneiroi.Command,
      fields: [:id, :batch, :ranks, :rule_members, :archived, :before, :after, :revision]
  end

  defmodule ArrangeBacklog do
    use Oneiroi.Command, fields: [:id, :entries, :expected_revision, :revision, :rule_members]
  end

  # The household's queue moved to a stream per task (sunna#126): the
  # platform's, once.
  defmodule RestreamQueue do
    use Oneiroi.Command, fields: [:id]
  end

  # ---- triage (sunna/queue#5 to #14) ----

  # A task accepted from triage joins the end of a hand batch
  # (sunna/backlog#3), on the household's stream.
  defmodule PlaceTask do
    use Oneiroi.Command, fields: [:id, :task, :batch, :revision]
  end

  # A filing's step held (sunna/queue#7): `act` the source step on this
  # task's stream, `filing` the task filed from it.
  defmodule HoldStep do
    use Oneiroi.Command, fields: [:id, :task, :act, :filing]
  end

  # A filing's hold released (sunna/queue#7): `how` accepted, dropped,
  # folded, withdrawn or source (the filing's own unattachment); `head`
  # the held step's artifact head read now, for a held close taking
  # effect: a sha, `:none` where none is read, `{:unreadable, why}`, or
  # nil when not read, which leaves a held approval held.
  defmodule ReleaseHold do
    use Oneiroi.Command, fields: [:id, :task, :act, :filing, :how, :head, :note]
  end

  # An attached filing whose hold could not land (its step finished
  # first): it reads unattached from then (sunna/queue#7).
  defmodule UnattachFiling do
    use Oneiroi.Command, fields: [:id, :task, :note]
  end

  # A held close withdrawn by the step's holder (sunna/queue#7).
  defmodule WithdrawHeldClose do
    use Oneiroi.Command, fields: [:id, :task, :act], decision: true
  end

  # A held close taken up again when what held it has gone, the platform's
  # (sunna/queue#7, #11): `head` the held step's artifact head read now,
  # as `ReleaseHold`'s. Sent where a release or a clearing freed a held
  # approval with no head read, and at every boot.
  defmodule TakeHeldClose do
    use Oneiroi.Command, fields: [:id, :task, :act, :head]
  end

  # A triage decision on a task in triage (sunna/queue#6): `what`
  # accepted, dropped or folded; `conversation` the deciding
  # conversation's key and `surface` its kind; `batch`, `labels` and
  # `template` what an accept landed with; `source_waits` whether its
  # source waits on it after an accept; `fold` what a fold wrote on its
  # source.
  # The release's one sort of a task triage now covers (sunna/queue#14):
  # `into` triage (an unstarted task in no batch) or accepted (started,
  # or in a batch), `why` its words; a task already sorted is left.
  defmodule SortTask do
    use Oneiroi.Command, fields: [:id, :task, :into, :why], bounds: [into: 16]
  end

  defmodule DecideTriage do
    use Oneiroi.Command,
      fields: [
        :id,
        :task,
        :what,
        :conversation,
        :surface,
        :batch,
        :labels,
        :template,
        :source_waits,
        :fold
      ],
      decision: true,
      bounds: [what: 16]
  end

  # A fold's write on its source (sunna/queue#9): `filing` the task
  # folded, `act` the step it held, `owing` the work step that owes it,
  # `line` the outcome's new line, `read` the outcome as the decider
  # read it, `waits` the filing's open waits that become the source's
  # (`[%{on, reason}]`), `waits_in` the house's waits for the loop
  # check.
  defmodule FoldIn do
    use Oneiroi.Command,
      fields: [:id, :task, :filing, :act, :owing, :line, :read, :waits, :waits_in],
      decision: true
  end
end
