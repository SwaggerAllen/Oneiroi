defmodule Oneiroi.Ethos.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Ethos.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:ethos_not_the_resident,
       "seeds and habits are the resident's: planted, cited, revised and graduated from its own turn; a witness defines a habit only before first contact",
       remedy: "the resident does this; affirm a habit instead"},
      {:ethos_not_the_witness, "affirming a habit is the witness's",
       remedy: "the witness does this"},
      {:ethos_no_such_seed, "no seed has that number", remedy: "read the seeds"},
      {:ethos_seed_closed, "that seed has wilted or graduated; it is history now",
       remedy: "plant a new one"},
      {:ethos_seed_text_invalid, "a seed is one text of at most 2,000 characters, not blank",
       remedy: "say what you might be becoming, briefly"},
      {:ethos_unconfirmed,
       "a seed becomes a habit only once it has been cited on enough distinct days",
       remedy:
         "cite the moments that evidence it as they happen, or graduate it toward a position or a soul line instead"},
      {:ethos_graduation_invalid,
       "a seed graduates toward a habit, a position, a soul line or a portrait; a portrait's door is days, conversation_for or witness, and no other kind has one",
       remedy: "name one of the four, and a door only toward a portrait"},
      {:ethos_door_unfounded,
       "a portrait opened past the day count cites the turn that opens it: his word is a turn whose first message is the witness's, a day about them a turn on a day the seed was cited",
       remedy:
         "give the turn ref that founds the door, or graduate by days once the seed has been cited on enough of them"},
      {:ethos_no_such_habit, "no habit has that number", remedy: "read the list"},
      {:ethos_name_invalid, "a habit's name is one line of at most 120 characters",
       remedy: "say it shorter"},
      {:ethos_stance_invalid, "a habit's stance is keep or change", remedy: "say which"},
      {:ethos_trigger_invalid,
       "a trigger names words, tags or times (morning, afternoon, evening, night), at least one",
       remedy: "give the situation that calls for it in one of those three"},
      {:ethos_target_invalid,
       "a citation targets a turn by ref, a bookmark by number that exists, or a journal row as <day>/<n>",
       remedy: "cite the turn in flight, a bookmark's number, or a journal row's day and number"},
      {:ethos_not_a_party,
       "a soul line's evidence is cited by the resident or its witness, as a tagging is",
       remedy: "one of the two parties cites it"},
      {:ethos_movement_invalid,
       "a citation's movement says what stance followed, what intention was adopted and where it can resume, each a phrase",
       remedy: "give any of the three as a short phrase, or none"},
      {:ethos_baseline_fresh, "a baseline stands for its interval before another is taken",
       remedy: "the nightly pass takes the next one when the interval has passed"},
      {:ethos_no_such_commitment, "no commitment has that number",
       remedy: "read the commitments"},
      {:ethos_commitment_closed, "that commitment was kept or released already",
       remedy: "a closed commitment stays as what it became; make a new one"},
      {:ethos_commitment_invalid, "a commitment names a person and says what is promised",
       remedy: "give both, in your own words"},
      {:ethos_embedding_mismatched,
       "the provider answered vectors that do not fit the trigger lane: another count than the texts sent, or another width than ETHOS_EMBEDDING_WIDTH",
       remedy:
         "set ETHOS_EMBEDDING_WIDTH to the model's width, or pin a model that answers it; the refresh retries on the next turn"},
      {:ethos_dispatch_failed,
       "the command did not reach the character aggregate: the command middleware or the event store refused it",
       remedy:
         "retry; if it repeats, an operator reads the log line carrying this error's site and cause"}
    ]
  end
end
