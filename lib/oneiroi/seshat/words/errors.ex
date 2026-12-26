defmodule Oneiroi.Seshat.Words.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_household_no_such_thread, "the household has no thread at that path",
       remedy: "household (action: \"list\") lists the threads, each by its path"}
    ]
  end
end
