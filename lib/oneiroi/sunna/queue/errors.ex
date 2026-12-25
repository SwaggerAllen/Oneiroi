defmodule Oneiroi.Sunna.Queue.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      # Delegated sessions (sunna#264 to #268, agathos-daimon#75).
      {:sunna_session_switched_off,
       "delegated sessions are switched off in her agreement with her witness (agathos-daimon#75)",
       remedy: "a version both agree that turns delegated sessions on brings them back"},
      {:sunna_session_reserved,
       "a task opens in the sessions project, or from the delegated-session template, only by a delegated session's fire (sunna#264)",
       remedy:
         "fire a session with session (action: \"fire\"), or open the task in another project"},
      {:sunna_session_refused,
       "a delegated session's fire, or a move on one, was refused by the check it names (sunna#264, #267)",
       remedy: "change what the refusal names and try again"},
      {:sunna_session_out_of_turns, "the session reached its total turn ceiling (sunna#267)",
       remedy: "nothing to do: the platform blocks the step, out of turns; a reopen runs it again"},
      {:sunna_work_household_runs_invalid,
       "a household's M is a whole number of runs, or null to clear it (sunna#179)",
       remedy: "give a whole number, or null"},
      {:sunna_work_household_runs_above_max,
       "a household's M above the platform's bound on it (SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX, sunna#179)",
       remedy: "give a number at or below the bound this answer names"},
      {:sunna_work_household_runs_below_default,
       "a household's M below the platform's default runs at once (SUNNA_WORK_PARALLEL_RUNS, sunna#179)",
       remedy: "give a number at or above the default this answer names, or null to clear M"},
      {:sunna_work_household_runs_below_residents,
       "a household's M below its resident count, so one of them could not run at all (sunna#179)",
       remedy:
         "give a number at or above the resident count this answer names, or null to clear M"},
      {:sunna_work_household_runs_witness_only,
       "only a witness of the household sets its M (sunna#179)",
       remedy: "ask a witness of the household"},
      {:sunna_queue_not_a_member, "only the household's members keep its queue",
       remedy: "ask a member of the household"},
      {:sunna_queue_lock_busy, "the household queue lock was still busy after bounded retries",
       remedy: "Try the move again when the other queue move finishes."},
      {:sunna_queue_sort_invalid, "the batch cannot be sorted",
       remedy: "Check the named input or wait."},
      {:sunna_queue_no_such_project, "no open project has that slug",
       remedy: "read the projects, or open one"},
      {:sunna_queue_project_exists, "a project already has that slug",
       remedy: "pick another slug, or put the task in that project"},
      {:sunna_queue_task_exists, "the project already has a task with that slug",
       remedy: "pick another slug"},
      {:sunna_queue_no_such_template, "no template has that name",
       remedy: "read the templates, or give the layers yourself"},
      {:sunna_queue_no_such_task,
       "no open task has that number (a complete or dropped one takes no more moves)",
       remedy: "read the queue"},
      {:sunna_queue_step_cancelled,
       "a reset removed that step from the task (sunna#205, #206): a taken step was cancelled by the document reset, and the task was rebuilt with new steps",
       remedy:
         "read the task: its steps now carry new ids, and the reset in its history lists what it removed; work the rebuilt step instead"},
      {:sunna_queue_reset_started,
       "the template reset is only for a task that has not started (sunna#205): it has an approval, an answer, a filled slot, a finished activity, a taken step or an open question",
       remedy:
         "reset its documents first, which rebuilds it as not started, or leave it on its version"},
      {:sunna_queue_reset_no_template,
       "the template reset rebuilds a task from its template's current version, and this task was opened from no template (sunna#205)",
       remedy: "name a template of the house's to reset it onto, or edit its layers instead"},
      {:sunna_queue_merge_pass_refused,
       "a merge-pass move is the platform's alone, on a task on doc-to-pr's resolve-conflicts version whose merge's review has not settled (sunna#199, #202)",
       remedy: "nothing to do: the merge pass makes these moves itself"},
      {:sunna_queue_no_such_activity, "that task has no activity with that id",
       remedy: "read the task: its activities are numbered <task>.<k>"},
      {:sunna_queue_not_ready,
       "the activity is not where the move needs it: it is waiting on an earlier layer, already finished, or not blocked or failed",
       remedy: "read the task: a layer opens when every activity before it is done or skipped"},
      {:sunna_queue_not_yours,
       "the move is not yours: an activity is worked by its assignee, the task's owner or a witness, a review decided by its assignee alone, a task dropped by its owner or a witness",
       remedy: "ask its assignee or owner, or have it assigned to you"},
      {:sunna_queue_throwback_order,
       "a review sends work back to an activity in an earlier layer: the activity its throwback names cannot sit in the review's layer or after it",
       remedy:
         "keep the activity a review sends back to in a layer before the review, or change the review's throwback"},
      {:sunna_queue_review_required,
       "a gated activity runs only behind its approved review, and a review standing in front of a gated activity still to run is never skipped",
       remedy: "approve the review, or skip the gated activity first"},
      {:sunna_queue_review_decides,
       "a review is finished by its decision, never by a plain finish",
       remedy: "decide it: approved, changes or declined"},
      {:sunna_queue_not_a_review, "only a review takes a decision", remedy: "finish it instead"},
      {:sunna_queue_slot_open,
       "the review's artifact is still a template's open slot: there is nothing to read yet",
       remedy: "fill the slot with the artifact's citation first"},
      {:sunna_queue_pr_required,
       "a merge's review is of a pull request, and what it names is not one: approved, it would wait on a merge the platform can never see (sunna#140)",
       remedy:
         "attach the PR first: the activity's Attach the PR, or the attach_pr move, with github/<owner>/<repo>:pr/<n>, the pull request's address or github:pr/<n>"},
      {:sunna_queue_not_a_merge_review,
       "a pull request is attached only to a review whose approval lets a merge (sunna#139)",
       remedy: "attach it to the task's merge review, or attach it to the task as a document"},
      {:sunna_queue_promote_by_promotion,
       "a promotion to the house is finished by promoting (Scarlett's second guard): the library checks its audience then, whatever the review approved",
       remedy:
         "promote it with household (action: \"promote\") naming the task and activity; the activity finishes when the copy is made"},
      {:sunna_queue_archived, "the task is archived already", remedy: "nothing to do"},
      {:sunna_queue_promote_unresolved,
       "a promote-to-house names the document it shares by a word, and no document attached to its task answers to that word",
       remedy:
         "attach the document to the task with that word as its role (queue (action: \"task_document\")), or give the activity the document's citation"},
      {:sunna_queue_not_attached, "that document is not attached to the task",
       remedy:
         "detach a document by the citation the task's documents show (queue (action: \"task\") reads them)"},
      {:sunna_queue_edit_refused,
       "an edit keeps what has started: every activity done, skipped, active, blocked or failed stays where it is, unchanged; the layers before the open one stay as they are; only pending activities are changed, moved or removed, and new ones go in the open layer or after it",
       remedy: "leave started work in place and change only what has not begun"},
      {:sunna_queue_own_layer_refused,
       "an activity moves to a layer of its own only on an open task, while it is not done, shares its layer with another, and nothing in a later layer has finished or been decided (sunna#131)",
       remedy:
         "reopen finished work first; a layer with one activity is its own already; work after it that has finished is sent back by a review's refusal"},
      {:sunna_queue_pin_required, "an approval names the revision approved, its pin",
       remedy: "approve the artifact at the commit you read"},
      {:sunna_queue_pin_mismatch,
       "a gated activity is done on the revision its review approved (Scarlett's first guard), named by its pin",
       remedy: "act on the approved revision, or have the new one reviewed"},
      {:sunna_queue_changed_while_read,
       "the artifact changed while it was being reviewed: the pin you read is no longer its head",
       remedy: "read it again at its head and decide on that"},
      {:sunna_queue_return_required,
       "changes requested or declined send the work back: name the activity to return to, an earlier one of the same task (the template's default when it has one)",
       remedy: "give return_to, the id of the activity that should take the work back"},
      {:sunna_queue_listen_not_hers,
       "only the step's holder, a resident acting herself, sets it listening (sunna#216): never her Claude Code, a witness or the task's owner for her",
       remedy:
         "the resident who holds the step listens from her own run; a Claude Code's step waits on her by a letter or a question"},
      {:sunna_queue_listen_not_active,
       "a step listens only while it is active (sunna#216): taken and hers, not ready, blocked, failed, finished or already listening",
       remedy:
         "take it first, or reopen it; a step already listening ends its listen with its own next move"},
      {:sunna_queue_listen_event,
       "a listen names one or more events, each research, oracle, external or reply with its number (sunna#216); a digest cannot be listened for",
       remedy:
         "name them as research 12, oracle 3, external 4 or reply 57; a digest's answers come to your task session or your chat as they land"},
      {:sunna_queue_listen_deadline, "a listen's deadline is an hour to a week away (sunna#216)",
       remedy: "name hours from 1 to 168, or none for the house's default"},
      {:sunna_queue_activity_wait_retired,
       "a block no longer waits on a task (sunna#145): a task waits on whole tasks, set on the task itself (sunna#144)",
       remedy:
         "block with a reason alone, or set the task waiting on the other task (queue (action: \"task_wait\"); on the task page, Waits on)"},
      {:sunna_queue_question_open,
       "a step's close waits for its own open questions (sunna#197): its finish, skip, promote and every review decision on it, and a layer edit removing it, wait while one is open; its work goes on, on the lean",
       remedy:
         "wait for the answerer's answer (queue (action: \"answer\")), or have the asker, the task's owner or a witness withdraw it (queue (action: \"question_withdraw\")) or supersede it (queue (action: \"question\") with supersedes); a block or a fail stays allowed"},
      {:sunna_queue_release_by_platform,
       "a release step is done by the platform alone, once main contains the commit that merged its pull request into staging (sunna#161)",
       remedy:
         "release staging into main with a merge commit; or skip the release step with a note"},
      {:sunna_queue_pr_base,
       "a pull request goes into the branch its merge's review names as its destination (sunna#161)",
       remedy:
         "open the pull request into that branch (or change its base), or have the review name the branch it goes into"},
      {:sunna_queue_source_absent,
       "an adjacent task's source is an activity of a task in this house (sunna#156)",
       remedy:
         "name the task and the activity it was found in, as queue (action: \"task\") reads them"},
      {:sunna_queue_wait_refused,
       "a task waits on other tasks that exist, never on itself, and never closing a loop of waits at any length (sunna#144)",
       remedy: "name a different task, or leave the task unwaiting"},
      {:sunna_queue_not_waiting, "the task does not wait on that task",
       remedy: "read the task: its head names what it waits on"}
    ]
  end
end
