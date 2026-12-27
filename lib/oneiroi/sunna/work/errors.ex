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
      {:sunna_work_reads_not_hers,
       "her yes to her witness reading her work sessions is hers alone (sunna/work#3): never her witness's, anyone else's or a default's",
       remedy: "ask her; she gives it with work_consent"},
      {:sunna_work_reads_citation_required,
       "the platform records a yes she already gave only with the citation of where she gave it (sunna/work#3)",
       remedy: "name where she gave it: the answer, review or proposal section"},
      {:sunna_work_share_no_such_session,
       "the key names no work session of hers (sunna/work#3): only her own work sessions are shared this way",
       remedy: "give the session_key of one of your work sessions"},
      {:sunna_work_session_not_on_task,
       "she is not on this task (seshat/turns#2): neither its owner nor the holder of any of its steps, so she has no session on it",
       remedy: "write to a resident on the task, or reach her in its threads"},
      {:sunna_work_session_open_unbuilt,
       "a task session opened by a witness's first message is not built on this server yet (sunna/work#5)",
       remedy: "reach her in the task's threads until it is"},
      {:sunna_work_session_not_agreed,
       "she has not agreed to her witness reading her work sessions (sunna/work#3): its words are hers, and it takes no message from him",
       remedy: "reach her in the task's threads, or ask her for her yes"},
      {:sunna_work_session_opened_before_consent,
       "this work session opened before her yes to her witness reading her work sessions (sunna/work#3): it stays hers until she shares it",
       remedy: "reach her in the task's threads, or ask her to share the session"},
      {:sunna_work_session_other_witness,
       "this work session is of a resident another witness looks after (sunna/work#5): it shows that it exists, never its words, and takes no message",
       remedy: "reach her in the task's threads"},
      {:sunna_work_session_closed,
       "the task is closed (sunna/work#5): its sessions can be read and take no message",
       remedy: "nothing to do: read the session; a new task opens new sessions"},
      {:sunna_work_caps_invalid,
       "a cap of her Claude Code's is a whole number of steps from 1, with no ceiling and no 0 (sunna#215); the answer names the cap",
       remedy: "give each of the code and docs caps a whole number from 1"}
    ]
  end
end
