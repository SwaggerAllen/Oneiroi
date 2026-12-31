defmodule Oneiroi.Gaia.CoverageRouter do
  @moduledoc "A resident's coverage of her house on the sign-up sheet (seshat#154, #155, #157): `coverage-<household id>-<resident id>`, her change sets and what was delivered to her."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Coverage",
    prefix: "coverage-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching: ~w(TakeChangeSet CloseChangeSet GrowCoverage SetDigestOptOut)

  alias Oneiroi.Gaia.Error

  defp failed(reason, command),
    do:
      Error.caught(:gaia_coverage_failed, :gaia_coverage_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_coverage_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
