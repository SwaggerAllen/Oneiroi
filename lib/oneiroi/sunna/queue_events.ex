defmodule Oneiroi.Sunna.Events.Queue do
  @moduledoc """
  The house queue's events (sunna#80): the household's on
  `queue-<household_id>`, a task's on `task-<household_id>-<number>`
  (sunna#124; before the split, every one on the household's). Nested
  shapes (layers, activities) are maps with atom keys as written; the
  log's decoder hands them back with atom keys too, and the aggregate and
  the projector read either (`Oneiroi.Sunna.Queue.get/2`).
  """

  defmodule ProjectOpened do
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :name, :owner]
  end

  defmodule ProjectClosed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule TemplateDefined do
    # A template's whole definition; a later one of the same name replaces it.
    use Oneiroi.Event, version: 1, fields: [:id, :name, :title, :layers]
  end

  # A task's number given by the household (sunna#124), with the project
  # and slug it keeps unique there; the task's own stream opens it.
  defmodule TaskNumbered do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :project, :slug]
  end

  defmodule TaskOpened do
    # `layers` are arrays of activity maps, each with its id; the
    # activities before `start_layer` are imported done, carrying no
    # approval (Scarlett's third guard). Version 2 adds `source`
    # (sunna#156): the task and activity an adjacent discovery was found
    # in, `%{task, act}`, or nil, as every version 1 task was. Version 3
    # adds `template_version` (sunna#90, #205): the version of its
    # template it copied, held on its own record; nil on an older event,
    # whose version the projection read as it opened.
    use Oneiroi.Event,
      version: 5,
      added: [:source, :template_version, :checkin, :session],
      fields: [
        :id,
        :number,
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
        :source,
        :template_version,
        :checkin,
        :session
      ]
  end

  # A delegated session's call as the tool boundary recorded it
  # (brain#225, seshat#194): keyed by the call, its `entry` the outcome
  # (`changed`, `noop`, `letter`, `refused`) with its tool and target.
  defmodule SessionCallRecorded do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :key, :entry]
  end

  # A turn of a session's run counted against its ceiling (sunna#267).
  defmodule SessionTurnCounted do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :key, :count]
  end

  # A session's terminal transition (sunna#268), written in the command
  # that made it: its step done, failed or blocked, or its task closed
  # with the step not already ended. `how` the transition, `note` the
  # move's words.
  defmodule SessionEnded do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :how, :note]
  end

  # The terminal letter written for one end (sunna#268): `ended` the
  # end's event id, `letter` its number, `to` where it went.
  defmodule SessionLettered do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :ended, :letter, :to]
  end

  defmodule ActivityTaken do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :assignee]
  end

  defmodule ActivityDone do
    # Version 2 adds `base` (sunna#204): for a resolve-conflicts step,
    # the base branch's tip read as it finished, the new base of the
    # resolution's range-diff; nil otherwise and on an older event.
    use Oneiroi.Event,
      version: 2,
      added: [:base],
      fields: [:id, :task, :act, :pin, :result, :note, :base]
  end

  defmodule ActivitySkipped do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act]
  end

  defmodule ActivityBlocked do
    # Version 2 adds `source` (sunna#219): for a block her primary coder's
    # usage limit made, `%{"kind" => "limit", "session_key", "turn_ref",
    # "runtime", "reset"}`, the turn the task page names; nil for every
    # other block and on an older event.
    use Oneiroi.Event,
      version: 2,
      added: [:source],
      fields: [:id, :task, :act, :reason, :waits_on, :source]
  end

  defmodule ActivityReopened do
    # Back to pending from blocked or failed: by a person's move, or
    # (`released`) because the task it waited on is complete.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act, :released]
  end

  defmodule ActivityHandedOff do
    # A resident's Claude Code activity handed to it (sunna#117): by her,
    # with what she wrote it, or by a witness; her Claude Code works it
    # from here.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act]
  end

  defmodule MergeAwaited do
    # A pull request's review approved with no merge step after it
    # (sunna#118): the review stays open, approved at `pin`, until the
    # pull request merges.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :pin]
  end

  defmodule MergeSettled do
    # The pull request merged at the head its review approved (sunna#118):
    # the review is done.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :sha]
  end

  # A review waived by its assignee (sunna#180): done, approving nothing,
  # no revision pinned. `by` the assignee who waived it; `from` the
  # activity whose decision set the standing waiver it came under
  # (sunna#181), nil for her own waiver; `awaiting` true for a merge's
  # review that waits on its merge (sunna#118) rather than being done.
  defmodule ReviewWaived do
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :task, :act, :by, :from, :awaiting]
  end

  # A standing waiver (sunna#181): `by` waives every later review assigned
  # to her on the task, from the decision on `act`; `act` nil when she set
  # it from the task itself (sunna#184).
  defmodule WaiverStood do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act, :by]
  end

  # A standing waiver withdrawn by its reviewer (sunna#184): `by` no longer
  # waives her later reviews on the task. `act` the review whose unwaive
  # withdrew it, nil when withdrawn from the task.
  defmodule WaiverWithdrawn do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act, :by]
  end

  # The platform merged the task's pull request into staging (sunna#182,
  # brain#169): `pr` its citation, `sha` the head merged, `gate` the
  # words naming what let it. The merge's review is settled by it, done.
  defmodule MergedByPlatform do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :pr, :sha, :gate]
  end

  # Why the platform has not merged the task's pull request into staging
  # yet (sunna#182): `kind` the check that holds it, `line` its words,
  # recorded only when the line changes.
  defmodule AutoMergeHeld do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :kind, :line]
  end

  # A question asked as an activity beside its step (sunna#157), from
  # before sunna#197: `act` the question activity's id, `asks` the asking
  # step, `answerer` the member who answers it, `decision` the exact
  # decision needed, `owner` the task's owner when the answerer is someone
  # else (nil otherwise). No longer recorded; an old one folds as the
  # question `<asks>/q<n>` on its asking step, `act` its permanent alias,
  # its lean not recorded (sunna#197), and still takes its number from
  # the task's activities, so that id is never given again.
  defmodule QuestionAdded do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :asks, :answerer, :decision, :owner, :name]
  end

  # A question asked (sunna#197): its own object on its asking step
  # (`asks`), cited `question` (`<asks>/q<n>`, `n` per asking step, never
  # reused). `asker` the member who asked (her Claude Code as itself),
  # `answerer` the member who answers it, `decision` the exact decision
  # needed, `lean` what the decision will be if it goes unanswered,
  # `subject` a document citation at its pin and `discussion` a thread's
  # citation (each nil when none), `owner` the task's owner when the
  # answerer is someone else (nil otherwise), `supersedes` the open
  # question beside the same step it replaces (nil when none).
  defmodule QuestionAsked do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :task,
        :question,
        :n,
        :asks,
        :asker,
        :answerer,
        :owner,
        :decision,
        :lean,
        :subject,
        :discussion,
        :supersedes
      ]
  end

  # A question answered: carried back to the asking step (`asks`) and its
  # holder. Since sunna#197 (version 2) by its answerer's own move,
  # `question` its citation and `act` nil; a version 1 event (sunna#157)
  # was a question activity's finish, `act` its id, now its alias.
  defmodule QuestionAnswered do
    use Oneiroi.Event,
      version: 2,
      added: [:question],
      fields: [:id, :task, :act, :asks, :answer, :question]
  end

  # A question withdrawn (sunna#197): `question` its citation, `by` who
  # withdrew it (its asker, the task's owner or a witness, as an
  # assignee; `platform` when its task was dropped or archived), `note`
  # why, which says the lean stands as the decision.
  defmodule QuestionWithdrawn do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :question, :by]
  end

  # A question passed by its resident answerer to a witness of the house
  # (sunna#178): `from` the resident who held it, `to` the witness who
  # answers it now, `note` why it is his decision and what she
  # recommends. Since sunna#197 (version 2) `question` is its citation and
  # `act` nil; a version 1 event named the question activity, `act`, now
  # its alias.
  defmodule QuestionRouted do
    use Oneiroi.Event,
      version: 2,
      decision: true,
      added: [:question],
      fields: [:id, :task, :act, :from, :to, :question]
  end

  # A release step whose layer has opened (sunna#161): active, waiting on
  # main to contain the commit that merged its pull request into staging.
  defmodule ReleaseAwaited do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act]
  end

  # The platform read main containing that commit (brain#164): `sha`, the
  # merge commit main contains. The release step is done.
  defmodule ReleaseSettled do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :sha]
  end

  # A note-only move (sunna#159): the owner's or a witness's decision with
  # its note, written to the task's history, changing no layer and never
  # marking the task forked.
  defmodule TaskNoted do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task]
  end

  defmodule ActivityFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :what]
  end

  defmodule ActivityAssigned do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :assignee, :note]
  end

  defmodule ReviewDecided do
    # `returned`: the activities a refusal sent back to pending, the
    # return target first; `skipped`: the gated activities an approval
    # that withholds skips. Version 2 adds `base` (sunna#200, #204): for
    # an approval of a pull request, the tip of the branch it goes into as
    # read at the decision, the base it was approved on; nil otherwise and
    # on an older event.
    use Oneiroi.Event,
      version: 2,
      decision: true,
      added: [:base],
      fields: [
        :id,
        :task,
        :act,
        :outcome,
        :pin,
        :return_to,
        :withhold,
        :returned,
        :skipped,
        :base
      ]
  end

  defmodule ApprovalLapsed do
    # The artifact moved past the approved pin before its gated activity
    # ran (Scarlett's first guard, §5): the review opens again on the new
    # head, its approval kept in history.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :gated, :approved_pin, :head]
  end

  defmodule SlotFilled do
    # `acts`: the activities whose artifact was `slot:<slot>`.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :slot, :artifact, :acts]
  end

  defmodule PrAttached do
    # A pull request attached to a merge's review (sunna#139): `to` its
    # citation, `from` what the review named before; `acts` the review
    # and the unfinished activities that named the same with it; `pin`,
    # for a review approved and waiting on its merge, the pull request's
    # head as read when it was attached, the revision its merge settles
    # at (nil otherwise).
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :from, :to, :acts, :pin]
  end

  defmodule ArtifactsRespelled do
    # A task's legacy pull request citations respelled to their full form
    # by the citation migration (sunna#212, seshat#150): `changes`, each
    # `%{"act", "field", "from", "to"}`.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :changes]
  end

  defmodule DocumentAttached do
    # A document attached to a task (sunna#91): its citation and its role,
    # a slot name or `source`.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :citation, :role]
  end

  defmodule DocumentDetached do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :citation]
  end

  defmodule LayersEdited do
    # The task's layers after the edit, each activity whole with its id
    # (new ones numbered on from the task's last); `removed`, the pending
    # activities taken out.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :layers, :removed]
  end

  defmodule ActivityLayerMoved do
    # An activity moved out of its layer into a new one of its own,
    # inserted directly after it (sunna#131): `layers`, the task's layers
    # after the move, as ids; `from`, the layer it left, 0-based.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act, :from, :layers]
  end

  defmodule ActivitiesReturned do
    # Later work sent back to waiting because an earlier activity reopened
    # or moved (sunna#131, #132): `acts`, those taken, blocked or failed,
    # each pending again, its runs starting over (sunna#135); `by`, the activity whose move
    # returned them.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :acts, :by]
  end

  defmodule ArtifactRepointed do
    # A promotion finished (sunna#133): the later activities that worked on
    # the document it shared (`from`, the promote's artifact) now work on
    # the house copy (`to`, its house citation); `act` the promote. Or a
    # draft finished (sunna#209, `why` "redraft"; nil is a promotion): the
    # later activities pinned to an earlier revision of its document now
    # name the revision it finished at, or the document unpinned.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :from, :to, :acts, :why]
  end

  defmodule WitnessNoticed do
    # A wake for a witness on a task (sunna#189, #190; brain#174): a person's
    # post in the task's threads, or a platform line that concerns him,
    # while he can act on the task now. A pushed notice on his bell, never
    # counted. `account` is the witness's; `ref` names the post or line,
    # once a witness; `kind` is `post` or `platform`; `about` what it
    # names (`thread`, `reply`, `poster`, `line`).
    use Oneiroi.Event, version: 1, fields: [:id, :task, :account, :ref, :kind, :about]
  end

  # ---- the merge pass (sunna#199 to #204) ----

  # A pull request returned by the merge pass (sunna#202), or by the
  # witness's answer to an escalation (sunna#203): `reason` conflict,
  # failing_checks or behind_staging; `pr` its citation; `head` the head
  # that lost approval and `approved_base` the base it was approved on;
  # `failed_base` staging's tip it failed against; `ahead` the pull
  # request that merged ahead of it, when known. `reopened` the
  # resolve-conflicts step opened again (nil when it escalated);
  # `returned` the reviews sent back to waiting, `cleared` those whose
  # approvals or waivers it cleared (none for behind_staging, whose
  # approvals stand for the carry, sunna#200); `bounces` the count after
  # it; `escalated` true when it escalated instead (sunna#203), with
  # `question` the citation of the witness's question beside
  # resolve-conflicts (sunna#197).
  defmodule PrReturned do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :task,
        :act,
        :pr,
        :reason,
        :head,
        :approved_base,
        :failed_base,
        :ahead,
        :reopened,
        :returned,
        :cleared,
        :bounces,
        :escalated,
        :question,
        :words
      ]
  end

  # A refusal that is not a return (sunna#201, #204), recorded when its
  # reason or head changes: `reason` head_mismatch, checks_not_green,
  # blocked, mergeability_pending or mergeability_unresolved; `act` the
  # merge's review.
  defmodule MergePassHeld do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :task,
        :act,
        :pr,
        :reason,
        :head,
        :approved_head,
        :approved_base,
        :failed_base,
        :words
      ]
  end

  # A head's one re-run of its failed Actions jobs (sunna#201): a queue
  # fact, so its allowance is spent whatever the pass remembers. `runs`
  # the workflow runs re-run; empty when none was an Actions run, which
  # spends the allowance with nothing re-run.
  defmodule ChecksRerun do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :pr, :head, :runs, :words]
  end

  # The pull request's head moved by something other than a clean merge
  # of staging (sunna#200): the approvals of the old head no longer count
  # and the reviews open again on the new head. `acts` the reviews; `pin`
  # the head approved, `head` the new one.
  defmodule ApprovalsLapsed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :pr, :acts, :pin, :head, :words]
  end

  # ---- the reset buttons (sunna#205, #206) ----

  # A taken step cancelled by a document reset (sunna#206): `holder`
  # told, every later move on it refused naming the reset.
  defmodule StepCancelled do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :holder, :reason]
  end

  # A task reset by a witness (sunna#205, #206): `kind` template or
  # documents; `record` its live record at the click (each activity),
  # `slots` each filled slot's citation; `version_before` and
  # `version_after` its template's; `layers` the rebuilt layers, each
  # activity whole with its new id; `removed` every old id; `detached`,
  # `cancelled` and `closed` what it detached, cancelled and withdrew
  # (each open question, by the platform: sunna#197); `reason` the witness's typed reason, or nil.
  defmodule TaskReset do
    # `template` the template the task is on after the reset. Version 2
    # adds `retemplated` and `template_before` (sunna#205): whether a
    # template reset put the task on a template the witness named in
    # place of its own, and its template before, nil for a task opened
    # from no template. An older event reads both as nil: no reset could
    # change a task's template then.
    use Oneiroi.Event,
      version: 2,
      added: [:retemplated, :template_before],
      fields: [
        :id,
        :task,
        :kind,
        :template,
        :retemplated,
        :template_before,
        :record,
        :slots,
        :version_before,
        :version_after,
        :layers,
        :removed,
        :detached,
        :cancelled,
        :closed,
        :reason
      ]
  end

  defmodule TaskCompleted do
    use Oneiroi.Event, version: 1, fields: [:id, :task]
  end

  defmodule TaskDropped do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task]
  end

  # A task made by mistake, put out of sight (sunna#120): off the
  # backlog, what finished and the task lists; read still by its number.
  defmodule TaskArchived do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task]
  end

  # A task set waiting on another task's completion (sunna#144), by its
  # owner or a witness, with the reason; and the wait cleared: `how`
  # "done", "dropped" or "release" (sunna#208) when the release manager
  # clears it for the task waited on, "removed" by a person.
  defmodule TaskWaitSet do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :on, :reason]
  end

  defmodule TaskWaitCleared do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :on, :how]
  end

  defmodule CutOver do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :commit]
  end

  defmodule CutBack do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  # The house queue's one switch (sunna#94): it runs unless paused, for
  # every resident at once.
  defmodule QueuePaused do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule QueueResumed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule HouseholdRunsSet do
    # The household's M (sunna#265, #179): the most work runs live at once
    # across its residents, set by a witness of the household, with a note,
    # and the ceiling on each resident's N while set; nil clears it, which
    # is no household limit beyond each resident's N.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :runs]
  end

  # The fields of an open mark, or a close with no question. Concerns
  # carry by/at/concern, a referral by/recommendation/outcome/note and
  # held settlements act/pr/sha/base/witness/release/auto/gate.
  defmodule MarkChanged do
    use Oneiroi.Event,
      instants: [:marked_at],
      version: 1,
      fields: [
        :id,
        :task,
        :question,
        :marker,
        :marked_at,
        :concerns,
        :merges,
        :referral,
        :what,
        :note,
        :previous,
        :outcome,
        :answerer,
        :proposer
      ]
  end

  defmodule OutcomeChanged do
    use Oneiroi.Event,
      instants: [:marked_at],
      version: 1,
      decision: true,
      fields: [
        :id,
        :task,
        :class,
        :previous,
        :outcome,
        :activities,
        :questions,
        :documents,
        :pins,
        :marked_at,
        :question,
        :marker,
        :answerer,
        :concerns,
        :referral,
        :proposer,
        :cancelled,
        :closed
      ]
  end

  defmodule LabelDefined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :revision, :name, :meaning]
  end

  defmodule LabelRetired do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :revision, :name]
  end

  defmodule TaskLabelsChanged do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :task, :add, :remove]
  end

  defmodule BatchCreated do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :number, :name, :position, :open]
  end

  defmodule BatchRenamed do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :number, :name]
  end

  defmodule BatchRuleSaved do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :number, :rule]
  end

  defmodule BatchOpened do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :number]
  end

  defmodule BatchClosed do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :number]
  end

  defmodule BatchDeleted do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :revision, :number]
  end

  defmodule BatchOrderMigrated do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :empty]
  end

  defmodule BatchMade do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :name]
  end

  # The backlog as a witness arranged it (sunna#264): its entries in
  # priority order, each a batch (`batch`, its `tasks` in order) or a task
  # in no batch (`task`), and whether it is `open`.
  defmodule BatchSorted do
    use Oneiroi.Event, version: 1, fields: [:id, :batch, :before, :after, :revision]
  end

  defmodule BacklogArranged do
    use Oneiroi.Event, version: 1, fields: [:id, :entries, :revision]
  end

  # The household's queue moved to a stream per task (sunna#126): the
  # tasks whose events before the split are copied to their own streams.
  defmodule ActivityListening do
    # Her own active step set listening (sunna#216): `listen` the listen's
    # id, `resident` her id, `events` what it waits for (each
    # `%{"kind", "number"}`, a reply's with its thread's `root` and the
    # `watermark`, the highest letter number in her store as it began; an
    # external's with the outstanding fetch's `asked_at`), `deadline_at`
    # when it blocks if nothing has come.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :listen, :resident, :events, :deadline_at],
      instants: [:deadline_at]
  end

  defmodule ListenEnded do
    # A listen's one end (sunna#216): `cause` arrival, deadline, move or
    # close; `letter` the arriving letter's number, on an arrival. The
    # step is active again; a deadline's block follows as its own event.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :listen, :resident, :cause, :letter]
  end

  # A step handed to her coder bound to one of her primary's
  # conversations (sunna#219): its session key, the runtime and the
  # conversation's title then; `session_key` nil for a pending binding,
  # handed off with no conversation open, settled when the conversation
  # the daemon starts answers its wake. `letters`: the step's letters
  # routed to the key then, the handoff's among them, whose reading the
  # step's words follow.
  defmodule StepBound do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :resident_id, :runtime, :session_key, :title, :letters]
  end

  # A pending binding settled on the conversation whose first turn
  # answered the wake (sunna#219).
  defmodule BindingSettled do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :session_key, :title, :wake_id, :letters]
  end

  # The bound conversation ended (sunna#219): the step is neither moved,
  # blocked nor failed, and reads `bound conversation ended`.
  defmodule BindingEnded do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :session_key, :reason]
  end

  # The same session resumed after its end (sunna#219): live again.
  defmodule BindingResumed do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :session_key]
  end

  # A recorded slot-taking moved a live handoff to its new holder.
  defmodule BindingMoved do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :from_key, :session_key, :title, :cause_id]
  end

  # Her primary's usage limit could not block this step (its task closed
  # meanwhile, or the step no longer live; sunna#219): recorded on the
  # settlement, the step left as it is.
  defmodule LimitBlockRefused do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :turn_ref, :reason]
  end

  # A step whose run ended with one of its own questions open rests
  # (sunna#225): no line offers or wakes it again until those questions
  # close or something else arrives for it. `questions` the citations
  # open as it rests; `run` the run whose end it was (a work run's id, or
  # her coder's turn as `<session key>/<turn ref>`).
  defmodule StepRested do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :questions, :run]
  end

  # A step's rest lifted (sunna#225): `cause` what arrived, `questions
  # closed`, `move` (a move on the step), `post`, `line`, `letter`,
  # `arrival` or `answer`.
  defmodule RestLifted do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :cause]
  end

  # Once on the household's stream, nothing that does not know it can
  # write there again.
  defmodule QueueRestreamed do
    use Oneiroi.Event, version: 1, fields: [:id, :tasks]
  end
end

defmodule Oneiroi.Sunna.Events.Restream do
  @moduledoc """
  The house queue's move to a stream per task (sunna#126): each event a
  task had on the household's stream before the split, copied to the
  task's own stream as a `Copied`, the original whole inside it (its
  type, its version and its data as the log holds it) with where it was
  (`source`, the household's stream, and `position`, its place there).
  The task's aggregate folds the original out of it; nothing else reads
  it, so no projection, notice or handler acts twice on one move. The
  original stays where it was, as written.
  """

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonDecoder
  alias Oneiroi.Event.Types

  defmodule Copied do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :type, :version, :data, :source, :position]
  end

  @doc """
  A copy of an event (`Copied`), and the event it copied as the log
  hands it back: its struct, decoded as the store decodes it (its actor
  and instants restored) and upcast to today's version.
  """
  @spec copy(struct(), non_neg_integer()) :: struct()
  def copy(%{__struct__: module} = event, position) do
    %Copied{
      actor: Oneiroi.Actor.platform(),
      at: event.at,
      id: event.id,
      task: Map.get(event, :task) || Map.get(event, :number),
      type: Types.wire(module),
      version: module.__version__(),
      data: event |> Jason.encode!() |> Jason.decode!(),
      source: "queue-" <> event.id,
      position: position
    }
  end

  @spec original(struct()) :: struct()
  def original(%Copied{type: type, data: data}) do
    module = Types.module("Elixir." <> type)
    fields = Map.new(data, fn {k, v} -> {key(k), v} end)

    module
    |> struct(fields)
    |> JsonDecoder.decode()
    |> Upcaster.upcast(%{})
  end

  defp key(k) when is_atom(k), do: k
  defp key(k) when is_binary(k), do: String.to_existing_atom(k)
end

defmodule Oneiroi.Sunna.CoderAlias do
  @moduledoc """
  The coder's old spelling (sunna#217): `claude-code:<id>` named a
  resident's coding agent before the role stopped naming a runtime, and
  every stored queue event reads it as `coder:<id>`, so history replays
  with its meaning unchanged. An upcaster, not a version: the shape is the
  same and only a value changes.

  `upcast/1` walks an event's values (nested layers, activities, roles and
  the like) and rewrites each string that is exactly the old spelling
  with a UUID; nothing else is touched.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Sunna.Error

  @old ~r/\Aclaude-code:([0-9a-fA-F-]{36})\z/

  @doc "The value with every old coder spelling rewritten; a struct keeps its type."
  @spec upcast(term()) :: term()
  def upcast(%{__struct__: module} = struct) when module not in [DateTime, NaiveDateTime, Date] do
    struct
    |> Map.from_struct()
    |> upcast()
    |> then(&struct(module, &1))
  end

  def upcast(%{__struct__: _} = other), do: other
  def upcast(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, upcast(v)} end)
  def upcast(list) when is_list(list), do: Enum.map(list, &upcast/1)

  def upcast(string) when is_binary(string) do
    case Regex.run(@old, string) do
      [_, id] -> "coder:" <> id
      nil -> string
    end
  end

  def upcast(other), do: other

  @doc """
  A write's fields at the edge (the queue's routes and tools): in the
  window, `{:ok, upcast, deprecated?}`; after its last day, a write
  naming the old spelling is refused, naming the new one.
  """
  @spec at_edge(term()) :: {:ok, term(), boolean()} | {:error, term()}
  def at_edge(fields) do
    upcast = upcast(fields)

    cond do
      upcast == fields ->
        {:ok, fields, false}

      Date.compare(
        DateTime.to_date(Clock.now()),
        Config.fetch!(:sunna, :claude_code_alias_until)
      ) != :gt ->
        {:ok, upcast, true}

      true ->
        {:error,
         Error.new(
           :sunna_claude_code_alias_retired,
           :sunna_coder_alias_retired,
           until: Date.to_iso8601(Config.fetch!(:sunna, :claude_code_alias_until))
         )}
    end
  end

  @doc "The line a write in the window is answered with beside its result."
  @spec deprecation_line() :: String.t()
  def deprecation_line,
    do:
      "claude-code:<id> is read as coder:<id> until #{Date.to_iso8601(Config.fetch!(:sunna, :claude_code_alias_until))}; name her coder coder:<id> (sunna#217)"

  @doc "The queue's events, every one of which may carry a coder in its values."
  @spec events() :: [module()]
  def events do
    alias Oneiroi.Sunna.Events.Queue, as: E

    [
      E.ProjectOpened,
      E.ProjectClosed,
      E.TemplateDefined,
      E.TaskNumbered,
      E.TaskOpened,
      E.ActivityTaken,
      E.ActivityDone,
      E.ActivitySkipped,
      E.ActivityBlocked,
      E.ActivityReopened,
      E.ActivityHandedOff,
      E.MergeAwaited,
      E.MergeSettled,
      E.ReviewWaived,
      E.WaiverStood,
      E.WaiverWithdrawn,
      E.MergedByPlatform,
      E.AutoMergeHeld,
      E.QuestionAdded,
      E.QuestionAsked,
      E.QuestionAnswered,
      E.QuestionWithdrawn,
      E.QuestionRouted,
      E.ReleaseAwaited,
      E.ReleaseSettled,
      E.TaskNoted,
      E.ActivityFailed,
      E.ActivityAssigned,
      E.ReviewDecided,
      E.ApprovalLapsed,
      E.SlotFilled,
      E.PrAttached,
      E.DocumentAttached,
      E.DocumentDetached,
      E.LayersEdited,
      E.ActivityLayerMoved,
      E.ActivitiesReturned,
      E.ArtifactRepointed,
      E.WitnessNoticed,
      E.PrReturned,
      E.MergePassHeld,
      E.ChecksRerun,
      E.ApprovalsLapsed,
      E.StepCancelled,
      E.TaskReset,
      E.TaskCompleted,
      E.TaskDropped,
      E.TaskArchived,
      E.TaskWaitSet,
      E.TaskWaitCleared,
      E.CutOver,
      E.CutBack,
      E.QueuePaused,
      E.QueueResumed,
      E.HouseholdRunsSet,
      E.BatchMade,
      E.BacklogArranged,
      E.BatchSorted,
      E.ActivityListening,
      E.ListenEnded,
      E.StepBound,
      E.BindingSettled,
      E.BindingEnded,
      E.BindingResumed,
      E.BindingMoved,
      E.LimitBlockRefused,
      E.QueueRestreamed
    ]
  end
end

for module <- Oneiroi.Sunna.CoderAlias.events() do
  defimpl Commanded.Event.Upcaster, for: module do
    def upcast(event, _metadata), do: Oneiroi.Sunna.CoderAlias.upcast(event)
  end
end
