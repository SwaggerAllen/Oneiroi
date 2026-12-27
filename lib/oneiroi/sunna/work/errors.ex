defmodule Oneiroi.Sunna.Work.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_session_end_not_yet,
       "a session's end is not on its task's row yet, so its terminal letter waits (sunna#268)",
       remedy:
         "nothing to do: the letter is tried again once the queue's projection writes the end"},
      {:sunna_work_not_a_party,
       "only the witness gives the work runs back, skips the free-time wait or sets how many runs her line runs at once",
       remedy: "ask the witness"},
      {:sunna_work_not_paused,
       "no paused work run of hers has that conversation (sunna#165): a stop reaches a running turn, or a paused run",
       remedy: "read her line's runs; a running turn is stopped in its conversation"},
      {:sunna_work_run_ended,
       "the work run a step's hold names is no longer live (sunna#163, #165): its step has nothing to carry",
       remedy: "nothing to do: a later run of the activity is a new run id"},
      {:sunna_work_session_open,
       "she already has a work session open for this task (sunna#188): one session a task, from her first step on it until it closes",
       remedy: "nothing to do: the run goes in the session already open, named in the refusal"},
      {:sunna_task_turn_kind,
       "a task session's conversation turn is a round's or a mention's (sunna/work#3)",
       remedy: "send kind round or mention"},
      {:sunna_task_turn_target,
       "a task session's turn names the household, the task by number and the resident whose turn it is",
       remedy: "send household_id, task and resident_id"},
      {:sunna_task_turn_round, "a round's turn names the round it belongs to (seshat/turns#2)",
       remedy: "send the round's round_id"},
      {:sunna_task_turn_no_task, "there is no such task in the household's queue",
       remedy: "name a task the queue holds"},
      {:sunna_task_turn_task_closed,
       "the task is closed: its sessions can be read and take no new turn (sunna/work#5)",
       remedy: "nothing to do: write in the task's thread, or reopen the task"},
      {:sunna_task_turn_not_on_task,
       "she is not on the task: neither its owner nor any step's holder, her coder's counting as hers (sunna/work#3)",
       remedy: "reach her by her chat, or put a step of the task in her hands"},
      {:sunna_work_claim_activity_live,
       "a run of hers already holds this activity (sunna#163): an activity has one live run",
       remedy: "nothing to do: the check goes on to the next activity in the one order"},
      {:sunna_work_claim_task_live,
       "a run of hers already holds a step of this task (sunna#163): a task, its queue and number, has one live run",
       remedy: "nothing to do: the check passes the task over and goes on to the next"},
      {:sunna_work_claim_runs_full,
       "her line already runs as many activities at once as her N allows, under the ceiling in force (sunna#162, #179)",
       remedy: "nothing to do: the next check claims once one of her runs ends"},
      {:sunna_work_claim_household_full,
       "her household already has its M runs live across its residents, M being its witness's (sunna#162, #179)",
       remedy: "nothing to do: the check rests and claims at a later check once a place is free"},
      {:sunna_work_claim_day_spent,
       "the day's runs are spent (sunna#33, #163): they are counted at each claim",
       remedy: "the count starts over on her next day, or her witness gives the runs back"},
      {:sunna_work_parallel_above_ceiling,
       "an N above the platform's default runs at once (SUNNA_WORK_PARALLEL_RUNS, sunna#162), her household's witness having set no M (sunna#179)",
       remedy:
         "set N at or below the default this answer names, or ask the household's witness to set its M"},
      {:sunna_work_parallel_above_household,
       "an N above her household's M, the most runs live at once across its residents, which its witness set (sunna#162, #179)",
       remedy: "set N at or below the household's M this answer names, or raise M first"},
      {:sunna_work_caps_invalid,
       "a cap of her Claude Code's is a whole number of steps from 1, with no ceiling and no 0 (sunna#215); the answer names the cap",
       remedy: "give each of the code and docs caps a whole number from 1"}
    ]
  end
end
