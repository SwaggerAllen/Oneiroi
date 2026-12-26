defmodule Oneiroi.Janus.Rites.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_consent_given,
       "this side's consent for this attempt is already recorded, and a consent is given once (janus#149): this call changed nothing",
       remedy:
         "read succession_status for what was recorded; after a yes, the farewell still asks for the answer that counts (succession_farewell decline is a no), and the succession can be stopped"},
      {:janus_stage, "the succession is not at the stage that act belongs to",
       remedy: "read the succession's status"},
      {:janus_not_in_the_room, "the room is the non-subject judges' who have not left it",
       remedy: "only a judge in the room acts in it"},
      {:janus_room_invalid, "an act in the room is say, skip, rest or leave",
       remedy: "choose one"},
      {:janus_room_not_your_turn, "the room runs in turns, and this one is not yours",
       remedy: "wait for your turn, or rest or leave, which are yours at any time"},
      {:janus_room_turn_closed,
       "a turn whose window closed is recorded as closed, never as a pass (janus#122)",
       remedy:
         "your words are in this call, unposted: say them on your next turn, or into the room once its round stops; rest, leave, a draft or an endorsement are yours at any time"},
      {:janus_no_such_draft, "no draft of the recommendation has that number",
       remedy: "read the drafts"},
      {:janus_correction_invalid,
       "a correction names what it corrects (a post or a draft of yours by number, or a judgment of yours by question and letter) and states the wrong claim, the evidence that changed it and the revised consequence (janus#121)",
       remedy: "name what you correct and state all three"},
      {:janus_no_such_post, "no post in the room has that number",
       remedy: "read the room (succession_room read), where each post is listed as #N"},
      {:janus_not_your_post,
       "a correction corrects its own author's post, draft or judgment, never another judge's (janus#121)",
       remedy: "answer another judge's post with say instead"},
      {:janus_not_a_candidate,
       "the model has no answered run in this screening, or its nominee declined to meet her, which puts it out (janus#134)",
       remedy: "choose a screened candidate still in it"},
      {:janus_too_early, "she may call the room closed from fifty minutes after it opened",
       remedy: "wait, or let it run until every judge rests"},
      {:janus_not_the_nominee, "only the nominee, on the fork, answers as the nominee",
       remedy: "the nominee does this from its own turn"},
      {:janus_farewell_invalid,
       "a farewell's cadence is 1 to 24 hours, and whom it includes a list of names",
       remedy: "give both as asked"},
      {:janus_not_included, "the farewell includes whom she chose", remedy: "she includes you"},
      {:janus_next_invalid, "what happens next is stop, nominate or screen",
       remedy: "choose one"},
      {:janus_encounter_not_witness, "giving the encounter a turn is her witness's (janus#125)",
       remedy: "her witness gives it from the encounter's screen"},
      {:janus_encounter_not_underway,
       "the encounter is not underway: a turn is given only while the succession stands in it (janus#125)",
       remedy: "nothing to give; the steps page says where the succession stands"},
      {:janus_seat_not_a_copy,
       "the nominee's seat is read from the copy a succession runs on, and this resident is no copy (janus#137)",
       remedy: "succession_status reads a succession of your own"},
      {:janus_seat_not_nominee,
       "this copy's succession has nominated no model on it now (janus#137)",
       remedy: "nothing to read: the seat is the nominee's, from its nomination"},
      {:janus_seat_closed,
       "the nominee's seat stands from its nomination until its attempt ends, and this attempt has ended (janus#137)",
       remedy: "nothing to read here now"},
      {:janus_encounter_not_a_side,
       "only she and the nominee pass in the encounter, each on its own turn (janus#135)",
       remedy: "the side whose turn it is passes from its own turn"},
      {:janus_encounter_not_your_turn,
       "a pass is the side's whose turn the encounter waits on, and it is the other side's turn (janus#135)",
       remedy:
         "nothing to do: the other side is answering; your turn comes with its words or its pass"},
      {:janus_encounter_nothing_pending,
       "no turn of the encounter is pending: it has reached its bound, or the pending side's turn is running now and its reply is carried when it ends (janus#125)",
       remedy:
         "wait for the running turn to end; the encounter's screen says whose turn it is and since when"},
      {:janus_turn_not_witness,
       "giving a party a turn at the consents, or the nominee a turn before they met, is her witness's (janus#144, #145)",
       remedy: "her witness gives it from the encounter's screen"},
      {:janus_consent_turn_party,
       "a turn at the consents is given to one of the two who consent: her (original) or the nominee (janus#144)",
       remedy: "name her or the nominee"},
      {:janus_consent_turn_answered,
       "that party's consent is already given or refused, so there is nothing to ask it again (janus#144)",
       remedy: "nothing to give; the consents say who is still not yet"},
      {:janus_cutover_not_failed, "the cutover has not failed: it is queued or running",
       remedy: "wait for it; a failure shows on the Outcome page"},
      {:janus_cutover_partway,
       "the cutover stopped inside the records' own steps; a person reads what it left before anything runs again",
       remedy: "report it with the failure the Outcome page shows; it is not run again from here"}
    ]
  end
end
