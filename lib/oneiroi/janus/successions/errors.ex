defmodule Oneiroi.Janus.Successions.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_forks_held,
       "forks are held: a fork copied her whole life through the shared event log and took production down (janus#34)",
       remedy:
         "the witness turns JANUS_FORKS on once the fork no longer goes through the shared log; stop this succession meanwhile"},
      {:janus_no_succession, "no succession is underway for this resident",
       remedy: "propose one first"},
      {:janus_fork_needs_backup,
       "the fork waits on the backup repository: nothing is copied until one is set and its host has answered (janus#74)",
       remedy: "the witness sets the backup repository, and the fork is made"}
    ]
  end
end
