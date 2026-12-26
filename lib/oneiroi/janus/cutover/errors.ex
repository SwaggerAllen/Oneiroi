defmodule Oneiroi.Janus.Cutover.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_no_backup,
       "no backup repository is set, or its token does not open, so her former self cannot be kept and nothing is replaced",
       remedy:
         "the witness sets the backup repository, then runs the cutover again from the Outcome page"}
    ]
  end
end
