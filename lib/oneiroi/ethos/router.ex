defmodule Oneiroi.Ethos.Router do
  @moduledoc "The character aggregate's router: `ethos-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Ethos.Character",
    prefix: "ethos-",
    commands: "Oneiroi.Ethos.Commands",
    dispatching:
      ~w(PlantSeed WiltSeed GraduateSeed CiteSeed DefineHabit ChangeHabit AffirmHabit CiteHabit CiteSoulLine TakeBaseline MakeCommitment KeepCommitment ReleaseCommitment RecordIntention ActIntention DropIntention)

  alias Oneiroi.Ethos.Error

  # A habit's name past its bound, when it is the middleware's only
  # refusal, is the name refused with the length sent (ethos#20).
  defp failed({:refused, [:name_too_long]}, command),
    do:
      Error.new(:ethos_name_invalid, :ethos_router_name_too_long,
        named: "the name given is #{String.length(command.name)} characters"
      )

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:ethos_dispatch_failed, :ethos_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:ethos_recorded_late, :ethos_router_late, :consistency_timeout,
        command: command.__struct__
      )
end
