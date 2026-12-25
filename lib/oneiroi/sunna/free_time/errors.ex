defmodule Oneiroi.Sunna.FreeTime.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_free_time_failed, "free time could not be opened and was recorded as failed",
       remedy: "read the day's reason; tomorrow's free time runs again"}
    ]
  end
end
