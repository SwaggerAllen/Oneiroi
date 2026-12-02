defmodule Oneiroi.Gaia.RoundsRouter do
  @moduledoc "A household's round-robin threads (gaia#53): `rounds-<household id>`, every thread's rounds and tokens."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Rounds",
    prefix: "rounds-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching:
      ~w(StartRounds SpendTurn EndRoundTurn EndRoundWakeLate MarkKeptAnswerPosted OptOutOfRounds OptIntoRounds)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_rounds_failed, :gaia_rounds_router_dispatch, reason,
        command: command.__struct__
      )
end
