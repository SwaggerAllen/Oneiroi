defmodule Oneiroi.Sunna.QueueRouter do
  @moduledoc "The house queue's household aggregate's router (sunna#80, #124): `queue-<household_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Sunna.Queue",
    prefix: "queue-",
    commands: "Oneiroi.Sunna.QueueCommands",
    dispatching:
      ~w(OpenProject CloseProject DefineTemplate OpenTask PauseQueue SetHouseholdRuns SetHouseholdParallel MakeBatch ArrangeBacklog ResumeQueue RestreamQueue)

  alias Oneiroi.Sunna.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:sunna_queue_dispatch_failed, :sunna_queue_router_dispatch, reason,
        command: command.__struct__
      )
end
