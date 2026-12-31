defmodule Oneiroi.Seshat.Library.PiecesRouter do
  @moduledoc "The pieces aggregate's router (seshat#42): `pieces-<resident_id>`, a piece's review and draft."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Library.Pieces",
    prefix: "pieces-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching: ~w(ReviewPiece DraftPiece FailPieceDraft)

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_pieces_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_pieces_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
