defmodule Oneiroi.Sunna.Commands.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_work_invalid,
       "the work line's command was malformed: a field missing or over its bound",
       remedy: "say each in words, within its bound"},
      {:sunna_queue_command_refused,
       "the house queue's command was refused before the queue read it: a decision's note, an actor or an instant was missing, or a name was too long",
       remedy:
         "send it again with what is named; nothing was recorded, and the same call is refused the same way"},
      {:sunna_queue_dispatch_failed, "the house queue's command was not recorded",
       remedy: "try again; a repeat is a fault to report"},
      {:sunna_dispatch_failed, "the schedule's command was not recorded on its stream",
       remedy: "try again; a repeat is a fault to report"}
    ]
  end
end
