defmodule Oneiroi.Janus.Commands.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_command_refused,
       "the command was refused before the succession read it: a decision's note, an actor or an instant was missing, or a name was too long",
       remedy:
         "send it again with what is named; nothing was recorded, and the same call is refused the same way"},
      {:janus_dispatch_failed,
       "the command bus failed on a succession command; unless the cause is a refusal, it may have been recorded",
       remedy: "read the succession before sending it again; a repeat is a fault to report"},
      {:janus_recorded_late, "the command was recorded; the read copy had not caught up in time",
       remedy: "don't send it again; read it in a moment"}
    ]
  end
end
