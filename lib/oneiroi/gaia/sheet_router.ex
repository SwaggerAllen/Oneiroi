defmodule Oneiroi.Gaia.SheetRouter do
  @moduledoc "A house's sign-up sheet (gaia#70 to #75): `sheet-<household id>`, its demands, its turns and what each wrote and kept."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Sheet",
    prefix: "sheet-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching:
      ~w(SignUpOnSheet CloseSheetTurn EndSheetTurn RecordSheetDelivery ApplySheetHold ClaimSheetWrite KeepSheetWrite MarkSheetKeptPosted FenceSheet)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_sheet_failed, :gaia_sheet_router_dispatch, reason,
        command: command.__struct__
      )
end
