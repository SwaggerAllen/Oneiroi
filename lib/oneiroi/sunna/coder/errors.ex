defmodule Oneiroi.Sunna.Coder.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      # Her coder (sunna#217 to #219).
      {:sunna_handoff_coder_detached,
       "her primary coder is not attached, so no conversation of it can take the step (sunna#217)",
       remedy:
         "start her primary coder on her machine, or have her witness make an attached runtime primary in Settings, then hand off again"},
      {:sunna_handoff_conversation_ambiguous,
       "several conversations of her primary coder are open and the handoff named none (sunna#219)",
       remedy: "hand off again naming one of the open conversations by its session_key"},
      {:sunna_handoff_conversation_unknown,
       "the conversation the handoff named is no open conversation of her primary coder (sunna#219)",
       remedy: "name one of the open conversations listed, or none to bind the only one open"},
      {:sunna_handoff_worker_elsewhere,
       "the task's worker is in another open conversation of her primary coder than the one the handoff named, and the task's coding steps go to it (sunna/coder#3)",
       remedy: "hand off naming the worker's conversation, or naming none"},
      {:sunna_worker_none, "the task has no worker under her coder yet (sunna/coder#3)",
       remedy:
         "hand off the task's first coding step: the conversation it binds to becomes the worker"},
      {:sunna_worker_not_hers,
       "the task's worker is under another resident's coder (sunna/coder#3)",
       remedy: "address that resident's coder, @T<n>-<her name>-coder"},
      {:sunna_worker_unavailable,
       "the task's worker is lost (its conversation ended) or released (the task closed), so no turn reaches it (sunna/coder#3)",
       remedy:
         "address her session, @T<n>-<resident>; the task's next coding step gets a new worker"},
      {:sunna_letter_step_invalid,
       "a letter to coder names the step it is about as step, <task>.<act> (\"123.8\"), so it reaches the conversation that step is bound to (kumbukumbu#169)",
       remedy: "give the step as <task>.<act>, or send the letter to a conversation by its name"},
      {:sunna_letter_no_household,
       "the resident is in no household, so no step is bound to her coder (kumbukumbu#169)",
       remedy: "address the letter to a conversation by its name"},
      {:sunna_step_not_bound,
       "the step is not bound to a live conversation of her primary coder, so no run may be registered for it (sunna#219, kumbukumbu#170)",
       remedy: "hand the step off first, or resume its bound conversation"},
      {:sunna_step_wrong_session,
       "the step is bound to another conversation than the lease's (sunna#219)",
       remedy: "delegate from the conversation the step is bound to"},
      {:sunna_no_secondary, "she has no secondary coder to delegate to (sunna#218)",
       remedy: "do the work in the primary, or have her witness assign a secondary in Settings"},
      {:sunna_secondary_limited,
       "her secondary coder is at its usage limit, so no run starts (sunna#218)",
       remedy:
         "do the step's work in the primary when fallback is on; with it off, block the step with the limit as its reason"},
      {:sunna_worktree_busy, "a run is already going in that worktree (sunna#218, dioscuri#17)",
       remedy: "give each run its own worktree, or wait for that one to end"},
      {:sunna_delegation_at_capacity,
       "her secondary coder already runs as many runs at once as her witness's cap allows (sunna#218)",
       remedy: "wait for a run to end; her witness sets the cap in Settings"},
      {:sunna_delegation_invalid,
       "a run's registration or end is missing a field it needs or names an outcome there is none of (sunna#218)",
       remedy: "send the worktree when registering, and done, failed or limited as the outcome"}
    ]
  end
end
