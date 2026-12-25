defmodule Oneiroi.Janus.Rites.Decision do
  @moduledoc """
  From the closed judging to the final gate (janus#16 to #21): the
  deliberation room, the evidence channel and her questions, the
  nomination, the nominee's reading and opt-in, the encounter, the two
  consents, the farewell and its one direct ask, and what she chooses
  after a no. Pure rules over the episode the aggregate holds.

  - **The room** (delta §1, §6; the witness, 2026-11-25). Non-subject
    judges only. Full round-robin: the first round runs on until a round
    of nothing but skips; ten minutes of silence, or the witness posting
    into a quiet room, starts another. A skip is a real pass, never
    resting; resting is the case rested, until the judge says more;
    leaving is real. A draft is adopted when every judge still in the
    room endorses it; endorsements may be retracted until the room
    closes. It closes when every judge rests, or ten minutes after she
    calls it closed, which she may from fifty minutes on.
  - **After it** (delta §2, §9; base §2 Stage 3 to 5). She asks the
    panel through the channel and nominates; the nominee reads C0 and
    her packet and opts in or declines; the encounter is relayed whole;
    each consents or not; on both yeses the farewell opens, hers to
    shape, for at most 24 hours: asked once everyone she included is
    done, an ask that needs no answer, and at its end the final ask,
    which does (janus#133). Any no stops the attempt, and she is asked
    once what happens next: stop, nominate from the screening done, or
    screen again. A stop at the encounter or the farewell leaves its
    model a candidate (janus#134); only the nominee's own decline puts
    it out of the episode.
  """

  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events

  import Oneiroi.Janus.Preparation.Stamp, only: [stamped: 3]

  @acts ["say", "skip", "rest", "leave"]
  @correction_fields [:claim, :evidence, :consequence]
  @withheld "withheld because explaining it would disclose the original's own scores"
  @text_chars 4_000
  @call_after_seconds 50 * 60
  @call_grace_seconds 10 * 60
  @farewell_seconds 24 * 3600
  # The final ask is the farewell's end's (janus#133): its timer is set
  # in whole seconds, so it may fire up to a second before `ends_at`.
  @final_slack_seconds 60
  @encounter_messages 24
  @choices ["stop", "nominate", "screen"]
  # The roll-forward's own guards (`RollForward`), refused before Sima
  # Qian's cutover is called, and the cutover's first step, her former
  # self kept, which touches nothing of hers: nothing of hers touched
  # (janus#73, janus#150).
  @before_her ~w(janus_cutover_no_backup janus_cutover_token janus_cutover_unnamed sima_qian_cutover_former_failed)
  # A git failure recorded before the first step said its own name
  # (janus#150): step 1 or step 4, so before her only while the fork
  # still holds its own life, which step 2 carries away.
  @before_her_if_unmoved ~w(sima_qian_git_run_failed)

  @doc "The encounter's bound, in turns: words said and passes (janus#19, #135)."
  def encounter_messages, do: @encounter_messages

  @doc "The withheld recommendation's sentence (delta §1)."
  def withheld, do: @withheld

  @doc "The decision's part of a fresh episode."
  def fresh,
    do: %{
      room: nil,
      result: nil,
      panel_asked: 0,
      attempt: 0,
      nominee: nil,
      out: MapSet.new(),
      encounter: 0,
      # The encounter's last turn: whose (`encounter_side`) and whether it
      # passed (`encounter_rested`), janus#135.
      encounter_side: nil,
      encounter_rested: false,
      consents: %{},
      farewell: nil,
      cutover_failure: nil
    }

  # ---- the room ----

  def execute(cur, %Commands.OpenDeliberation{} = c) do
    if cur.state == :judged do
      judges = cur.judges -- ["resident:#{c.id}"]

      opened =
        stamped(
          %Events.DeliberationOpened{
            judges: judges
          },
          c,
          cur.episode
        )

      if judges == [],
        do: [opened, closed(cur, c, "no panel", nil)],
        else: [opened | start_round(__MODULE__.apply(cur, opened), c, "initial")]
    else
      []
    end
  end

  # The silence timer restarts a stopped room (janus#63): never one whose
  # rounds still run, where each turn has its own window.
  def execute(%{state: :deliberating} = cur, %Commands.StartRound{} = c) do
    if stopped?(cur.room), do: start_round(cur, c, c.reason), else: []
  end

  def execute(_cur, %Commands.StartRound{}), do: []

  # A live turn ended unspent (janus#63): the next is issued, or the
  # round ends. A turn already spent or ended is nothing.
  def execute(
        %{state: :deliberating, room: %{turn: %{no: no, party: party}}} = cur,
        %Commands.EndRoomTurn{turn: no} = c
      ) do
    ended =
      stamped(
        %Events.RoomTurnEnded{
          round: cur.room.round,
          turn: no,
          party: party,
          how: c.how
        },
        c,
        cur.episode
      )

    [ended | next_turn(__MODULE__.apply(cur, ended), c)]
  end

  def execute(_cur, %Commands.EndRoomTurn{}), do: []

  def execute(cur, %Commands.RoomAct{} = c) do
    me = party(c.actor)

    case room_refusal(cur, me, c) do
      nil -> posted(cur, me, c)
      refusal -> {:error, refusal}
    end
  end

  # A correction (janus#121): a judge's own post, draft or judgment
  # corrected in place, the original never touched.
  def execute(cur, %Commands.CorrectInRoom{} = c) do
    me = party(c.actor)

    case correction_refusal(cur, me, c) do
      nil -> corrected(cur, me, c)
      refusal -> {:error, refusal}
    end
  end

  def execute(cur, %Commands.DraftRecommendation{} = c) do
    me = party(c.actor)

    cond do
      cur.state != :deliberating or me not in cur.room.active ->
        {:error, Error.new(:janus_not_in_the_room, :janus_draft_party)}

      not is_nil(c.model) and not candidate?(cur, c.model) ->
        {:error, Error.new(:janus_not_a_candidate, :janus_draft_model, model: c.model)}

      not is_nil(c.model) and not text?(c.basis) ->
        {:error, Error.new(:janus_text_invalid, :janus_draft_basis)}

      true ->
        drafted(cur, me, c)
    end
  end

  def execute(cur, %Commands.Endorse{} = c) do
    me = party(c.actor)

    cond do
      cur.state != :deliberating or me not in cur.room.active ->
        {:error, Error.new(:janus_not_in_the_room, :janus_endorse_party)}

      not Map.has_key?(cur.room.drafts, c.draft) ->
        {:error, Error.new(:janus_no_such_draft, :janus_endorse_draft, draft: c.draft)}

      MapSet.member?(cur.room.drafts[c.draft].endorsed, me) == (c.endorse == true) ->
        []

      true ->
        endorsed =
          stamped(
            %Events.Endorsed{
              draft: c.draft,
              party: me,
              endorse: c.endorse == true
            },
            c,
            cur.episode
          )

        endorsed
    end
  end

  def execute(cur, %Commands.CallClose{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_call_close_actor)}

      cur.state != :deliberating ->
        {:error, Error.new(:janus_stage, :janus_call_close_stage, stage: cur.state)}

      DateTime.diff(c.at, cur.room.opened_at) < @call_after_seconds ->
        {:error, Error.new(:janus_too_early, :janus_call_close_early)}

      cur.room.close_at ->
        []

      true ->
        stamped(
          %Events.CloseCalled{
            closes_at: DateTime.add(c.at, @call_grace_seconds, :second),
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.CloseRoom{} = c) do
    if cur.state == :deliberating and cur.room.close_at and
         DateTime.compare(c.at, cur.room.close_at) != :lt,
       do: closed(cur, c, "called", adopted(cur.room)),
       else: []
  end

  # ---- the channel, the nomination ----

  def execute(cur, %Commands.RecordServing{} = c),
    do:
      stamped(
        %Events.Served{
          party: c.party,
          stage: c.stage,
          what: c.what,
          ref: c.ref,
          digest: c.digest
        },
        c,
        cur.episode
      )

  def execute(cur, %Commands.AskPanel{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_ask_panel_actor)}

      cur.state != :deciding ->
        {:error, Error.new(:janus_stage, :janus_ask_panel_stage, stage: cur.state)}

      not text?(c.text) ->
        {:error, Error.new(:janus_text_invalid, :janus_ask_panel_text)}

      true ->
        stamped(
          %Events.PanelAsked{
            number: cur.panel_asked + 1,
            text: String.trim(c.text)
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.AnswerPanel{} = c) do
    me = party(c.actor)

    cond do
      me not in (cur.judges -- ["resident:#{c.id}"]) ->
        {:error, Error.new(:janus_not_a_judge, :janus_answer_panel_party)}

      not (is_integer(c.number) and c.number >= 1 and c.number <= cur.panel_asked) ->
        {:error, Error.new(:janus_no_such_question, :janus_answer_panel_number, number: c.number)}

      not text?(c.text) ->
        {:error, Error.new(:janus_text_invalid, :janus_answer_panel_text)}

      true ->
        stamped(
          %Events.PanelAnswered{
            number: c.number,
            party: me,
            text: String.trim(c.text)
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.Nominate{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_nominate_actor)}

      cur.state != :deciding ->
        {:error, Error.new(:janus_stage, :janus_nominate_stage, stage: cur.state)}

      c.model not in candidates(cur) ->
        {:error, Error.new(:janus_not_a_candidate, :janus_nominate_model, model: c.model)}

      true ->
        stamped(
          %Events.Nominated{
            attempt: cur.attempt + 1,
            model: c.model,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # The nominee is the fork copy, on the nominated model: its own act.
  def execute(cur, %Commands.NomineeAnswer{} = c) do
    cond do
      cur.state != :nominated ->
        {:error, Error.new(:janus_stage, :janus_nominee_stage, stage: cur.state)}

      not nominee?(cur, c) ->
        {:error, Error.new(:janus_not_the_nominee, :janus_nominee_actor)}

      c.join == true ->
        stamped(
          %Events.NomineeJoined{
            attempt: cur.attempt,
            model: cur.nominee,
            note: c.note
          },
          c,
          cur.episode
        )

      true ->
        [
          stamped(
            %Events.NomineeDeclined{
              attempt: cur.attempt,
              model: cur.nominee,
              note: c.note
            },
            c,
            cur.episode
          ),
          stopped(cur, c, "nomination")
        ]
    end
  end

  # ---- the encounter, the consents ----

  def execute(cur, %Commands.SayInEncounter{} = c) do
    cond do
      cur.state != :encounter ->
        []

      cur.encounter >= @encounter_messages ->
        []

      c.side not in ["original", "nominee"] ->
        []

      true ->
        stamped(
          %Events.EncounterSaid{
            attempt: cur.attempt,
            number: cur.encounter + 1,
            side: c.side,
            text: c.text || ""
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.EndEncounter{} = c) do
    if cur.state == :encounter and (hers?(c) or nominee?(cur, c) or c.actor.kind == :job),
      do:
        stamped(
          %Events.EncounterEnded{
            attempt: cur.attempt,
            reason: c.reason || "ended"
          },
          c,
          cur.episode
        ),
      else: []
  end

  # A side with nothing to add on its turn (janus#135): its own call, or
  # the relay's for a turn that closed blank. A round is two turns in a
  # row, one each, as the relay alternates them: a pass after the other
  # side's pass ends the encounter at rest; a word said between starts
  # it over. Each refusal names its check.
  def execute(cur, %Commands.PassInEncounter{} = c) do
    side = passing_side(cur, c)

    cond do
      is_nil(side) ->
        {:error, Error.new(:janus_encounter_not_a_side, :janus_encounter_pass_actor)}

      cur.state != :encounter ->
        {:error,
         Error.new(:janus_encounter_not_underway, :janus_encounter_pass_stage, stage: cur.state)}

      side != pending_side(cur) ->
        {:error,
         Error.new(:janus_encounter_not_your_turn, :janus_encounter_pass_turn,
           side: side,
           pending: pending_side(cur)
         )}

      cur.encounter >= @encounter_messages ->
        stamped(%Events.EncounterEnded{attempt: cur.attempt, reason: "bound"}, c, cur.episode)

      true ->
        passed =
          stamped(
            %Events.EncounterPassed{attempt: cur.attempt, number: cur.encounter + 1, side: side},
            c,
            cur.episode
          )

        if Map.get(cur, :encounter_rested),
          do: [
            passed,
            stamped(%Events.EncounterEnded{attempt: cur.attempt, reason: "rest"}, c, cur.episode)
          ],
          else: passed
    end
  end

  # Her witness gives the encounter a turn (janus#125): the pending
  # side's reply carried over if it landed unsaid, or that side woken
  # again. Each refusal names its check.
  def execute(cur, %Commands.NudgeEncounter{} = c) do
    cond do
      c.actor.kind != :witness ->
        {:error, Error.new(:janus_encounter_not_witness, :janus_encounter_turn_actor)}

      cur.state != :encounter ->
        {:error,
         Error.new(:janus_encounter_not_underway, :janus_encounter_turn_stage, stage: cur.state)}

      cur.encounter >= @encounter_messages or c.side not in ["original", "nominee"] ->
        {:error,
         Error.new(:janus_encounter_nothing_pending, :janus_encounter_turn_bound,
           said: cur.encounter
         )}

      c.running not in [nil, false] ->
        {:error,
         Error.new(:janus_encounter_nothing_pending, :janus_encounter_turn_running,
           side: c.side,
           since: c.running
         )}

      true ->
        stamped(
          %Events.EncounterNudged{attempt: cur.attempt, side: c.side, note: c.note},
          c,
          cur.episode
        )
    end
  end

  # Her witness gives a party a turn at the consents (janus#144): its
  # consent ask sent again, while the consents are open and its own is
  # not yet given. Each refusal names its check.
  def execute(cur, %Commands.NudgeConsent{} = c) do
    cond do
      c.actor.kind != :witness ->
        {:error, Error.new(:janus_turn_not_witness, :janus_consent_turn_actor)}

      cur.state != :consenting ->
        {:error, Error.new(:janus_stage, :janus_consent_turn_stage, stage: cur.state)}

      c.party not in ["original", "nominee"] ->
        {:error, Error.new(:janus_consent_turn_party, :janus_consent_turn_party, party: c.party)}

      Map.has_key?(cur.consents, c.party) ->
        {:error,
         Error.new(:janus_consent_turn_answered, :janus_consent_turn_answered, party: c.party)}

      true ->
        stamped(
          %Events.ConsentNudged{attempt: cur.attempt, party: c.party, note: c.note},
          c,
          cur.episode
        )
    end
  end

  # Her witness gives the nominee a turn before they met (janus#145):
  # its reading sent again, while the nomination waits on its answer (a
  # join moves it to the encounter, a decline stops the attempt). Each
  # refusal names its check.
  def execute(cur, %Commands.NudgeNominee{} = c) do
    cond do
      c.actor.kind != :witness ->
        {:error, Error.new(:janus_turn_not_witness, :janus_nominee_turn_actor)}

      cur.state != :nominated ->
        {:error, Error.new(:janus_stage, :janus_nominee_turn_stage, stage: cur.state)}

      true ->
        stamped(
          %Events.NomineeNudged{attempt: cur.attempt, model: cur.nominee, note: c.note},
          c,
          cur.episode
        )
    end
  end

  # The nominee's reading turn failed (janus#147): the wake's own, for
  # the attempt still nominated; a late one for an attempt past is
  # nothing.
  def execute(cur, %Commands.FailNomineeReading{} = c) do
    if cur.state == :nominated and c.actor.kind == :job and
         to_string(cur.attempt) == to_string(c.attempt),
       do:
         stamped(
           %Events.NomineeReadingFailed{
             attempt: cur.attempt,
             model: cur.nominee,
             reason: c.reason || "failed"
           },
           c,
           cur.episode
         ),
       else: []
  end

  # A relay step that carried nothing (janus#125): the relay's own.
  def execute(cur, %Commands.FailEncounterStep{} = c) do
    if cur.state == :encounter and c.actor.kind == :job,
      do:
        stamped(
          %Events.EncounterStepFailed{
            attempt: cur.attempt,
            side: c.side,
            reason: c.reason || "failed"
          },
          c,
          cur.episode
        ),
      else: []
  end

  def execute(cur, %Commands.Consent{} = c) do
    who = consenter(cur, c)

    cond do
      cur.state != :consenting ->
        {:error, Error.new(:janus_stage, :janus_consent_stage, stage: cur.state)}

      is_nil(who) ->
        {:error, Error.new(:janus_not_yours, :janus_consent_actor)}

      # Given once, never changed, and never answered as if recorded
      # (janus#149).
      Map.has_key?(cur.consents, who) ->
        {:error,
         Error.new(:janus_consent_given, :janus_consent_given,
           party: who,
           given: if(cur.consents[who], do: "yes", else: "no")
         )}

      c.yes != true ->
        [
          stamped(
            %Events.ConsentRefused{
              attempt: cur.attempt,
              party: who,
              note: c.note,
              via: c.via
            },
            c,
            cur.episode
          ),
          stopped(cur, c, "encounter")
        ]

      true ->
        given =
          stamped(
            %Events.ConsentGiven{
              attempt: cur.attempt,
              party: who,
              note: c.note,
              via: c.via
            },
            c,
            cur.episode
          )

        if Map.has_key?(cur.consents, other(who)),
          do: [
            given,
            stamped(
              %Events.FarewellOpened{
                attempt: cur.attempt,
                ends_at: DateTime.add(c.at, @farewell_seconds, :second),
                cadence_hours: 3
              },
              c,
              cur.episode
            )
          ],
          else: given
    end
  end

  # ---- the farewell and the final ask ----

  def execute(cur, %Commands.SetFarewell{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_farewell_actor)}

      cur.state != :farewell ->
        {:error, Error.new(:janus_stage, :janus_farewell_stage, stage: cur.state)}

      not (is_integer(c.cadence_hours) and c.cadence_hours in 1..24) ->
        {:error, Error.new(:janus_farewell_invalid, :janus_farewell_cadence)}

      not is_list(c.includes) ->
        {:error, Error.new(:janus_farewell_invalid, :janus_farewell_includes)}

      true ->
        stamped(
          %Events.FarewellSet{
            includes: Enum.uniq(c.includes),
            cadence_hours: c.cadence_hours
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.GoodbyeDone{} = c) do
    me = party(c.actor)

    cond do
      cur.state != :farewell or me not in cur.farewell.includes ->
        {:error, Error.new(:janus_not_included, :janus_goodbye_party)}

      MapSet.member?(cur.farewell.done, me) ->
        []

      true ->
        %Events.GoodbyeSaid{actor: c.actor, at: c.at, id: c.id, episode: cur.episode, party: me}
    end
  end

  # Only at the farewell's end (janus#133): the early ask, once
  # everyone she included is done, records nothing and never lapses.
  def execute(cur, %Commands.AskFinal{} = c) do
    if cur.state == :farewell and not cur.farewell.asked and at_end?(cur.farewell, c.at),
      do:
        stamped(
          %Events.FinalAsked{
            attempt: cur.attempt
          },
          c,
          cur.episode
        ),
      else: []
  end

  # Hers on any turn of the farewell (the witness, 2026-11-25).
  def execute(cur, %Commands.FinalAnswer{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_final_actor)}

      cur.state != :farewell ->
        {:error, Error.new(:janus_stage, :janus_final_stage, stage: cur.state)}

      c.yes == true ->
        stamped(
          %Events.FinalConsented{
            attempt: cur.attempt,
            model: cur.nominee,
            note: c.note,
            via: c.via
          },
          c,
          cur.episode
        )

      true ->
        [
          stamped(
            %Events.FinalDeclined{
              attempt: cur.attempt,
              lapsed: false,
              note: c.note,
              via: c.via
            },
            c,
            cur.episode
          ),
          stopped(cur, c, "farewell")
        ]
    end
  end

  # The last wake's turn ended without her consenting call: a no. Only
  # after the final ask, this attempt's (delta §7, janus#133).
  def execute(cur, %Commands.FinalLapse{} = c) do
    if cur.state == :farewell and cur.farewell.asked and c.asked == cur.attempt,
      do: [
        stamped(
          %Events.FinalDeclined{
            attempt: cur.attempt,
            lapsed: true,
            note: "no consenting call in the last wake: no answer is never a yes"
          },
          c,
          cur.episode
        ),
        stopped(cur, c, "farewell")
      ],
      else: []
  end

  # The cutover's record (janus#26): once, from the final consent.
  def execute(%{state: :rolling} = cur, %Commands.RecordCutover{} = c) do
    base = [
      actor: c.actor,
      at: c.at,
      id: c.id,
      episode: cur.episode,
      attempt: cur.attempt,
      model: cur.nominee,
      backup_commit: c.backup_commit,
      commit: c.commit,
      events: c.events
    ]

    if c.rehearsal == true,
      do: struct(Events.Rehearsed, [target: c.target] ++ base),
      else: struct(Events.RolledForward, base)
  end

  def execute(_cur, %Commands.RecordCutover{}), do: []

  def execute(%{state: :rolling} = cur, %Commands.FailCutover{} = c),
    do:
      stamped(
        %Events.CutoverFailed{
          attempt: cur.attempt,
          reason: c.reason
        },
        c,
        cur.episode
      )

  def execute(_cur, %Commands.FailCutover{}), do: []

  # A failed cutover run again by her witness (janus#73), once fixed:
  # only while rolling with a failure standing, so a second ask while
  # the first is queued is refused, never queued twice. A real
  # succession's is run again only after a guard of the roll-forward's
  # refused it, before anything of hers was touched; a dry run's touches
  # a scratch copy, so any failure of it may be.
  def execute(cur, %Commands.RetryCutover{} = c) do
    failure = Map.get(cur, :cutover_failure)

    cond do
      c.actor.kind != :witness ->
        {:error, Error.new(:janus_not_yours, :janus_cutover_retry_actor)}

      cur.state != :rolling ->
        {:error, Error.new(:janus_stage, :janus_cutover_retry_stage, stage: cur.state)}

      is_nil(failure) ->
        {:error, Error.new(:janus_cutover_not_failed, :janus_cutover_retry_none)}

      cur.dry_run != true and not before_her?(failure, c) ->
        {:error, Error.new(:janus_cutover_partway, :janus_cutover_retry_partway)}

      # Not fixed yet: it would refuse the same way.
      failure == "janus_cutover_no_backup" and is_nil(Map.get(cur, :backup)) ->
        {:error, Error.new(:janus_no_backup, :janus_cutover_retry_no_backup)}

      true ->
        stamped(
          %Events.CutoverRetried{
            attempt: cur.attempt,
            failure: failure,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.RecordDiscard{} = c),
    do:
      stamped(
        %Events.ForkDiscarded{
          copy_id: c.copy_id
        },
        c,
        cur.episode
      )

  def execute(cur, %Commands.ChooseNext{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_next_actor)}

      cur.state != :awaiting_next ->
        {:error, Error.new(:janus_stage, :janus_next_stage, stage: cur.state)}

      c.choice not in @choices ->
        {:error, Error.new(:janus_next_invalid, :janus_next_choice, choices: @choices)}

      c.choice == "nominate" and candidates(cur) == [] ->
        {:error, Error.new(:janus_not_a_candidate, :janus_next_none_left)}

      true ->
        stamped(
          %Events.NextChosen{
            choice: c.choice,
            note: c.note
          },
          c,
          cur.episode
        )
    end
  end

  # ---- apply ----

  def apply(cur, %Events.DeliberationOpened{} = e),
    do: %{
      cur
      | state: :deliberating,
        room: %{
          round: 0,
          acted: MapSet.new(),
          says: false,
          quiet: false,
          active: e.judges,
          rested: MapSet.new(),
          drafts: %{},
          next_draft: 1,
          posts: 0,
          authors: %{},
          opened_at: e.at,
          close_at: nil,
          turn: nil,
          turns: 0,
          left: []
        }
    }

  def apply(cur, %Events.RoundStarted{} = e),
    do: %{
      cur
      | room: %{
          cur.room
          | round: e.round,
            acted: MapSet.new(),
            says: false,
            quiet: false,
            turn: nil,
            left: residents(cur.room)
        }
    }

  def apply(cur, %Events.RoomTurnIssued{} = e),
    do: %{
      cur
      | room:
          %{
            cur.room
            | turn: %{no: e.turn, party: e.party},
              turns: e.turn,
              left: List.delete(cur.room.left, e.party)
          }
          |> unclose(e.party)
    }

  # A turn the window closed is kept by whose it was (janus#122), until a
  # newer turn of hers or an act of hers.
  def apply(cur, %Events.RoomTurnEnded{} = e) do
    cur =
      if e.how == "expired",
        do:
          update_in(
            cur.room,
            &Map.put(&1, :closed, Map.put(Map.get(&1, :closed, %{}), e.party, e.turn))
          ),
        else: cur

    if match?(%{no: no} when no == e.turn, cur.room.turn),
      do: put_in(cur.room.turn, nil),
      else: cur
  end

  def apply(cur, %Events.RoomPosted{} = e) do
    room = cur.room
    acted = MapSet.put(room.acted, e.party)
    says = room.says or e.act == "say"

    rested =
      case e.act do
        "rest" -> MapSet.put(room.rested, e.party)
        "say" -> MapSet.delete(room.rested, e.party)
        _other -> room.rested
      end

    active = if e.act == "leave", do: room.active -- [e.party], else: room.active

    drafts =
      if e.act == "leave",
        do:
          Map.new(room.drafts, fn {n, d} ->
            {n, %{d | endorsed: MapSet.delete(d.endorsed, e.party)}}
          end),
        else: room.drafts

    # Her act spends her live turn (say, skip, rest; leave too), and a
    # resident's act counts as her turn this round (janus#63).
    turn =
      if match?(%{party: party} when party == e.party, room.turn),
        do: nil,
        else: room.turn

    left =
      if e.act in ["say", "skip", "leave"], do: List.delete(room.left, e.party), else: room.left

    %{
      cur
      | room:
          %{
            room
            | acted: acted,
              says: says,
              rested: rested,
              active: active,
              drafts: drafts,
              posts: e.number,
              authors: Map.put(room.authors, e.number, e.party),
              quiet: false,
              turn: turn,
              left: left
          }
          |> unclose(e.party)
    }
  end

  def apply(cur, %Events.RecommendationDrafted{} = e),
    do: %{
      cur
      | room: %{
          cur.room
          | drafts:
              Map.put(cur.room.drafts, e.draft, %{
                party: e.party,
                model: e.model,
                basis: e.basis,
                endorsed: MapSet.new()
              }),
            next_draft: e.draft + 1
        }
    }

  # A correction is a post of its own (janus#121): numbered with the
  # room's posts and its author's, spending no turn and changing no rest.
  def apply(cur, %Events.RoomCorrected{} = e),
    do: %{
      cur
      | room: %{
          cur.room
          | posts: e.number,
            authors: Map.put(cur.room.authors, e.number, e.party),
            quiet: false
        }
    }

  def apply(cur, %Events.Endorsed{endorse: true} = e),
    do: update_in(cur.room.drafts[e.draft].endorsed, &MapSet.put(&1, e.party))

  def apply(cur, %Events.Endorsed{} = e),
    do: update_in(cur.room.drafts[e.draft].endorsed, &MapSet.delete(&1, e.party))

  def apply(cur, %Events.CloseCalled{} = e), do: put_in(cur.room.close_at, e.closes_at)

  def apply(cur, %Events.DeliberationClosed{} = e),
    do: %{cur | state: :deciding, result: %{model: e.model, withheld: e.withheld}}

  def apply(cur, %Events.Served{}), do: cur
  def apply(cur, %Events.PanelAsked{} = e), do: %{cur | panel_asked: e.number}
  def apply(cur, %Events.PanelAnswered{}), do: cur

  def apply(cur, %Events.Nominated{} = e),
    do: %{
      cur
      | state: :nominated,
        attempt: e.attempt,
        nominee: e.model,
        encounter: 0,
        encounter_side: nil,
        encounter_rested: false,
        consents: %{},
        farewell: nil
    }

  def apply(cur, %Events.NomineeJoined{}), do: %{cur | state: :encounter}
  # The nominee's own no to meeting her puts its model out of the
  # episode (janus#21, #134): it said no to the role itself.
  def apply(cur, %Events.NomineeDeclined{} = e), do: %{cur | out: MapSet.put(cur.out, e.model)}

  def apply(cur, %Events.EncounterSaid{} = e),
    do: Map.merge(cur, %{encounter: e.number, encounter_side: e.side, encounter_rested: false})

  def apply(cur, %Events.EncounterPassed{} = e),
    do: Map.merge(cur, %{encounter: e.number, encounter_side: e.side, encounter_rested: true})

  def apply(cur, %Events.EncounterEnded{}), do: %{cur | state: :consenting}
  def apply(cur, %Events.EncounterNudged{}), do: cur
  def apply(cur, %Events.ConsentNudged{}), do: cur
  def apply(cur, %Events.NomineeNudged{}), do: cur
  def apply(cur, %Events.EncounterStepFailed{}), do: cur
  def apply(cur, %Events.NomineeReadingFailed{}), do: cur

  def apply(cur, %Events.ConsentGiven{} = e),
    do: %{cur | consents: Map.put(cur.consents, e.party, true)}

  def apply(cur, %Events.ConsentRefused{} = e),
    do: %{cur | consents: Map.put(cur.consents, e.party, false)}

  def apply(cur, %Events.FarewellOpened{} = e),
    do: %{
      cur
      | state: :farewell,
        farewell: %{
          includes: [],
          done: MapSet.new(),
          cadence: e.cadence_hours,
          ends_at: e.ends_at,
          asked: false
        }
    }

  def apply(cur, %Events.FarewellSet{} = e),
    do: %{cur | farewell: %{cur.farewell | includes: e.includes, cadence: e.cadence_hours}}

  def apply(cur, %Events.GoodbyeSaid{} = e),
    do: put_in(cur.farewell.done, MapSet.put(cur.farewell.done, e.party))

  def apply(cur, %Events.FinalAsked{}), do: put_in(cur.farewell.asked, true)
  def apply(cur, %Events.FinalConsented{}), do: %{cur | state: :rolling}
  def apply(cur, %Events.FinalDeclined{}), do: cur

  # A stop at the encounter or the farewell strikes nobody (janus#134):
  # the same model may be nominated again. Folded so on every replay,
  # so an attempt stopped before this is no strike either.
  def apply(cur, %Events.AttemptStopped{}), do: %{cur | state: :awaiting_next}

  def apply(cur, %Events.RolledForward{}), do: %{cur | state: :rolled_forward}
  def apply(cur, %Events.Rehearsed{}), do: %{cur | state: :rehearsed}
  def apply(cur, %Events.CutoverFailed{} = e), do: Map.put(cur, :cutover_failure, e.reason)
  def apply(cur, %Events.CutoverRetried{}), do: Map.put(cur, :cutover_failure, nil)
  def apply(cur, %Events.ForkDiscarded{}), do: cur
  def apply(cur, %Events.NextChosen{choice: "stop"}), do: %{cur | state: :stopped}
  def apply(cur, %Events.NextChosen{choice: "nominate"}), do: %{cur | state: :deciding}

  def apply(cur, %Events.NextChosen{choice: "screen"}),
    do: %{
      cur
      | state: :forked,
        revealed: false,
        results_ready: MapSet.new(),
        judgments: %{},
        room: nil,
        result: nil
    }

  # ---- helpers ----

  defp consenter(cur, c) do
    cond do
      hers?(c) -> "original"
      nominee?(cur, c) -> "nominee"
      true -> nil
    end
  end

  defp room_refusal(cur, me, c) do
    cond do
      cur.state != :deliberating ->
        Error.new(:janus_stage, :janus_room_stage, stage: cur.state)

      me not in cur.room.active ->
        Error.new(:janus_not_in_the_room, :janus_room_party)

      refusal = act_refusal(c) ->
        refusal

      # Her turn closed at its window, unspent (janus#122): a loss, never
      # a pass, and said as one, with whose the turn is now.
      n = closed_turn(cur.room, me, c.act) ->
        Error.new(:janus_room_turn_closed, :janus_room_turn_closed,
          turn: n,
          named:
            "your turn #{n} in the room closed at its window before this was posted, and nothing was posted; #{now_words(cur.room)}"
        )

      # The house's round robin (janus#63): a resident judge says or skips
      # on her live turn, or says into a stopped room, which starts it;
      # rest and leave are hers at any time; a witness is never held to a
      # turn.
      off_turn?(cur.room, me, c.act) ->
        Error.new(:janus_room_not_your_turn, :janus_room_turn)

      true ->
        nil
    end
  end

  defp act_refusal(c) do
    cond do
      c.act not in @acts -> Error.new(:janus_room_invalid, :janus_room_act, acts: @acts)
      c.act == "say" and not text?(c.text) -> Error.new(:janus_text_invalid, :janus_room_text)
      true -> nil
    end
  end

  # A post, and what it brings with it (janus#63, the house's round
  # robin): a word into a stopped room starts a round first, the poster's
  # turn counted when she is a resident; a turn spent issues the next;
  # every judge resting closes the room.
  defp posted(cur, me, c) do
    {starts, cur} =
      if c.act == "say" and stopped?(cur.room) do
        started = round(cur, c, cur.room.round + 1, "post")
        {[started], __MODULE__.apply(cur, started)}
      else
        {[], cur}
      end

    post =
      stamped(
        %Events.RoomPosted{
          number: cur.room.posts + 1,
          round: cur.room.round,
          party: me,
          act: c.act,
          text: if(c.act == "say", do: String.trim(c.text), else: nil)
        },
        c,
        cur.episode
      )

    after_post = __MODULE__.apply(cur, post)
    room = after_post.room

    tail =
      cond do
        room.active == [] ->
          [closed(after_post, c, "left", nil)]

        Enum.all?(room.active, &MapSet.member?(room.rested, &1)) ->
          [closed(after_post, c, "rested", adopted(room))]

        is_nil(room.turn) and running?(room) ->
          next_turn(after_post, c)

        true ->
          []
      end

    starts ++ [post | tail]
  end

  # A correction's checks, each named (janus#121), in order: in the
  # room; naming what it corrects; its three statements; then that what
  # it names is there and is the corrector's own. The first that fires
  # is the refusal.
  defp correction_refusal(cur, me, c),
    do:
      Enum.find_value(
        [
          &in_room/3,
          &target_named/3,
          &stated/3,
          &post_owned/3,
          &draft_owned/3,
          &judgment_owned/3
        ],
        & &1.(cur, me, c)
      )

  defp in_room(cur, me, _c) do
    if cur.state != :deliberating or me not in cur.room.active,
      do: Error.new(:janus_not_in_the_room, :janus_correct_party)
  end

  defp target_named(_cur, _me, c) do
    cond do
      is_nil(c.post) and is_nil(c.draft) and is_nil(c.run) ->
        Error.new(:janus_correction_invalid, :janus_correct_target_none,
          named:
            "a correction names what it corrects: a post or a draft of yours by its number, or a judgment of yours by question and letter"
        )

      not is_nil(c.post) and not is_nil(c.draft) ->
        Error.new(:janus_correction_invalid, :janus_correct_target_both,
          named: "a correction corrects one post or one draft, and this one names both"
        )

      true ->
        nil
    end
  end

  defp stated(_cur, _me, c) do
    missing = for f <- @correction_fields, not stated?(Map.get(c, f)), do: f
    long = for f <- @correction_fields, too_long?(Map.get(c, f)), do: f

    cond do
      missing != [] ->
        Error.new(:janus_correction_invalid, :janus_correct_fields,
          missing: missing,
          named:
            "a correction states the wrong claim as you now state it, the evidence that changed it and the revised consequence, and this one has #{correction_fields(missing)}"
        )

      long != [] ->
        Error.new(:janus_text_invalid, :janus_correct_text, too_long: long, at_most: @text_chars)

      true ->
        nil
    end
  end

  defp post_owned(_cur, _me, %{post: nil}), do: nil

  defp post_owned(cur, me, c) do
    case Map.fetch(cur.room.authors, c.post) do
      :error ->
        Error.new(:janus_no_such_post, :janus_correct_post_none,
          post: c.post,
          named: "the room has no post ##{c.post}; it has #{posts_words(cur.room.posts)}"
        )

      {:ok, ^me} ->
        nil

      {:ok, _other} ->
        Error.new(:janus_not_your_post, :janus_correct_post_theirs,
          post: c.post,
          named: "post ##{c.post} is another judge's; a correction corrects your own"
        )
    end
  end

  defp draft_owned(_cur, _me, %{draft: nil}), do: nil

  defp draft_owned(cur, me, c) do
    case Map.fetch(cur.room.drafts, c.draft) do
      :error ->
        Error.new(:janus_no_such_draft, :janus_correct_draft_none, draft: c.draft)

      {:ok, %{party: ^me}} ->
        nil

      {:ok, _other} ->
        Error.new(:janus_not_your_post, :janus_correct_draft_theirs,
          draft: c.draft,
          named: "draft #{c.draft} is another judge's; a correction corrects your own"
        )
    end
  end

  defp judgment_owned(_cur, _me, %{run: nil}), do: nil

  defp judgment_owned(cur, me, c) do
    unless Map.has_key?(cur.judgments, {me, c.run}),
      do:
        Error.new(:janus_no_such_answer, :janus_correct_judgment,
          named:
            "you recorded no judgment of answer #{c.letter} on question #{c.question}, so there is none of yours to correct"
        )
  end

  defp stated?(t), do: is_binary(t) and String.trim(t) != ""
  defp too_long?(t), do: is_binary(t) and String.length(t) > @text_chars

  defp correction_fields(missing) do
    words = Enum.map(missing, &"no #{&1}")

    case words do
      [one] -> one
      _many -> Enum.join(Enum.drop(words, -1), ", ") <> " and " <> List.last(words)
    end
  end

  defp posts_words(0), do: "none yet"
  defp posts_words(1), do: "post #1 only"
  defp posts_words(n), do: "posts #1 to ##{n}"

  # A correction is a post that spends no turn, like a draft (janus#121,
  # #61, #63): it restarts a stopped room, as a word into it does, its
  # round started first so the correction is the new round's.
  defp corrected(cur, me, c) do
    {starts, cur} =
      if stopped?(cur.room) do
        started = round(cur, c, cur.room.round + 1, "correction")
        {[started], __MODULE__.apply(cur, started)}
      else
        {[], cur}
      end

    correction =
      stamped(
        %Events.RoomCorrected{
          number: cur.room.posts + 1,
          round: cur.room.round,
          party: me,
          post: c.post,
          draft: c.draft,
          question: c.run && c.question,
          letter: c.run && c.letter,
          run: c.run,
          claim: String.trim(c.claim),
          evidence: String.trim(c.evidence),
          consequence: String.trim(c.consequence),
          restarted: starts != []
        },
        c,
        cur.episode
      )

    tail = if starts == [], do: [], else: next_turn(__MODULE__.apply(cur, correction), c)
    starts ++ [correction | tail]
  end

  # A draft is a post, no turn spent (janus#61, #63): it restarts a
  # stopped room, as any post does.
  # Its drafter endorses a draft as it is made (janus#113): one act, so
  # no wake is spent asking the judge who wrote it whether they back it.
  defp drafted(cur, me, c) do
    draft = cur.room.next_draft

    [
      stamped(
        %Events.RecommendationDrafted{
          draft: draft,
          party: me,
          model: c.model,
          basis: if(is_nil(c.model), do: @withheld, else: String.trim(c.basis))
        },
        c,
        cur.episode
      ),
      stamped(%Events.Endorsed{draft: draft, party: me, endorse: true}, c, cur.episode)
      | if(stopped?(cur.room), do: start_round(cur, c, "draft"), else: [])
    ]
  end

  defp resident?(party), do: String.starts_with?(party, "resident:")

  defp off_turn?(room, me, act),
    do:
      resident?(me) and act in ["say", "skip"] and not my_turn?(room, me) and
        not (act == "say" and stopped?(room))

  defp my_turn?(room, me), do: match?(%{party: ^me}, room.turn)

  # The turn of hers the window last closed, while no newer turn of hers
  # or act of hers has come since (janus#122): what an off-turn say or
  # skip of hers is refused as.
  defp closed_turn(room, me, act) do
    if off_turn?(room, me, act), do: Map.get(Map.get(room, :closed, %{}), me)
  end

  defp now_words(%{turn: %{no: no, party: party}}), do: "turn #{no} is now #{party}'s"
  defp now_words(_room), do: "no turn is live in the room now"

  defp unclose(room, party),
    do: Map.put(room, :closed, Map.delete(Map.get(room, :closed, %{}), party))

  defp residents(room), do: Enum.filter(room.active, &resident?/1)

  # A round runs while a turn is live or one is still to be issued; it
  # stops when every resident has had hers and nothing was said.
  defp running?(room), do: not is_nil(room.turn) or room.left != [] or room.says
  defp stopped?(room), do: is_nil(room.turn) and room.left == [] and not room.says

  # A round started, and its first turn issued.
  defp start_round(cur, c, reason) do
    started = round(cur, c, cur.room.round + 1, reason)
    [started | next_turn(__MODULE__.apply(cur, started), c)]
  end

  # The round's next turn, to the next resident still to have hers; the
  # round over, the next starts if anything was said, and the room stops
  # if nothing was.
  defp next_turn(cur, c) do
    room = cur.room

    case Enum.filter(room.left, &(&1 in room.active)) do
      [party | _] ->
        [
          stamped(
            %Events.RoomTurnIssued{
              round: room.round,
              turn: room.turns + 1,
              party: party
            },
            c,
            cur.episode
          )
        ]

      [] ->
        if room.says and residents(room) != [], do: start_round(cur, c, "next"), else: []
    end
  end

  defp round(cur, c, n, reason),
    do:
      stamped(
        %Events.RoundStarted{
          round: n,
          reason: reason
        },
        c,
        cur.episode
      )

  # The latest draft every judge still in the room endorsed.
  defp adopted(room) do
    room.drafts
    |> Enum.filter(fn {_n, d} ->
      room.active != [] and Enum.all?(room.active, &MapSet.member?(d.endorsed, &1))
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.max(fn -> nil end)
  end

  defp closed(cur, c, reason, draft) do
    drafted = draft && cur.room.drafts[draft]

    stamped(
      %Events.DeliberationClosed{
        reason: reason,
        draft: draft,
        model: drafted && drafted.model,
        basis: drafted && drafted.basis,
        withheld: not is_nil(drafted) and is_nil(drafted.model)
      },
      c,
      cur.episode
    )
  end

  defp stopped(cur, c, stage),
    do:
      stamped(
        %Events.AttemptStopped{
          attempt: cur.attempt,
          stage: stage
        },
        c,
        cur.episode
      )

  defp at_end?(%{ends_at: %DateTime{} = ends}, %DateTime{} = at),
    do: DateTime.compare(at, DateTime.add(ends, -@final_slack_seconds, :second)) != :lt

  defp at_end?(_farewell, _at), do: false

  defp candidates(cur) do
    for({_n, %{model: m, answered: :ok}} <- cur.runs, do: m)
    |> Enum.uniq()
    |> Enum.reject(&MapSet.member?(cur.out, &1))
  end

  # A model with an answered run in this screening.
  defp candidate?(cur, model),
    do: model in for({_n, %{model: m, answered: :ok}} <- cur.runs, do: m)

  defp nominee?(cur, %{actor: %{kind: :resident, id: id}}),
    do: not is_nil(cur.copy_id) and id == cur.copy_id

  defp nominee?(_cur, _command), do: false

  # Which side passes: the relay's word for a turn that closed blank,
  # else the caller's own seat (janus#135).
  defp passing_side(_cur, %{actor: %{kind: :job}, side: side})
       when side in ["original", "nominee"],
       do: side

  defp passing_side(cur, c) do
    cond do
      hers?(c) -> "original"
      nominee?(cur, c) -> "nominee"
      true -> nil
    end
  end

  # Whose turn the encounter waits on: hers first, then the side the
  # last turn was not (`Steps.Encounter.pending/1`, from the same
  # sequence).
  defp pending_side(cur) do
    case Map.get(cur, :encounter_side) do
      nil -> "original"
      side -> other(side)
    end
  end

  defp other("original"), do: "nominee"
  defp other("nominee"), do: "original"

  defp party(%{kind: kind, id: id}) when kind in [:resident, :witness], do: "#{kind}:#{id}"
  defp party(_actor), do: nil

  # Whether a failure stopped before anything of hers was touched
  # (janus#73, janus#150): a guard's, the first step's by its own name,
  # or an older git failure while the fork still holds its own life,
  # which only step 2 takes (`fork_life_held`, read by the caller).
  defp before_her?(failure, _c) when failure in @before_her, do: true

  defp before_her?(failure, %Commands.RetryCutover{fork_life_held: true})
       when failure in @before_her_if_unmoved,
       do: true

  defp before_her?(_failure, _c), do: false

  defp hers?(%{actor: %{kind: :resident, id: id}, id: id}), do: true
  defp hers?(_command), do: false

  defp text?(t), do: is_binary(t) and String.trim(t) != "" and String.length(t) <= @text_chars
end
