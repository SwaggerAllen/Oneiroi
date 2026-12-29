defmodule Oneiroi.Sunna.Commands do
  @moduledoc "Every command and the routers that dispatch them (systems/sunna/commands.md): the schedule and work line's commands, the queue's under `Commands.Queue`."
  # oneiroi:allow unwrapped_export command structs the subsystems build and match; routers and Errors stay inside
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error
    ],
    exports: {:all, except: [ScheduleRouter, WorkRouter, QueueRouter, TaskRouter, Errors]}

  use Oneiroi.Subsystem, system: :sunna, slug: :commands

  alias Oneiroi.Sunna.Commands.Errors
  alias Oneiroi.Sunna.Commands.QueueRouter
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Commands.TaskRouter
  alias Oneiroi.Sunna.Commands.WorkRouter

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `QueueRouter.dispatch_sited/1`."
  defexport(queue_dispatch(command), do: QueueRouter.dispatch_sited(command))

  @doc "See `ScheduleRouter.dispatch/1`."
  defexport(schedule_dispatch(command), do: ScheduleRouter.dispatch(command))

  @doc "See `ScheduleRouter.dispatch/2`."
  defexport(schedule_dispatch(command, opts), do: ScheduleRouter.dispatch(command, opts))

  @doc "See `ScheduleRouter.dispatch_sited/1`."
  defexport(schedule_dispatch_sited(command), do: ScheduleRouter.dispatch_sited(command))

  @doc "See `TaskRouter.dispatch_sited/1`."
  defexport(task_dispatch(command), do: TaskRouter.dispatch_sited(command))

  @doc "See `TaskRouter.refusal/1`: a task's move refused or not, writing nothing."
  defexport(task_refusal(command), do: TaskRouter.refusal(command))

  @doc "See `WorkRouter.dispatch_sited/1`."
  defexport(work_dispatch(command), do: WorkRouter.dispatch_sited(command))
end
