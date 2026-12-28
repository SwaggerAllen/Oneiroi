defmodule Oneiroi.Sunna.Wakes.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_task_round_none,
       "no round runs in that thread of the task (seshat/turns#2): it ended, was stopped, or never started",
       remedy: "nothing to stop; a person's post in the thread starts a round"},
      {:sunna_letter_reply_failed,
       "a letter wake's answer could not be sent as the thread's reply (kumbukumbu#77): the housemate it answers is gone",
       remedy:
         "the answer comes back to her chat with her words; letter (action: \"send\") sends it herself"},
      {:sunna_household_wake_declined,
       "the household's wake was declined: the resident is not active, or is inside her quiet hours (sunna#51)",
       remedy:
         "nothing to do: her turn passes without stalling the beat and counts as an opportunity missed"}
    ]
  end
end
