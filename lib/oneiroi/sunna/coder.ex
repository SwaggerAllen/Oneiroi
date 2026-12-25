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
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :coder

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
  def errors, do: Oneiroi.Sunna.Coder.Errors.all()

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
  defexport(run_worker(args), do: Oneiroi.Sunna.Coder.Worker.run(args))
end
