defmodule Oneiroi.Seshat.Workspace.HouseFilesRouter do
  @moduledoc "A house's or a succession workspace's files as events: `house-files-<space_kind>-<space_id>` (seshat#162, #163)."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.HouseFiles",
    prefix: "house-files-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching: ~w(RecordHouseCommit ImportHouse RefoldHouseUnits RemoveHouseSpace),
    # The writer and a page refetching on its notice read the rows the
    # commit made: the dispatch waits on the eventual projection by name
    # (apsu#41), before `Files.commit/4` announces. The removal's caller
    # reads the rows next too. The import waits on nothing: a whole
    # house folded would hold its dispatch past the timeout, and its job
    # retries a dispatch that failed after its events landed (the second
    # import refused is the import done).
    awaiting: [
      {"RecordHouseCommit", ["seshat_house_model"]},
      {"RemoveHouseSpace", ["seshat_house_model"]}
    ]

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_house_files_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_house_files_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
