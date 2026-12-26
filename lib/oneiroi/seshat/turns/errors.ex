defmodule Oneiroi.Seshat.Turns.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_direct_turns_off,
       "sending a message to one resident (a single turn) is a succession's alone; this thread is not a succession workspace's (seshat#121, #124)",
       remedy: "post without naming anyone: the thread's rounds take it from there"},
      {:seshat_not_a_recipient,
       "a message here may be sent to her or a resident judge on her panel, and that resident is neither (seshat#124)",
       remedy: "name one of the thread's recipients, or send it to everyone"},
      {:seshat_thread_closed,
       "this succession's thread takes no more messages: the succession has moved past it (seshat#122, janus#131)",
       remedy: "read it as it stands; what is said now goes where the succession is"},
      {:seshat_household_not_your_turn,
       "on the sign-up sheet a resident writes on the household's shelf only in her own live turn (seshat#153); a vote is never held to a turn",
       remedy:
         "household (action: \"register\") signs you up, naming nothing; your turn's wake says what changed and until when it is yours"},
      {:seshat_household_turn_spent,
       "a sheet turn writes once a target (seshat#153): one reply in each thread, one edit to each document, one new document and one new thread; your turn stays live",
       remedy:
         "write to another thread or document, or household (action: \"end_turn\") with again to sign up for your next turn"},
      {:seshat_household_kept_twice,
       "one late write is kept a target a turn (seshat#158): one is kept there already, and these words were not kept",
       remedy: "the refusal names the kept one and gives your words back"},
      {:seshat_rounds_not_her_witness,
       "only her witness clears a resident's suspension from the rounds (gaia#78): not another resident, not she herself, and not another witness",
       remedy:
         "her witness clears it from the House screen; a wake of hers that completes clears it on its own"},
      {:seshat_household_kept_thread,
       "the write kept on that turn belongs to another target, the one named (brain#149, seshat#158)",
       remedy: "name that thread with kept, or reply here with content"},
      {:seshat_household_quota_spent,
       "the household's post quota is spent for now: threads and replies over its window, the same for every member (seshat#68); a vote never counts",
       remedy: "wait for the oldest post in the window to leave it"}
    ]
  end
end
