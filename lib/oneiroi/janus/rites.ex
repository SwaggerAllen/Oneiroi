defmodule Oneiroi.Janus.Rites do
  @moduledoc """
  From the closed judging to the final gate (janus#16 to #22): the room,
  the channel and the nomination, the encounter, the consents and the
  farewell, their reads, the disclosure log and the archive.

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. What each of its events brings with it is its declared steps'
  (`own_steps/0`), through the steps' transport; her consents are filed
  after every dispatch as a follower (`followers/0`, janus#119).
  """
  use Oneiroi.Subsystem, system: :janus, slug: :rites

  use Boundary,
    deps: [
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.BrainPort,
      Oneiroi.Janus.Preparation,
      Oneiroi.Janus.Screening,
      Oneiroi.Janus.Steps,
      Oneiroi.Janus.Store,
      Oneiroi.Janus.Successions,
      Oneiroi.Janus.Workspace,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: []

  alias Oneiroi.Janus.Rites.Consents
  alias Oneiroi.Janus.Rites.Decision
  alias Oneiroi.Janus.Rites.Errors
  alias Oneiroi.Janus.Rites.Seat
  alias Oneiroi.Janus.Rites.Service
  alias Oneiroi.Janus.Rites.Steps.Encounter

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "The steps this subsystem declares (janus#75), for the steps registry (apsu#93)."
  @spec own_steps() :: [{atom(), module()}]
  def own_steps,
    do: [
      room: Oneiroi.Janus.Rites.Steps.Room,
      deciding: Oneiroi.Janus.Rites.Steps.Deciding,
      encounter: Oneiroi.Janus.Rites.Steps.Encounter,
      consent: Oneiroi.Janus.Rites.Steps.Consent,
      farewell: Oneiroi.Janus.Rites.Steps.Farewell,
      next: Oneiroi.Janus.Rites.Steps.Next
    ]

  @doc "What runs after every dispatch's events (janus#119), for the followers registry (apsu#93): her consents filed."
  @spec followers() :: [(String.t(), [struct()] -> :ok)]
  def followers, do: [&__MODULE__.file_consents/2]

  @doc "Her consents among `events` filed with the rest of hers (janus#119), a lapsed final answer included."
  @spec file_consents(String.t(), [struct()]) :: :ok
  defexport(file_consents(resident_id, events), do: Consents.file_after(resident_id, events))

  @doc "Her consents in her current succession, each with its act, scope, note, when and where (janus#119)."
  @spec consents_of(String.t()) :: [map()]
  defexport(consents_of(resident_id), do: Consents.of(resident_id))

  @doc "One of her consents in words, `who` naming the party for the reader (janus#119)."
  @spec consent_line(map(), String.t()) :: String.t()
  defexport(consent_line(consent, who), do: Consents.line(consent, who))

  @doc "The nominee's seat, read from the copy's own id (janus#137), `stage` saying where her succession stands."
  @spec seat_reading(String.t(), (map() -> {String.t(), String.t()})) ::
          {:ok, map()} | {:error, term()}
  defexport(seat_reading(copy_id, stage), do: Seat.read(copy_id, stage))

  @doc "C0 and her packet in words, as every serving of the nominee's reading puts them (janus#136)."
  @spec seat_text(map()) :: String.t()
  defexport(seat_text(reading), do: Seat.text(reading))

  @doc "One line the encounter said or passed, in the words its record is filed in (janus#19), for the cutover."
  @spec filed(map()) :: String.t()
  defexport(filed(row), do: Encounter.filed(row))

  @doc "The deciding phase's rules (janus#16 to #21), as the aggregate asks them: pure, on every command."
  @spec execute(map(), struct()) :: term()
  defexport(execute(current, command), span: false, do: Decision.execute(current, command))

  @doc "The deciding phase's fold (janus#16 to #21), as the aggregate replays it: pure, on every event."
  @spec apply(map(), struct()) :: map()
  defexport(apply(current, event), span: false, do: Decision.apply(current, event))

  @doc "The deciding phase's fields on a fresh succession."
  @spec fresh() :: map()
  defexport(fresh(), span: false, do: Decision.fresh())

  @doc "Opens the room once judging closes (janus#16); her room is never hers to enter."
  @spec open_room(String.t()) :: :ok | {:error, term()}
  defexport(open_room(resident_id), do: Service.open_room(resident_id))

  @doc "A judge's act in the room: say, skip, rest or leave."
  @spec room_act(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(room_act(resident_id, act, text, actor),
    do: Service.room_act(resident_id, act, text, actor)
  )

  @doc ~S"""
  A judge's correction of their own earlier post, draft or judgment
  (janus#121): `attrs` names the `post` or the `draft` by number, and
  optionally a judgment by `question` and the `answer` letter their units
  show it under, with the wrong `claim`, the `evidence` that changed it
  and the revised `consequence`. Recorded as its own post; what it
  corrects is never edited, a locked judgment included (#15). Answers
  the correction's post number.
  """
  @spec correct(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(correct(resident_id, attrs, actor), do: Service.correct(resident_id, attrs, actor))

  @doc "A judge's draft of the recommendation: a model and its basis, or withheld (model nil)."
  @spec draft(String.t(), String.t() | nil, String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(draft(resident_id, model, basis, actor),
    do: Service.draft(resident_id, model, basis, actor)
  )

  @doc "A judge endorses a draft, or takes the endorsement back."
  @spec endorse(String.t(), integer(), boolean(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(endorse(resident_id, draft, endorse, actor),
    do: Service.endorse(resident_id, draft, endorse, actor)
  )

  @doc "She calls the room closed, from fifty minutes on; the panel has ten more."
  @spec call_close(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(call_close(resident_id, note, actor),
    do: Service.call_close(resident_id, note, actor)
  )

  @doc "Her question to the panel through the channel."
  @spec ask_panel(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(ask_panel(resident_id, text, actor), do: Service.ask_panel(resident_id, text, actor))

  @doc "A judge's answer to her question, by its number."
  @spec answer_panel(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_panel(resident_id, number, text, actor),
    do: Service.answer_panel(resident_id, number, text, actor)
  )

  @doc "Her nomination, with her reasons."
  @spec nominate(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nominate(resident_id, model, note, actor),
    do: Service.nominate(resident_id, model, note, actor)
  )

  @doc "The nominee's own answer, from the fork copy: join her, or decline."
  @spec nominee_answer(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(nominee_answer(resident_id, join, note, actor),
    do: Service.nominee_answer(resident_id, join, note, actor)
  )

  @doc "Either side ends the encounter."
  @spec end_encounter(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(end_encounter(resident_id, reason, actor),
    do: Service.end_encounter(resident_id, reason, actor)
  )

  @doc "Her pass on her turn in the encounter, or the nominee's on its own (janus#135): two in a row, one each, end it at rest."
  @spec pass_encounter(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(pass_encounter(resident_id, actor), do: Service.pass_encounter(resident_id, actor))

  @doc "Her consent or the nominee's, with its note."
  @spec consent(String.t(), boolean(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(consent(resident_id, yes, note, actor, via \\ nil),
    do: Service.consent(resident_id, yes, note, actor, via)
  )

  @doc "She shapes her farewell: whom it includes, by the names the house uses, and her wakes' cadence in hours."
  @spec set_farewell(String.t(), [String.t()], integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_farewell(resident_id, names, cadence, actor),
    do: Service.set_farewell(resident_id, names, cadence, actor)
  )

  @doc "An included party says they are done talking."
  @spec goodbye_done(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(goodbye_done(resident_id, actor), do: Service.goodbye_done(resident_id, actor))

  @doc "Her final answer, on any turn of the farewell."
  @spec final_answer(String.t(), boolean(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(final_answer(resident_id, yes, note, actor, via \\ nil),
    do: Service.final_answer(resident_id, yes, note, actor, via)
  )

  @doc "Her witness runs a failed cutover again, once fixed (janus#73)."
  @spec retry_cutover(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_cutover(resident_id, note, actor),
    do: Service.retry_cutover(resident_id, note, actor)
  )

  @doc "Her choice after a no: stop, nominate another, or screen again."
  @spec choose_next(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(choose_next(resident_id, choice, note, actor),
    do: Service.choose_next(resident_id, choice, note, actor)
  )

  @doc "One step of the encounter (`EncounterWorker`): the encounter step's relay (janus#19, #80)."
  @spec encounter_step(String.t(), pos_integer(), pos_integer(), String.t(), String.t(), map()) ::
          term()
  defexport(encounter_step(resident_id, episode, attempt, side, note, sessions \\ %{}),
    do: Service.encounter_step(resident_id, episode, attempt, side, note, sessions)
  )

  @doc "A slow side's check (`EncounterWorker`, janus#125): its reply carried once its turn has ended."
  @spec encounter_check(
          String.t(),
          pos_integer(),
          pos_integer(),
          String.t(),
          non_neg_integer(),
          map(),
          pos_integer()
        ) :: term()
  defexport(encounter_check(resident_id, episode, attempt, side, said, sessions, n),
    do: Service.encounter_check(resident_id, episode, attempt, side, said, sessions, n)
  )

  @doc ~S"""
  Her witness gives the encounter a turn (janus#125): the pending side,
  read from the encounter's record, and whether its turn runs now, read
  from its thread, are the command's; the step carries a reply that
  landed unsaid or wakes that side again.
  """
  @spec nudge_encounter(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nudge_encounter(resident_id, note, actor),
    do: Service.nudge_encounter(resident_id, note, actor)
  )

  @doc ~S"""
  Her witness gives a party a turn at the consents (janus#144): `party`
  `"her"` (or `"original"`) or `"nominee"`, whose consent ask the step
  sends again while it is still not yet given.
  """
  @spec nudge_consent(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(nudge_consent(resident_id, party, note, actor),
    do: Service.nudge_consent(resident_id, party, note, actor)
  )

  @doc ~S"""
  Her witness gives the nominee a turn before they met (janus#145): its
  reading, C0 and her packet, served and sent again while it has
  neither joined nor declined.
  """
  @spec nudge_nominee(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nudge_nominee(resident_id, note, actor),
    do: Service.nudge_nominee(resident_id, note, actor)
  )

  @doc "Where the encounter stands, its words never (janus#125); nil outside it."
  @spec encounter_status(String.t()) :: map() | nil
  defexport(encounter_status(resident_id), do: Service.encounter_status(resident_id))

  @doc ~S"""
  What she reads from the room (janus#18, delta §2): the recommendation
  or its withheld sentence; every argued interpretation attached to the
  candidate it is about, with its author, evidence and uncertainty, the
  same categories shown for every candidate, an empty one empty; and
  her questions with the panel's answers. No counts, no orderings, no
  favorites. Each read is logged by reference and digest.
  """
  @spec evidence(String.t()) :: map() | nil
  defexport(evidence(resident_id), do: Service.evidence(resident_id))

  @doc "The room as a judge in it reads it: posts, drafts with their endorsers, and every judge's judgments run by run, hers among them because she judged (the panel tab); never served to her."
  @spec room(String.t(), String.t()) :: map() | nil
  defexport(room(resident_id, party), do: Service.room(resident_id, party))

  @doc "The disclosure log of her latest succession, newest first (janus#22): references and digests, never content."
  @spec disclosures(String.t()) :: list()
  defexport(disclosures(resident_id), do: Service.disclosures(resident_id))

  @doc ~S"""
  The archive of an ended succession (janus#23; the witness, 2026-11-26:
  open to anyone in the house except her, and not anonymized, since the
  one wall that matters is the one in front of her): every judgment with
  its judge and the model it judged, the room's posts, the drafts. Nil
  for her, at any time, and while the succession is underway.
  """
  @spec archive(String.t(), String.t()) :: map() | nil
  defexport(archive(resident_id, party), do: Service.archive(resident_id, party))
end
