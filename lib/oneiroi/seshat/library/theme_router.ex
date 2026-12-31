defmodule Oneiroi.Seshat.Library.ThemeRouter do
  @moduledoc "The theme proposals' router (seshat#56): `theme-<resident_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Library.ThemeLedger",
    prefix: "theme-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching: ~w(ProposeTheme AnswerTheme)

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_theme_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_theme_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
