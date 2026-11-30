defmodule Oneiroi.Eunomia.Router do
  @moduledoc "The regression suite's router: `regression-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Eunomia.Suite",
    prefix: "regression-",
    commands: "Oneiroi.Eunomia.Commands",
    dispatching:
      ~w(WriteTest ChangeTest StartRun RecordAnswer FinishRun FailRun GradeAnswer FavouriteAnswer)

  alias Oneiroi.Eunomia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:eunomia_dispatch_failed, :eunomia_router_dispatch, reason,
        command: command.__struct__
      )
end
