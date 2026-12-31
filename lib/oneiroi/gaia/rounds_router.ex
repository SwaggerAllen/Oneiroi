defmodule Oneiroi.Gaia.RoundsRouter do
  @moduledoc "A space's round-robin threads (gaia#53, #64): `rounds-<space id>`, a household's or a succession workspace's, every thread's rounds and tokens."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Rounds",
    prefix: "rounds-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching:
      ~w(StartRounds SpendTurn EndRoundTurn EndRoundWakeLate MarkKeptAnswerPosted IssueDirectTurn OptOutOfRounds OptIntoRounds ResetRoundFailures)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_rounds_failed, :gaia_rounds_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_rounds_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
