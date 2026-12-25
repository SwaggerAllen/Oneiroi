defmodule Oneiroi.Sunna.Wake.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_no_such_resident, "the schedule woke a resident the registry does not hold",
       remedy: "the tick reads the registry first; one that vanished between is a bug to report"},
      {:sunna_wake_failed, "the wake port failed to wake the brain for a check-in or free time",
       remedy: "the next due wake tries again; a repeat is the brain's to look at"}
    ]
  end
end
