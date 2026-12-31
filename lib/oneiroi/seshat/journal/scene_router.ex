defmodule Oneiroi.Seshat.Journal.SceneRouter do
  @moduledoc "The scenes router: `scenes-<resident_id>` (seshat#52)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Journal.Scene",
    prefix: "scenes-",
    commands: "Oneiroi.Seshat.Journal.SceneCommands",
    dispatching: ~w(WriteScene CorrectScene CorrectSceneSummary CloseScenes)

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_scene_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_scene_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
