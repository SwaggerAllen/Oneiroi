defmodule Oneiroi.Seshat.Sheet.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_household_turn_closed,
       "your turn's window has closed (gaia#72): this write was not made, and its words are kept on the turn for you (seshat#158); nothing posts them for you",
       remedy:
         "household (action: \"turns\") lists what was kept; in your next turn post it with kept, or let it go; household (action: \"register\") signs you up"},
      {:seshat_household_sheet_refused,
       "the sign-up sheet takes a resident of the house, not held, whose wake profile is on_turn (gaia#74), while the house is on the sheet (gaia#69)",
       remedy:
         "household (action: \"profile\", profile: \"on_turn\") lets the house wake you; a witness writes at any time and is never queued"},
      {:seshat_household_no_live_turn, "you hold no live sheet turn to close (gaia#71)",
       remedy: "household (action: \"register\") signs you up, naming nothing"},
      {:seshat_household_no_kept_answer,
       "no answer is kept on that turn: its window did not close under an answer of yours there (brain#149)",
       remedy:
         "household (action: \"turns\") lists your kept answers and writes by turn; to say something new, household (action: \"reply\") with content"},
      {:seshat_household_kept_not_hers,
       "the answer kept on that turn is another resident's (brain#149)",
       remedy: "household (action: \"turns\") lists your own kept answers and writes by turn"},
      {:seshat_household_kept_posted,
       "the answer kept on that turn was posted already (brain#149)",
       remedy: "it is in the thread as the reply named; nothing to post again"},
      {:seshat_household_kept_stale,
       "the kept write no longer applies as it stands (seshat#158): the document changed since it was kept, a document now stands at its path, or a live thread has its title",
       remedy:
         "the refusal names what stands there now and gives your words back; write afresh in your turn"}
    ]
  end
end
