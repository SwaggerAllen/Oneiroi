defmodule Oneiroi.Sunna.Events.Queue do
  @moduledoc """
  The house queue's events (sunna#80): the household's on
  `queue-<household_id>`, a task's on `task-<household_id>-<number>`
  (sunna#124; before the split, every one on the household's). Nested
  shapes (layers, activities) are maps with atom keys as written; the
  log's decoder hands them back with atom keys too, and the aggregate and
  the projector read either (`Oneiroi.Sunna.Queue.Household.get/2`).
  """

  defmodule ProjectOpened do
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :name, :owner]
  end

  defmodule ProjectClosed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule TemplateDefined do
    # A template's whole definition; a later one of the same name replaces it.
    # Version 2 adds `drops` (sunna/queue#30): the template's recorded
    # drops, each `%{id, review, gated_signature, actor, note, at, ended}`,
    # carried onto every task opened from it; and `gate`, when the
    # definition is a gate act on it (sunna/queue#29), `%{change, review,
    # drop, note}`; both nil on an older event, which had neither.
    use Oneiroi.Event,
      version: 2,
      added: [:drops, :gate],
      fields: [:id, :name, :title, :layers, :drops, :gate]
  end

  # An activity plugin enabled in the household (sunna/queue#34): `key`
  # its enable unit (`influencer`), `version` the unit's, `asks` what its
  # enable asked (influencer's bound resident, xenia#26). It changes
  # nothing else.
  defmodule ActivityPluginEnabled do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :key, :version, :asks]
  end

  # An activity plugin disabled in the household (sunna/queue#34).
  defmodule ActivityPluginDisabled do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :key, :version]
  end

  defmodule TaskProjectChanged do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :task,
        :move_id,
        :old_project,
        :new_project,
        :old_path,
        :new_path,
        :lineage,
        :note,
        :revision,
        :left,
        :joined,
        :opened,
        :closed
      ]
  end

  defmodule TaskProjectMoveCompleted do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :move_id, :new_path, :note]
  end

  # A task's number given by the household (sunna#124), with the project
  # and slug it keeps unique there; the task's own stream opens it.
  defmodule TaskNumbered do
    # Version 3 reserves the occurrence before its task stream opens (sunna/checkins#20).
    # Version 2 adds `placed`: false for a task a schedule opened, which
    # has no backlog place (sunna/checkins#5); nil on version 1, read as
    # placed.
    use Oneiroi.Event,
      version: 3,
      added: [:placed, :occurrence],
      fields: [:id, :number, :project, :slug, :placed, :occurrence]
  end

  defmodule TaskOpened do
    # `layers` are arrays of activity maps, each with its id; the
    # activities before `start_layer` are imported done, carrying no
    # approval (Scarlett's third guard). Version 2 adds `source`
    # (sunna#156): the task and activity an adjacent discovery was found
    # in, `%{task, act}`, or nil, as every version 1 task was. Version 3
    # adds `template_version` (sunna#90, #205): the version of its
    # template it copied, held on its own record; nil on an older event,
    # whose version the projection read as it opened. Version 6 adds
    # activity plugins (sunna/queue#43, #27, #36): each layer's activity
    # may name its `plugin`, `key@version` (one with none resolves by
    # its type); `timing`, `%{scheduled_for, time_zone, closes_at}` as
    # plain strings, each optional, or nil; `settings`, activity id → its
    # plugin's settings frozen as it opened, or nil; and `opened_by`, nil
    # for a task a person opened, or what opened it otherwise
    # (`%{"kind" => "schedule", "schedule", "occurrence"}`). An older
    # event reads each as nil.
    use Oneiroi.Event,
      version: 6,
      added: [:source, :template_version, :checkin, :session, :timing, :settings, :opened_by],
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
        :session,
        :timing,
        :settings,
        :opened_by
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
    # Version 2 adds `nothing_to_do` (sunna/queue#35): on the platform's
    # skip of a step whose plugin found it had nothing to do, the plugin's
    # words, so a return or a reopen that would put it back is refused
    # (sunna/queue#32, #33); nil on any other skip and on an older event.
    use Oneiroi.Event,
      version: 2,
      decision: true,
      added: [:nothing_to_do],
      fields: [:id, :task, :act, :nothing_to_do]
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

  # ---- the gate act (sunna/queue#29, #30) ----

  # A review dropped from a task by the gate act: `drop` the record's id
  # (`<task>/drop<n>`); `review` the review removed, `%{id, artifact,
  # destination, action, assignee, status}`; `gated` the gated
  # activities it stood in front of, which the drop names; `layers` the
  # task's layers after, as ids (an emptied layer gone).
  defmodule GateDropped do
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :task, :drop, :review, :gated, :layers]
  end

  # A review added to a task by the gate act: `act` its id, `spec` the
  # review whole, `position` the 0-based index of the layer it makes,
  # `layers` the task's layers after, as ids; `ends` the drop it ends,
  # when it guards the activity a standing drop names, or nil.
  defmodule GateAdded do
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :task, :act, :spec, :position, :layers, :ends]
  end

  # A template's drops carried onto a task as it opens (sunna/queue#30):
  # `drops` each `%{id, from, review, gated, actor, note, at}`, `from` the
  # template's drop and `gated` the task's activities it names.
  defmodule DropsCarried do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :drops]
  end

  # A gated activity finished under a recorded drop (sunna/queue#30): the
  # pin it ran on, kept with the drop's id, the evidence of what ran.
  defmodule DropFinishRecorded do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :drop, :pin]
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
  # failing_checks, or behind_staging on a return written before
  # sunna/merge_pass#5, which folds as written; `pr` its citation; `head` the head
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
  # Version 2 adds `spin_off` (sunna/queue#11): the task waited on is
  # the waiter's own spin-off; nil on an older event, an ordinary wait.
  defmodule TaskWaitSet do
    use Oneiroi.Event,
      version: 2,
      decision: true,
      added: [:spin_off],
      fields: [:id, :task, :on, :reason, :spin_off]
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

  # A task's one priority set or cleared (sunna/queue#16): `priority` 1
  # to 5, nil for none, `previous` what it was.
  defmodule TaskPriorityChanged do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :task, :priority, :previous]
  end

  # A move that names only what moves (sunna/backlog#5), worked out
  # against the order as it landed: `entries` the arranged order after
  # it, as an arrangement's; `moves` what moved, each
  # `%{"kind", "number", "from", "to"}`; `scheduled` the tasks it
  # opened that were closed before it, a resident's own scheduling.
  defmodule BacklogMoved do
    use Oneiroi.Event, version: 1, fields: [:id, :revision, :entries, :moves, :scheduled]
  end

  # A dropped task restored (sunna/queue#19): `stood` its own waits that
  # stand, each `%{"on", "reason"}`; `cleared` those cleared, each
  # `%{"on", "why"}`; `moved` those moved to the source of a fold of
  # their task meanwhile, each `%{"on", "to", "reason"}` (sunna/queue#8);
  # `released` the tasks its drop released, which stay released;
  # `into` where it comes back, `"backlog"` or `"triage"`, a task
  # dropped from triage going back to triage, attached to nothing.
  defmodule TaskRestored do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :note, :stood, :cleared, :moved, :released, :into]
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

  # A task's worker (sunna/coder#3): her primary coder's conversation
  # holding the task's coding steps, from its first coding step bound to
  # a conversation until the task closes. `act` the coding step that
  # started it, `resident_id` the coder's resident, `session_key` and
  # `title` its conversation.
  defmodule WorkerStarted do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :resident_id, :session_key, :title]
  end

  # A later coding step bound to another conversation than the worker's,
  # its conversation having ended or being unable to be resumed
  # (sunna/coder#3's lost worker): a new worker, briefed in full.
  # `from_key` the lost worker's conversation; `replaced` how many
  # times the task's worker has been replaced, this one counted.
  defmodule WorkerReplaced do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :resident_id, :session_key, :title, :from_key, :replaced]
  end

  # The task closed (completed, dropped or archived) and its worker was
  # released (sunna/coder#3). `how` the closing: completed, dropped or
  # archived.
  defmodule WorkerReleased do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :resident_id, :session_key, :how]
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

  # ---- triage (sunna/queue#5 to #14) ----

  # A task filed by an agent, or a witness's own filing (sunna/queue#6),
  # written with its opening: `state` triage, or accepted at filing for
  # a witness's own filing meeting sunna/backlog#3; `conversation` the
  # key it came from and `surface` its kind; `filer` who filed it;
  # `attached` `%{task, act}` the open step it holds, or nil;
  # `named` what an unattached filing named and why it is not attached;
  # `batch` and `labels` its proposals; `source_waits` whether its
  # filer said its source needs it (sunna/queue#11).
  defmodule TaskFiled do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :task,
        :state,
        :conversation,
        :surface,
        :filer,
        :attached,
        :named,
        :batch,
        :labels,
        :source_waits
      ]
  end

  # A step held by a filing in triage (sunna/queue#7), on its source's
  # stream; and released, `how` the filing's decision.
  defmodule StepHeld do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :filing]
  end

  defmodule StepReleased do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :filing, :how, :note]
  end

  # An attached filing whose hold never landed reads unattached.
  defmodule FilingUnattached do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :note]
  end

  # A close recorded and waiting (sunna/queue#7, #11): `why` triage or
  # spin_off; `command` the close as submitted, `%{"type", "fields"}`,
  # taken up again when what holds it has gone; `folds` the source's
  # fold count when it was submitted.
  defmodule CloseHeld do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :act, :why, :command, :by, :folds, :note]
  end

  # A held close's end: `how` took (it took effect), returned (another
  # guard refused it then, or a fold since made it without that work),
  # thrown_back (a review's, decided as changes by the fold) or withdrawn
  # by its holder.
  defmodule HeldCloseEnded do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :how, :note]
  end

  # A task's one triage decision (sunna/queue#6): `what` accepted,
  # dropped, folded or withdrawn (its owner's own drop or archive).
  defmodule TriageDecided do
    use Oneiroi.Event,
      version: 1,
      decision: true,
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
        :source,
        :fold
      ]
  end

  # A fold's write on its source (sunna/queue#9): its outcome gains
  # `line`; the held step `act` marked a throwback; `owing` owes the
  # filing's work (sunna/queue#10); `needs` the waits that work needs.
  defmodule TaskFolded do
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :task, :filing, :act, :owing, :line, :previous, :outcome, :needs]
  end

  # Owed folded work done by its owing step's finish (sunna/queue#10).
  defmodule OwedWorkDone do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :filings, :note]
  end

  # An accepted task placed at the end of its hand batch (sunna/backlog#3),
  # on the household's stream.
  defmodule TaskPlaced do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :batch, :revision]
  end
end
