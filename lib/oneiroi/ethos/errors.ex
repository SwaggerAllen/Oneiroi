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
      {:ethos_search_blank, "a seed search is a phrase of her words, not blank",
       remedy: "give a word or a phrase the seed holds"},
      {:ethos_intention_invalid,
       "a change intention is her words, not blank, at most 2,000 characters",
       remedy: "say what you want to change, briefly"},
      {:ethos_intention_target_absent,
       "a change intention is aimed at something that exists: an open seed, a habit, a live soul line or a position, by kind and number; that one does not resolve, and nothing was written",
       remedy: "name the target's kind (seed, habit, soul, position) and a number that exists"},
      {:ethos_intention_change_absent,
       "an intention closes as acted by naming the change that carried it out, made through the target's own control since it was recorded: the seed wilted or graduated, a habit defined or revised, a soul line written, reworded or retired, a position that replaced it; that change cannot be found",
       remedy:
         "make the change through the target's own control first and name it, or close the intention as dropped with a note"},
      {:ethos_intention_note_blank, "dropping a change intention takes a note",
       remedy: "say why it is dropped"},
      {:ethos_no_such_intention, "no change intention has that number",
       remedy: "read your intentions"},
      {:ethos_intention_closed, "that change intention was acted on or dropped already",
       remedy: "a closed intention stays as what it became; record a new one"},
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
       "the command bus failed on a character command; unless the cause is a refusal, it may have been recorded",
       remedy:
         "read before sending it again; if it repeats, an operator reads the log line carrying this error's site and cause"},
      {:ethos_recorded_late, "the command was recorded; the read copy had not caught up in time",
       remedy: "don't send it again; read it in a moment"}
    ]
  end
end
