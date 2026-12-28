defmodule Oneiroi.Sunna.Coder do
  @moduledoc """
  Her coder (systems/sunna/coder.md): the coding role, primary and secondary, bindings to the primary's conversations, handoffs, slots and caps, and delegated runs.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Ports,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Queue
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :coder

  alias Oneiroi.Sunna.Coder.Bells
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Coder.Delegations
  alias Oneiroi.Sunna.Coder.Errors
  alias Oneiroi.Sunna.Coder.Sweeps
  alias Oneiroi.Sunna.Coder.Worker
  alias Oneiroi.Sunna.Coder.Workers

  alias Oneiroi.Sunna.Coder.Bindings

  @doc false
  # The port this subsystem provides (systems/sunna/ports.md): the queue's
  # take and hand-off bind her coder's conversation.
  def provides, do: [queue_binder: __MODULE__]

  @doc "Runs `fun` holding the hand-off slot of a step's coder binding."
  defexport(with_handoff_slot(household_id, task, act, fun),
    do: Bindings.with_handoff_slot(household_id, task, act, fun)
  )

  @doc "The binding a take of a step makes, or `:none`."
  defexport(binding_for_take(household_id, task, act, key, actor),
    do: Bindings.for_take(household_id, task, act, key, actor)
  )

  @doc "Routes a bound step to her coder's conversation."
  defexport(route_binding(resident_id, household_id, task, act, key, actor),
    do: Bindings.route(resident_id, household_id, task, act, key, actor)
  )

  @doc "The binding a hand-off of a step makes."
  defexport(binding_for_hand_off(household_id, task, act, key),
    do: Bindings.for_hand_off(household_id, task, act, key)
  )

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Coder.Reactions,
      Oneiroi.Sunna.Coder.Eligibility
    ]

  @doc false
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      # Her coder's sweep (sunna#217, #218): the old adapter renamed at boot,
      {:sunna_work, "@reboot", Oneiroi.Sunna.Coder.Worker},
      # and each minute a limited secondary whose reset came cleared.
      {:sunna_work, "* * * * *", Oneiroi.Sunna.Coder.Worker}
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.CoderWorker`, the old name of `Worker` (one release)."
  defexport(run_worker(args), do: Worker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Bells.entries/1`."
  defexport(bell_entries(resident_id), do: Bells.entries(resident_id))

  @doc "See `Bells.stages/0`."
  defexport(bell_stages(), do: Bells.stages())

  @doc "See `Bindings.attempt_id/3`."
  defexport(attempt_id(household, act, since), do: Bindings.attempt_id(household, act, since))

  @doc "See `Bindings.binding/3`."
  defexport(binding(household_id, task, act), do: Bindings.binding(household_id, task, act))

  @doc "See `Bindings.choices/1`."
  defexport(choices(resident_id), do: Bindings.choices(resident_id))

  @doc "See `Bindings.choices/3`."
  defexport(choices(resident_id, household_id, task),
    do: Bindings.choices(resident_id, household_id, task)
  )

  @doc "See `Workers.task_worker/2`."
  defexport(task_worker(household_id, task), do: Workers.task_worker(household_id, task))

  @doc "See `Workers.worker_turn/4`."
  defexport(worker_turn(household_id, task, resident_id, attrs),
    do: Workers.worker_turn(household_id, task, resident_id, attrs)
  )

  @doc "See `Workers.brief/5`."
  defexport(worker_brief(household_id, task, act, resident_id, changed),
    do: Workers.brief(household_id, task, act, resident_id, changed)
  )

  @doc "See `Bindings.coder_letter_route/2`."
  defexport(coder_letter_route(resident_id, step),
    do: Bindings.coder_letter_route(resident_id, step)
  )

  @doc "See `Bindings.pending_for/1`."
  defexport(pending_for(resident_id), do: Bindings.pending_for(resident_id))

  @doc "See `Bindings.step_of/2`."
  defexport(step_of(resident_id, session_key), do: Bindings.step_of(resident_id, session_key))

  @doc "See `Bindings.view/1`."
  defexport(view(row), do: Bindings.view(row))

  @doc "See `Bindings.wake_attempt/3`."
  defexport(wake_attempt(resident_id, key, step),
    do: Bindings.wake_attempt(resident_id, key, step)
  )

  @doc "See `Coders.notice/4`."
  defexport(coder_notice(resident_id, kind, ref, about),
    do: Coders.notice(resident_id, kind, ref, about)
  )

  @doc "See `Delegations.finish/4`."
  defexport(delegation_finish(resident_id, delegation_id, attrs, actor),
    do: Delegations.finish(resident_id, delegation_id, attrs, actor)
  )

  @doc "See `Delegations.for_step/2`."
  defexport(delegation_for_step(household_id, step), do: Delegations.for_step(household_id, step))

  @doc "See `Delegations.register/3`."
  defexport(delegation_register(resident_id, attrs, actor),
    do: Delegations.register(resident_id, attrs, actor)
  )

  @doc "See `Sweeps.recover/2`."
  defexport(sweeps_recover(id, supersede_truss_wakes),
    do: Sweeps.recover(id, supersede_truss_wakes)
  )
end
