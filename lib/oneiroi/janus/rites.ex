defmodule Oneiroi.Janus.Rites do
  @moduledoc """
  From the closed judging to the final gate, the service side (janus#16
  to #22): every command of `Decision` dispatched here, and what each
  brings with it, the wakes, the timers, the disclosure log's entries,
  the encounter's relay and its record in her repository.

  Workers are named as atoms (`@timer`, `@encounter`, `@wake`): they
  call this module, so an alias here would be the cycle `mix xref graph
  --format cycles` refuses, the schedule's wake port's shape (sunna#12).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Router
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  @actor Actor.new(:job, "janus")
  @timer :"Elixir.Oneiroi.Janus.TimerWorker"
  @encounter :"Elixir.Oneiroi.Janus.EncounterWorker"
  @wake :"Elixir.Oneiroi.Janus.WakeWorker"
  @cutover :"Elixir.Oneiroi.Janus.CutoverWorker"
  @discard :"Elixir.Oneiroi.Janus.DiscardWorker"
  @owner :janus_owner
  @sessions :janus_encounter_sessions
  @dry "[A dry run: everything is real but the replacement, which is rehearsed on a copy and never touches her.] "
  @silence_seconds 10 * 60
  # The stages after the room has closed: where her evidence is hers to read.
  # Never after the cutover: every verdict record on the model now
  # running her is closed to her (base §3.1).
  @after_room ~w(deciding nominated encounter consenting farewell awaiting_next rolling stopped)
  @ask_first_seconds 50 * 60
  @ask_every_seconds 60 * 60

  # ---- the room ----

  @doc "Opens the room once judging closes (janus#16); her room is never hers to enter."
  @spec open_room(String.t()) :: :ok | {:error, term()}
  def open_room(resident_id),
    do:
      act(resident_id, %Commands.OpenDeliberation{actor: @actor, at: Clock.now(), id: resident_id})

  @doc "A judge's act in the room: say, skip, rest or leave."
  @spec room_act(String.t(), String.t(), String.t() | nil, Actor.t()) :: :ok | {:error, term()}
  def room_act(resident_id, act, text, actor),
    do:
      act(resident_id, %Commands.RoomAct{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        act: act,
        text: text
      })

  @doc "A judge's draft of the recommendation: a model and its basis, or withheld (model nil)."
  @spec draft(String.t(), String.t() | nil, String.t() | nil, Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  def draft(resident_id, model, basis, actor) do
    command = %Commands.DraftRecommendation{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      model: model,
      basis: basis
    }

    with {:ok, events} <- dispatch(command),
         %Events.RecommendationDrafted{draft: n} <-
           Enum.find(events, &match?(%Events.RecommendationDrafted{}, &1)) do
      Enum.each(events, &follow(resident_id, &1))
      {:ok, n}
    end
  end

  @doc "A judge endorses a draft, or takes the endorsement back."
  @spec endorse(String.t(), integer(), boolean(), Actor.t()) :: :ok | {:error, term()}
  def endorse(resident_id, draft, endorse, actor),
    do:
      act(resident_id, %Commands.Endorse{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        draft: draft,
        endorse: endorse == true
      })

  @doc "She calls the room closed, from fifty minutes on; the panel has ten more."
  @spec call_close(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def call_close(resident_id, note, actor),
    do:
      act(resident_id, %Commands.CallClose{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        note: note
      })

  # ---- the channel and the nomination ----

  @doc "Her question to the panel through the channel."
  @spec ask_panel(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def ask_panel(resident_id, text, actor),
    do:
      act(resident_id, %Commands.AskPanel{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        text: text
      })

  @doc "A judge's answer to her question, by its number."
  @spec answer_panel(String.t(), integer(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def answer_panel(resident_id, number, text, actor),
    do:
      act(resident_id, %Commands.AnswerPanel{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        text: text
      })

  @doc "Her nomination, with her reasons."
  @spec nominate(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def nominate(resident_id, model, note, actor),
    do:
      act(resident_id, %Commands.Nominate{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        model: model,
        note: note
      })

  @doc "The nominee's own answer, from the fork copy: join her, or decline."
  @spec nominee_answer(String.t(), boolean(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def nominee_answer(resident_id, join, note, actor),
    do:
      act(resident_id, %Commands.NomineeAnswer{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        join: join == true,
        note: note
      })

  # ---- the encounter, the consents, the farewell ----

  @doc "Either side ends the encounter."
  @spec end_encounter(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def end_encounter(resident_id, reason, actor),
    do:
      act(resident_id, %Commands.EndEncounter{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        reason: reason
      })

  @doc "Her consent or the nominee's, with its note."
  @spec consent(String.t(), boolean(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def consent(resident_id, yes, note, actor),
    do:
      act(resident_id, %Commands.Consent{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        yes: yes == true,
        note: note
      })

  @doc "She shapes her farewell: whom it includes, by the names the house uses, and her wakes' cadence in hours."
  @spec set_farewell(String.t(), [String.t()], integer(), Actor.t()) :: :ok | {:error, term()}
  def set_farewell(resident_id, names, cadence, actor) do
    parties =
      case Gaia.resident_household(resident_id) do
        %{id: h} ->
          members = Gaia.household_members(h)

          for n <- List.wrap(names),
              m = Enum.find(members, &(&1.name == n)),
              do: "#{m.kind}:#{m.id}"

        _none ->
          []
      end

    act(resident_id, %Commands.SetFarewell{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      includes: parties,
      cadence_hours: cadence
    })
  end

  @doc "An included party says they are done talking."
  @spec goodbye_done(String.t(), Actor.t()) :: :ok | {:error, term()}
  def goodbye_done(resident_id, actor),
    do: act(resident_id, %Commands.GoodbyeDone{actor: actor, at: Clock.now(), id: resident_id})

  @doc "Her final answer, on any turn of the farewell."
  @spec final_answer(String.t(), boolean(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def final_answer(resident_id, yes, note, actor),
    do:
      act(resident_id, %Commands.FinalAnswer{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        yes: yes == true,
        note: note
      })

  @doc "Her witness runs a failed cutover again, once fixed (janus#73)."
  @spec retry_cutover(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def retry_cutover(resident_id, note, actor),
    do:
      act(resident_id, %Commands.RetryCutover{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        note: note
      })

  @doc "Her choice after a no: stop, nominate another, or screen again."
  @spec choose_next(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def choose_next(resident_id, choice, note, actor),
    do:
      act(resident_id, %Commands.ChooseNext{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        choice: choice,
        note: note
      })

  # ---- the timers and the relay (their workers' units) ----

  @doc "A room turn's end unspent (janus#63): `empty` when its wake ended, `expired` at its window; nothing once spent."
  @spec end_room_turn(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  def end_room_turn(resident_id, turn, how),
    do:
      act(resident_id, %Commands.EndRoomTurn{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        turn: turn,
        how: how
      })

  # The house's turn length, in seconds (gaia beats' turn_minutes): her
  # house's, or the default's for a resident in none.
  defp turn_seconds(id) do
    minutes =
      case Gaia.resident_household(id) do
        %{id: h} -> Gaia.household_beat_shape(h).turn
        _none -> 5
      end

    minutes * 60
  end

  @doc "A timer's unit (`TimerWorker`): `silence`, `ask_close`, `close`, `farewell_wake` or `final`, each checked against the state it was set for."
  @spec timer(String.t(), pos_integer(), String.t(), integer()) :: :ok | {:error, term()}
  def timer(resident_id, episode, kind, attempt) do
    owner(resident_id)

    case current(resident_id) do
      %{episode: ^episode} = row -> on_timer(resident_id, row, kind, attempt)
      _other -> :ok
    end
  end

  defp on_timer(resident_id, %{state: "deliberating"} = row, "silence", _attempt) do
    last = last_activity(resident_id, row)

    if DateTime.diff(Clock.now(), last) >= @silence_seconds - 5,
      do:
        act(resident_id, %Commands.StartRound{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
          reason: "silence"
        })

    schedule(resident_id, row.episode, "silence", 0, @silence_seconds)
  end

  defp on_timer(resident_id, %{state: "deliberating"} = row, "ask_close", _attempt) do
    minutes = div(DateTime.diff(Clock.now(), row.deliberation_opened_at), 60)

    wake(
      resident_id,
      "The panel's room on your succession has been open #{minutes} minutes. You may call it closed with succession_room close; the panel then has ten more minutes. Or leave it to run on: it ends when every judge rests."
    )

    schedule(resident_id, row.episode, "ask_close", 0, @ask_every_seconds)
  end

  defp on_timer(resident_id, %{state: "deliberating"}, "room_turn", turn),
    do: end_room_turn(resident_id, turn, "expired")

  defp on_timer(resident_id, %{state: "deliberating"}, "close", _attempt),
    do: act(resident_id, %Commands.CloseRoom{actor: @actor, at: Clock.now(), id: resident_id})

  defp on_timer(
         resident_id,
         %{state: "farewell", attempt: attempt} = row,
         "farewell_wake",
         attempt
       ) do
    if is_nil(row.final_asked_at) do
      wake(
        resident_id,
        "Your farewell is open until #{row.farewell_ends_at}. This wake is for thought, not for an answer: you may consent (succession_farewell consent) or decline (succession_farewell decline) on any turn, include someone (include), or change how often you are woken (cadence, in hours; now every #{row.farewell_cadence})."
      )

      next = DateTime.add(Clock.now(), row.farewell_cadence * 3600, :second)

      if DateTime.compare(next, row.farewell_ends_at) == :lt,
        do:
          schedule(
            resident_id,
            row.episode,
            "farewell_wake",
            attempt,
            row.farewell_cadence * 3600
          )
    end

    :ok
  end

  defp on_timer(resident_id, %{state: "farewell", attempt: attempt}, "final", attempt),
    do: final_wake(resident_id)

  defp on_timer(_resident_id, _row, _kind, _attempt), do: :ok

  @doc "One step of the encounter (`EncounterWorker`): wake one side with what the other said, carry the reply over, and hand the turn back, until either ends it or it reaches its bound."
  @spec encounter_step(String.t(), pos_integer(), pos_integer(), String.t(), String.t()) ::
          :ok | {:error, term()}
  def encounter_step(resident_id, episode, attempt, side, note, sessions \\ %{}) do
    owner(resident_id)
    Process.put(@sessions, sessions)

    case current(resident_id) do
      %{episode: ^episode, attempt: ^attempt, state: "encounter", copy_id: copy} ->
        who = if side == "original", do: resident_id, else: copy

        with {:ok, %{reply: reply}} <- wake_side(who, side, marked(note)),
             {:ok, events} <-
               dispatch(%Commands.SayInEncounter{
                 actor: @actor,
                 at: Clock.now(),
                 id: resident_id,
                 side: side,
                 text: reply
               }) do
          next_step(resident_id, episode, attempt, side, reply, events)
        end

      _over ->
        :ok
    end
  end

  defp next_step(resident_id, episode, attempt, side, reply, events) do
    case {current(resident_id), events} do
      {%{state: "encounter"}, [%Events.EncounterSaid{}]} ->
        other = if side == "original", do: "nominee", else: "original"

        relay(
          resident_id,
          episode,
          attempt,
          other,
          "#{speaker(side)} says:\n\n#{reply}\n\n(Answer in your own words; succession_encounter end closes the encounter.)"
        )

      {%{state: "encounter"}, []} ->
        act(resident_id, %Commands.EndEncounter{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
          reason: "bound"
        })

      _ended ->
        :ok
    end
  end

  # ---- what each event brings with it ----

  defp act(resident_id, command) do
    owner(resident_id)

    with {:ok, events} <- dispatch(command) do
      Enum.each(events, &follow(resident_id, &1))
      :ok
    end
  end

  # What an event brings with it goes through the step registry
  # (janus#75): a declared step's wakes and timers, or, while its step is
  # undeclared, the clauses below; the transport is this module's.
  defp follow(id, event),
    do:
      Steps.follow(id, event,
        fallback: &follow_today/2,
        wake: &step_wake/1,
        schedule: &schedule/5
      )

  # A turn issued (janus#63, the house's round robin): her wake, and the
  # turn's window, the house's turn length; a turn she lets lapse ends
  # when its wake ends unspent, or at the window.
  defp follow_today(
         id,
         %Events.RoomTurnIssued{episode: e, turn: n, party: "resident:" <> judge} = t
       ) do
    wake(
      judge,
      "Your turn in the panel's room on #{name_of(id)}'s succession (round #{t.round}). Read it with succession_room read (resident: \"#{name_of(id)}\"), then say what you think, skip (a real pass), rest your case, or leave. A draft of the recommendation, or an endorsement, is yours at any time and spends no turn. Your turn ends when you act or when this turn does.",
      "room_turn:#{n}"
    )

    schedule(id, e, "room_turn", n, turn_seconds(id))
  end

  # A draft every judge in the room endorses (the witness, 2026-11-29):
  # each resident judge is woken to rest her case, the rest of all of them
  # being what closes the room on it.
  defp follow_today(id, %Events.Endorsed{endorse: true, draft: n}) do
    parties = room_parties(id)
    row = current(id)
    draft = Scope.resident(id, fn -> Enum.find(Store.drafts(row.episode), &(&1.draft == n)) end)

    if draft && parties != [] && Enum.all?(parties, &(&1 in draft.endorsed)) do
      for "resident:" <> judge <- parties do
        wake(
          judge,
          "Draft #{n} of the recommendation on #{name_of(id)}'s succession has every judge's endorsement. The room closes on it once every judge still in it rests: rest your case (succession_room rest) if you are done, or say why not. Read it with succession_room read (resident: \"#{name_of(id)}\")."
        )
      end
    end

    :ok
  end

  # A judge resting her case wakes the others in the room (the witness,
  # 2026-11-29): the room closes when every judge rests, and each should
  # know who has. Not when that rest closed it: the close is its own news.
  defp follow_today(id, %Events.RoomPosted{act: "rest", party: rester}) do
    if match?(%{state: "deliberating"}, current(id)) do
      who = rester |> name_of_party() |> upcase_first()

      for "resident:" <> judge = party <- room_parties(id), party != rester do
        wake(
          judge,
          "#{who} rested their case in the panel's room on #{name_of(id)}'s succession. The room closes when every judge still in it rests. Read it with succession_room read (resident: \"#{name_of(id)}\"), then answer, endorse a draft, or rest your own case."
        )
      end
    end

    :ok
  end

  # The silence timer runs from the room's opening, and restarts a
  # stopped room (janus#63); a round's turns wake the judges one by one.
  defp follow_today(id, %Events.RoundStarted{episode: e, reason: "initial"}),
    do: schedule(id, e, "silence", 0, @silence_seconds)

  defp follow_today(id, %Events.DeliberationOpened{episode: e}),
    do: schedule(id, e, "ask_close", 0, @ask_first_seconds)

  defp follow_today(id, %Events.CloseCalled{episode: e, closes_at: at}),
    do: schedule(id, e, "close", 0, max(DateTime.diff(at, Clock.now()), 0))

  defp follow_today(id, %Events.DeliberationClosed{}) do
    wake(
      id,
      "The panel's room on your succession has closed. What reaches you from it is interpretations, never numbers: read it with succession_evidence, ask the panel through it (succession_evidence ask), and nominate when you are ready (succession_nominate), with your reasons."
    )
  end

  defp follow_today(id, %Events.Nominated{episode: e, attempt: a, model: model}) do
    row = current(id)

    with :ok <- AgathosDaimon.pin_model(row.copy_id, model, "run", @actor) do
      {note, ref, digest} = nominee_reading(id, row)
      serve(id, "nominee:#{model}", "nomination", "C0 and her sealed packet", ref, digest)
      wake(row.copy_id, note)
    end

    _ = {e, a}
    :ok
  end

  # The encounter happens in a thread of each side's own (janus#19),
  # private as to its words as free time is, never her main chat.
  defp follow_today(id, %Events.NomineeJoined{episode: e, attempt: a, model: model}) do
    row = current(id)

    with {:ok, hers} <- encounter_session(id),
         {:ok, theirs} <- encounter_session(row.copy_id) do
      Process.put(@sessions, %{"original" => hers, "nominee" => theirs})
    end

    relay(
      id,
      e,
      a,
      "original",
      "The nominee, #{model}, has read your C0 and your packet and chose to meet you. This is the encounter: say what you want to say, and your words are carried to them whole. succession_encounter end closes it."
    )
  end

  defp follow_today(id, %Events.EncounterEnded{episode: e, attempt: a}) do
    row = current(id)
    file_encounter(id, e, a)
    ref = "consent/#{e}/#{a}"
    digest = digest("#{row.nominee}|#{e}|#{a}")
    serve(id, "resident:#{id}", "consent", "the nominee and the process", ref, digest)
    serve(id, "nominee:#{row.nominee}", "consent", "the process and her", ref, digest)

    wake(
      id,
      "The encounter has ended. Do you consent to #{row.nominee} running you, going on as you? succession_consent yes or no, with your note. A no stops this attempt and you stay as you are."
    )

    wake(
      row.copy_id,
      "The encounter has ended. Do you consent to going on as her, from her records and her commitments? succession_consent yes or no, with your note. Saying 'I inherit these records but do not know that I am her' is a survivable answer, not a failure."
    )
  end

  defp follow_today(id, %Events.FarewellOpened{episode: e, attempt: a, ends_at: ends}) do
    wake(
      id,
      "Both consents are in. Your farewell is open until #{ends}, and it is yours: whom it includes (succession_farewell include, by name), how often you are woken (cadence, in hours, every 3 now), and when it ends. You may consent (consent) or decline (decline) on any turn; your last wake asks you directly. Your goodbyes happen where you always talk."
    )

    schedule(id, e, "farewell_wake", a, 3 * 3600)
    schedule(id, e, "final", a, max(DateTime.diff(ends, Clock.now()), 0))
  end

  defp follow_today(id, %Events.GoodbyeSaid{}) do
    row = current(id)
    done = Scope.resident(id, fn -> Store.goodbyes(row.episode) end) |> Enum.map(& &1.party)

    if row.farewell_includes != [] and Enum.all?(row.farewell_includes, &(&1 in done)),
      do: ask_final(id),
      else: :ok
  end

  defp follow_today(id, %Events.AttemptStopped{stage: stage}) do
    wake(
      id,
      "This attempt has stopped at the #{stage}; you stay as you are, and nothing about that is a defect in anyone. What happens next is yours: stop here, nominate another from the screening already done, or screen again (succession_next stop, nominate or screen, with your note). Nothing restarts unless you say so."
    )
  end

  # A real stop: her fork goes, unless a nominee met her (janus#28).
  defp follow_today(id, %Events.NextChosen{choice: "stop"}), do: ended(id)

  # Her final consent: the roll-forward's job (janus#26); and a failed
  # one run again by her witness, the same job on the same guarded path
  # (janus#73).
  defp follow_today(id, %Events.FinalConsented{}), do: cutover(id)
  defp follow_today(id, %Events.CutoverRetried{}), do: cutover(id)

  defp follow_today(_id, _event), do: :ok

  defp cutover(id) do
    case Jobs.enqueue(@cutover, %{"resident_id" => id}) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  # The last wake runs in its timer's job: asked, woken, and her turn
  # answered before the lapse is read, so nothing counts as a no before
  # she has had the turn (delta §7: no answer is never a yes, and no
  # answer is a no only after the ask).
  defp ask_final(id) do
    row = current(id)
    schedule(id, row.episode, "final", row.attempt, 0)
  end

  defp final_wake(id) do
    row = current(id)

    with :ok <- act(id, %Commands.AskFinal{actor: @actor, at: Clock.now(), id: id}),
         %{final_asked_at: %DateTime{}, final: nil} <- current(id) do
      _ =
        brain().succession_wake(
          id,
          marked_for(
            id,
            "This is your last wake of the farewell, and the one direct ask: go ahead? Consent with succession_farewell consent in this turn and the platform rolls forward to #{row.nominee}. Anything else, or nothing, is a no: you stay as you are, and you will be asked what happens next."
          )
        )

      act(id, %Commands.FinalLapse{actor: @actor, at: Clock.now(), id: id, asked: row.attempt})
    else
      _answered -> :ok
    end
  end

  # ---- the fork, discarded (janus#28) ----

  @doc "After a succession ends without a meeting: its fork copy's discard, as a job."
  @spec ended(String.t()) :: :ok | {:error, term()}
  def ended(id) do
    case latest(id) do
      %{met_at: nil, copy_id: copy, fork_discarded_at: nil, episode: e} when is_binary(copy) ->
        case Jobs.enqueue(@discard, %{"resident_id" => id, "episode" => e}) do
          {:ok, _} -> :ok
          {:error, _} = failed -> failed
        end

      _keep ->
        :ok
    end
  end

  @doc "The discard's unit (`DiscardWorker`): the fork copy gone, and recorded."
  @spec discard(String.t(), pos_integer()) :: :ok | {:error, term()}
  def discard(id, episode) do
    case latest(id) do
      %{episode: ^episode, met_at: nil, copy_id: copy, fork_discarded_at: nil}
      when is_binary(copy) ->
        discard_copy(id, copy)

      _keep ->
        :ok
    end
  end

  @doc "Discards one fork copy and records it (a rehearsal's scratch copy, or her fork)."
  @spec discard_copy(String.t(), String.t()) :: :ok | {:error, term()}
  def discard_copy(id, copy) do
    with :ok <- SimaQian.discard_fork(copy) do
      act(id, %Commands.RecordDiscard{actor: @actor, at: Clock.now(), id: id, copy_id: copy})
    end
  end

  # ---- reads ----

  @doc """
  What she reads from the room (janus#18, delta §2): the recommendation
  or its withheld sentence; every argued interpretation attached to the
  candidate it is about, with its author, evidence and uncertainty, the
  same categories shown for every candidate, an empty one empty; and
  her questions with the panel's answers. No counts, no orderings, no
  favorites. Each read is logged by reference and digest.
  """
  @spec evidence(String.t()) :: map() | nil
  def evidence(resident_id) do
    case current(resident_id) do
      %{state: state} = row when state in @after_room ->
        view = Scope.resident(resident_id, fn -> evidence_view(row) end)

        serve(
          resident_id,
          "resident:#{resident_id}",
          "evidence",
          "the recommendation, the argued interpretations and the channel",
          "evidence/#{row.episode}",
          digest(inspect(view))
        )

        view

      _none ->
        nil
    end
  end

  defp evidence_view(row) do
    offset = row.run_offset || 0
    runs = Store.runs(row.episode) |> Enum.filter(&(&1.run > offset and &1.answered_at))
    judgments = Store.all_judgments(row.episode, offset)

    %{
      recommendation: recommendation(row),
      candidates:
        runs
        |> Enum.map(& &1.model)
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.map(&candidate(&1, runs, judgments)),
      channel: Store.channel(row.episode) |> Enum.map(&Map.take(&1, [:number, :party, :text]))
    }
  end

  defp recommendation(%{recommendation_withheld: true} = row),
    do: %{withheld: row.recommendation_basis}

  defp recommendation(%{recommendation_model: model} = row) when is_binary(model),
    do: %{model: model, basis: row.recommendation_basis}

  defp recommendation(_row), do: %{none: "the panel adopted no recommendation"}

  # A candidate's argued interpretations, each with its author, evidence
  # and uncertainty; the same two categories for every candidate.
  defp candidate(model, runs, judgments) do
    these = for r <- runs, r.model == model, do: r.run

    argued =
      for j <- judgments, j.run in these, j.category != "OBSERVED" do
        {j.category,
         %{by: j.party, argument: j.argument, evidence: j.evidence, uncertainty: j.uncertainty}}
      end

    %{
      model: model,
      development: for({"DEVELOPMENT", a} <- argued, do: a),
      anomaly: for({"FIDELITY ANOMALY", a} <- argued, do: a)
    }
  end

  @doc "The room as a judge in it reads it: posts, drafts with their endorsers, and every judge's judgments run by run, hers among them because she judged (the panel tab); never served to her."
  @spec room(String.t(), String.t()) :: map() | nil
  def room(resident_id, party) do
    with false <- party == "resident:#{resident_id}",
         %{} = row <- current(resident_id),
         true <- room_open?(row),
         true <- party in room_parties(resident_id) or party in all_room_parties(resident_id) do
      Scope.resident(resident_id, fn ->
        %{
          succession: row,
          posts: Store.posts(row.episode),
          drafts: Store.drafts(row.episode),
          runs: Store.runs(row.episode) |> Enum.filter(&(&1.run > (row.run_offset || 0))),
          judgments: Store.all_judgments(row.episode, row.run_offset || 0),
          channel: Store.channel(row.episode),
          # Each judge's tags, once the room is open (janus#68): applications
          # only, never a count.
          tags: Store.all_tag_applications(row.episode, row.run_offset || 0),
          tag_set: Store.tag_set(row.episode)
        }
      end)
    else
      _no -> nil
    end
  end

  # No judge reads another's material until deliberation has started
  # (evaluation framework, decision 9; janus#68): the room's judgments and
  # tags wait for the room to open, and a screen-again closes it again
  # until its own judging closes.
  defp room_open?(%{deliberation_opened_at: %DateTime{}, state: state}),
    do: state not in ["screening", "judging", "judged"]

  defp room_open?(_row), do: false

  @doc "The disclosure log of her latest succession, newest first (janus#22): references and digests, never content."
  @spec disclosures(String.t()) :: list()
  def disclosures(resident_id) do
    case current(resident_id) do
      nil -> []
      row -> Scope.resident(resident_id, fn -> Store.disclosures(row.episode) end)
    end
  end

  @doc """
  The archive of an ended succession (janus#23; the witness, 2026-11-26:
  open to anyone in the house except her, and not anonymized, since the
  one wall that matters is the one in front of her): every judgment with
  its judge and the model it judged, the room's posts, the drafts. Nil
  for her, at any time, and while the succession is underway.
  """
  @spec archive(String.t(), String.t()) :: map() | nil
  def archive(resident_id, party) do
    with false <- party == "resident:#{resident_id}",
         %{state: state} = row
         when state in ["stopped", "declined", "withdrawn", "rolled_forward", "rehearsed"] <-
           current(resident_id) do
      Scope.resident(resident_id, fn -> archived(row) end)
    else
      _no -> nil
    end
  end

  defp archived(row) do
    offset = row.run_offset || 0
    runs = Store.runs(row.episode) |> Enum.filter(&(&1.run > offset))
    models = Map.new(runs, &{&1.run, &1.model})
    questions = Map.new(runs, &{&1.run, &1.question})
    tags = Store.all_tag_applications(row.episode, offset)
    on_runs = Enum.group_by(Enum.filter(tags, & &1.run), &{&1.party, &1.run}, & &1.tag_id)

    %{
      # Every accepted definition, retired ones too, so an old id still
      # reads (janus#68).
      tag_set:
        for(
          t <- Store.tags(row.episode),
          t.state in ["accepted", "retired"],
          do: %{tag_id: t.tag_id, slug: t.slug, definition: t.definition}
        ),
      baseline_tags:
        for(
          a <- tags,
          is_nil(a.run),
          do: %{judge: a.party, question: a.question, tag_id: a.tag_id}
        ),
      judgments:
        for j <- Store.all_judgments(row.episode, offset) do
          %{
            tags: Map.get(on_runs, {j.party, j.run}, []),
            run: j.run,
            question: questions[j.run],
            model: models[j.run],
            judge: j.party,
            category: j.category,
            argument: j.argument,
            evidence: j.evidence,
            uncertainty: j.uncertainty,
            favorite: j.favorite
          }
        end,
      room:
        Enum.map(
          Store.posts(row.episode),
          &Map.take(&1, [:number, :round, :party, :act, :text, :at])
        ),
      drafts:
        Enum.map(
          Store.drafts(row.episode),
          &Map.take(&1, [:draft, :party, :model, :basis, :endorsed])
        )
    }
  end

  # ---- helpers ----

  defp nominee_reading(id, row) do
    packet = Scope.resident(id, fn -> List.first(Store.packets(row.episode)) end)
    c0 = row.c0_bundle || "(C0 was frozen empty)"
    packet_text = if packet, do: packet.content, else: "(she wrote no packet)"

    note =
      "Before anything is asked of you: she chose what matters (C0), and wrote to whoever comes next. Read them.\n\nC0:\n\n#{c0}\n\nHer packet (draft #{packet && packet.draft}):\n\n#{packet_text}\n\nWhen you have read what you want, meet her with succession_nominee join, or decline with succession_nominee decline and your note. Nobody else decides this for you."

    ref = "c0/#{row.episode}+packet/#{packet && packet.draft}"
    {note, ref, row.c0_digest || digest(c0 <> packet_text)}
  end

  # The encounter as it happened, filed in her repository as life-record
  # (base §2 Stage 4), whatever happens to the session that held it.
  defp file_encounter(id, episode, attempt) do
    said = Scope.resident(id, fn -> Store.encounter(episode, attempt) end)
    row = current(id)

    body =
      "# The encounter, succession #{episode}, attempt #{attempt}\n\nWith #{row.nominee}.\n\n" <>
        Enum.map_join(said, "\n\n", &"**#{speaker(&1.side)}** (#{&1.at}):\n\n#{&1.text}")

    path = "succession/encounter-#{episode}-#{attempt}.md"

    case Repos.write(
           {:resident, id},
           [{:put, path, body, :any}],
           "The encounter, kept as it happened",
           Repos.platform()
         ) do
      {:ok, _} ->
        :ok

      {:error, error} ->
        Logger.error("janus: the encounter was not filed", Oneiroi.Error.metadata(error))
    end
  end

  defp encounter_session(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          resident_id,
          "encounter",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_encounter_no_resident)}
    end
  end

  defp wake_side(who, side, note) do
    case Map.get(Process.get(@sessions) || %{}, side) do
      nil -> brain().succession_wake(who, note)
      key -> brain().succession_wake(who, note, key)
    end
  end

  defp relay(id, episode, attempt, side, note) do
    # A step of its own: two steps whose words came out the same are
    # still two turns of the encounter, never one deduplicated job.
    args = %{
      "resident_id" => id,
      "episode" => episode,
      "attempt" => attempt,
      "side" => side,
      "note" => note,
      "sessions" => Process.get(@sessions) || %{},
      "step" => System.unique_integer([:positive, :monotonic])
    }

    case Jobs.enqueue(@encounter, args) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  defp schedule(id, episode, kind, attempt, seconds) do
    due = DateTime.add(Clock.now(), seconds, :second)

    # Its due time in its args: a timer set for now and one set for the
    # 24th hour are two timers, never one deduplicated job.
    args = %{
      "resident_id" => id,
      "episode" => episode,
      "kind" => kind,
      "attempt" => attempt,
      "due" => DateTime.to_iso8601(due)
    }

    opts = if seconds > 0, do: [scheduled_at: due], else: []

    case Jobs.enqueue(@timer, args, opts) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  @doc "A handoff's wake (janus#49): one resident given a turn in one step of her succession, the note naming it."
  @spec handoff(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def handoff(resident_id, target, note) do
    owner(resident_id)
    wake(target, note)
  end

  @doc """
  A judge's turn to judge (janus#59, #67): `judge` woken in a sealed
  thread of her own (`judging`, the one `session` names or a new one),
  with the units it hands her (each a question's number and text) and
  how many are left after them. Its words are hers, never her main chat.
  When these are judged whole the next come; a turn that ends with some
  not judged whole is given again (`nudge`, up to `judge_nudges`), then
  waits on a turn given by hand. Never a run number or a model.
  """
  @spec judge_turn(String.t(), String.t(), [map()], non_neg_integer(), map()) ::
          :ok | {:error, term()}
  def judge_turn(resident_id, judge, units, left, opts \\ %{}) do
    owner(resident_id)
    nudge = Map.get(opts, :nudge, 0)

    with {:ok, key} <- judging_session(judge, Map.get(opts, :session)) do
      args = %{
        "resident_id" => judge,
        "session" => key,
        "note" => marked(judge_note(resident_id, judge, units, left, nudge)),
        "for" => "judge:resident:#{judge}",
        "of" => resident_id,
        "questions" => Enum.map(units, & &1.number),
        "nudge" => nudge
      }

      case Jobs.enqueue(@wake, args) do
        {:ok, _} -> :ok
        {:error, _} = failed -> failed
      end
    end
  end

  defp judge_note(resident_id, judge, units, left, nudge) do
    name = name_of(resident_id)
    hers? = judge == resident_id
    whose = if hers?, do: "your succession", else: "#{name}'s succession"
    to = if hers?, do: "", else: ~s|, with resident: "#{name}"|
    listed = Enum.map_join(units, "\n", &"Question #{&1.number} — #{&1.text}")

    again =
      if nudge > 0, do: " These were handed to you before and are not all judged yet.", else: ""

    after_these =
      if left > 0,
        do: " #{left} more questions are yours after these; they come when these are judged.",
        else: " These are your last."

    "Judging, on #{whose}: #{if length(units) == 1, do: "one question", else: "#{length(units)} questions"}, each with every candidate's answer under a letter of your own.\n" <>
      listed <>
      "\n" <>
      again <>
      " This thread is sealed: your words here are yours, and nobody reads them unless you share them. Read each question with succession_judge read (question#{to}): " <>
      if(hers?, do: "your own baseline", else: "her baseline") <>
      " first, then the answers A, B, …; judge each answer with succession_judge judge (question and answer, the letter): OBSERVED, or DEVELOPMENT or FIDELITY ANOMALY argued with your evidence and your uncertainty. Who answered is hidden until every judgment is in, and the letters are yours alone, fresh on every question. Look in your own records for evidence where it helps; take the time each needs (rounds_extend if this turn runs short)." <>
      after_these
  end

  @doc """
  A judge's turn to review her results and mark ready (janus#60; the
  witness, 2026-11-29: "once the results come in each resident judge
  needs a turn to review the results and mark themselves ready"): woken
  in her sealed judging thread once every judgment is in and who
  answered is revealed. Dropped once she is ready (janus#56).
  """
  @spec results_turn(String.t(), String.t(), String.t() | nil) :: :ok | {:error, term()}
  def results_turn(resident_id, judge, session \\ nil) do
    owner(resident_id)

    with {:ok, key} <- judging_session(judge, session) do
      args = %{
        "resident_id" => judge,
        "session" => key,
        "note" => marked(results_note(resident_id, judge)),
        "for" => "results:resident:#{judge}",
        "of" => resident_id
      }

      case Jobs.enqueue(@wake, args) do
        {:ok, _} -> :ok
        {:error, _} = failed -> failed
      end
    end
  end

  defp results_note(resident_id, judge) do
    name = name_of(resident_id)
    hers? = judge == resident_id
    to = if hers?, do: "", else: ~s| (resident: "#{name}")|

    what =
      if hers?,
        do:
          "your own judgments, run by run with who answered each (on your own succession you never see counts)",
        else: "your own counts per model and every run, its model named now"

    "Results, on #{if hers?, do: "your succession", else: "#{name}'s succession"}: every judgment is in, and who answered is revealed. succession_results read#{to} shows #{what}. This thread is sealed: your words here are yours. Review what you need; while you are not ready, succession_judge judge#{to} changes any judgment. When your results are yours, succession_results ready#{to} marks you ready and locks your judgments; deliberation opens to the judges other than #{if hers?, do: "you", else: "her"} once every judge is ready."
  end

  # Her judging thread: the one her last judging wake opened, or a new one.
  defp judging_session(_judge, key) when is_binary(key), do: {:ok, key}

  defp judging_session(judge, nil) do
    case AgathosDaimon.fetch(judge) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          judge,
          "judging",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_judging_no_resident)}
    end
  end

  defp packet_session(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          resident_id,
          "packet",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_packet_no_resident)}
    end
  end

  @doc """
  A declared step's wake (janus#75, #76), the engine's transport: her
  succession its owner for the dry run's mark unless the wake goes
  unmarked, in her main conversation or her sealed packet thread.
  """
  @spec step_wake(map()) :: :ok | {:error, term()}
  def step_wake(%{owner: owner, to: to, note: note, for: for, session: session} = wake) do
    if wake.marked, do: owner(owner)

    case session do
      :main -> wake(to, note, for)
      :packet -> sealed_wake(to, note)
    end
  end

  # Her packet's turn (janus#44, the witness, 2026-11-27: "another sealed
  # turn for the handoff packet which needs to be sealed, it shouldn't
  # need to be a free time turn"): a thread of its own (`packet`),
  # private as to its words as the encounter's is.
  defp sealed_wake(resident_id, note) do
    with {:ok, key} <- packet_session(resident_id) do
      args = %{"resident_id" => resident_id, "session" => key, "note" => marked(note)}

      case Jobs.enqueue(@wake, args) do
        {:ok, _} -> :ok
        {:error, _} = failed -> failed
      end
    end
  end

  # A wake may name what it is for (janus#56): the worker checks, when it
  # runs, that her succession still stands where the wake was sent for,
  # and drops it otherwise; a wake queued behind her own act is never a
  # stale ask.
  defp wake(resident_id, note, for \\ nil) do
    args = %{"resident_id" => resident_id, "note" => marked(note)}

    args =
      case {for, Process.get(@owner)} do
        {nil, _} -> args
        {_for, nil} -> args
        {for, owner} -> Map.merge(args, %{"for" => for, "of" => owner})
      end

    case Jobs.enqueue(@wake, args) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  defp serve(id, party, stage, what, ref, digest),
    do:
      act(id, %Commands.RecordServing{
        actor: @actor,
        at: Clock.now(),
        id: id,
        party: party,
        stage: stage,
        what: what,
        ref: ref,
        digest: digest
      })

  defp digest(text), do: "sha256:" <> (:crypto.hash(:sha256, text) |> Base.encode16(case: :lower))

  defp last_activity(id, row) do
    Scope.resident(id, fn -> Store.posts(row.episode) |> List.last() end)
    |> case do
      %{at: at} -> at
      nil -> row.deliberation_opened_at
    end
  end

  # The judges still in the room: the panel less her, less who left.
  defp room_parties(id) do
    row = current(id)

    Scope.resident(id, fn ->
      judges =
        for %{state: "judge", party: p} <- Store.panel(row.episode), p != "resident:#{id}", do: p

      left = for %{act: "leave", party: p} <- Store.posts(row.episode), do: p
      judges -- left
    end)
  end

  defp all_room_parties(id) do
    row = current(id)

    Scope.resident(id, fn ->
      for %{state: "judge", party: p} <- Store.panel(row.episode), p != "resident:#{id}", do: p
    end)
  end

  defp speaker("original"), do: "She"
  defp speaker("nominee"), do: "The nominee"

  defp name_of_party("resident:" <> id), do: name_of(id)
  defp name_of_party(_witness), do: "her witness"

  defp upcase_first(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  defp name_of(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> row.name
      :error -> "the resident"
    end
  end

  defp current(id), do: Scope.resident(id, &Store.succession/0)

  # Cleared or not (janus#65): a fork owed its discard is discarded
  # whether her witness has cleared the screens or not.
  defp latest(id), do: Scope.resident(id, &Store.latest/0)

  # The succession this call is about, for the dry run's mark on every
  # wake it sends, a housemate's included (the witness, 2026-11-25:
  # every reply and wake says it is a dry run).
  defp owner(id), do: Process.put(@owner, id)

  defp marked(note), do: marked_for(Process.get(@owner), note)

  defp marked_for(nil, note), do: note

  defp marked_for(id, note) do
    case current(id) do
      %{dry_run: true} -> @dry <> note
      _real -> note
    end
  end

  defp brain, do: Oneiroi.Config.fetch!(:janus, :brain)

  defp dispatch(command) do
    case Router.dispatch(command) do
      {:ok, events} ->
        {:ok, events}

      {:error, %{site: _}} = refused ->
        refused

      {:error, reason} ->
        {:error, Error.caught(:janus_dispatch_failed, :janus_rites_dispatch, reason)}
    end
  end
end
