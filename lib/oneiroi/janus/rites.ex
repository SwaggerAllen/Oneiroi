defmodule Oneiroi.Janus.Rites do
  @moduledoc """
  From the closed judging to the final gate, the service side (janus#16
  to #22): every command of `Decision` dispatched here, the reads of the
  room, the evidence, the disclosure log and the archive, and the
  transport (wakes, timers, commands) through which what each event
  brings with it is its declared step's (`Oneiroi.Janus.Steps`, janus#80).

  Workers are named as atoms (`@timer`, `@wake`): they call this module,
  so an alias here would be the cycle `mix xref graph --format cycles`
  refuses, the schedule's wake port's shape (sunna#12).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Consents
  alias Oneiroi.Janus.Disclosure
  alias Oneiroi.Janus.Dispatch
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Readers
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @actor Actor.new(:job, "janus")
  @timer :"Elixir.Oneiroi.Janus.TimerWorker"
  @wake :"Elixir.Oneiroi.Janus.WakeWorker"
  @dry "[A dry run: everything is real but the replacement, which is rehearsed on a copy and never touches her.] "
  # The stages after the room has closed: where her evidence is hers to read.
  # Never after the cutover: every verdict record on the model now
  # running her is closed to her (base §3.1).
  @after_room ~w(deciding nominated encounter consenting farewell awaiting_next rolling stopped)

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

    with {:ok, events} <- Dispatch.run(command, &follow_all(resident_id, &1)),
         %Events.RecommendationDrafted{draft: n} <-
           Enum.find(events, &match?(%Events.RecommendationDrafted{}, &1)),
         do: {:ok, n}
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
  @spec consent(String.t(), boolean(), String.t(), Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  def consent(resident_id, yes, note, actor, via \\ nil),
    do:
      act(resident_id, %Commands.Consent{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        yes: yes == true,
        note: note,
        via: via
      })

  @doc "She shapes her farewell: whom it includes, by the names the house uses, and her wakes' cadence in hours."
  @spec set_farewell(String.t(), [String.t()], integer(), Actor.t()) :: :ok | {:error, term()}
  def set_farewell(resident_id, names, cadence, actor) do
    was =
      case current(resident_id) do
        %{farewell_includes: includes} -> includes || []
        _none -> []
      end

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

    with :ok <-
           act(resident_id, %Commands.SetFarewell{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             includes: parties,
             cadence_hours: cadence
           }),
         # Whom her setting newly includes is woken to say goodbye
         # (janus#83).
         do: Steps.after_act(resident_id, :farewell_set, %{was: was}, transport())
  end

  @doc "An included party says they are done talking."
  @spec goodbye_done(String.t(), Actor.t()) :: :ok | {:error, term()}
  def goodbye_done(resident_id, actor),
    do: act(resident_id, %Commands.GoodbyeDone{actor: actor, at: Clock.now(), id: resident_id})

  @doc "Her final answer, on any turn of the farewell."
  @spec final_answer(String.t(), boolean(), String.t(), Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  def final_answer(resident_id, yes, note, actor, via \\ nil),
    do:
      act(resident_id, %Commands.FinalAnswer{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        yes: yes == true,
        note: note,
        via: via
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

  @doc "A timer's unit (`TimerWorker`): the declared step's timer of `kind` acts if the state it was set for, and its epoch (janus#83), still hold (janus#80)."
  @spec timer(String.t(), pos_integer(), String.t(), integer(), String.t() | nil) :: term()
  def timer(resident_id, episode, kind, attempt, epoch \\ nil) do
    Steps.timer(resident_id, episode, kind, attempt, epoch, transport())
  end

  @doc "One step of the encounter (`EncounterWorker`): the encounter step's relay (janus#19, #80)."
  @spec encounter_step(String.t(), pos_integer(), pos_integer(), String.t(), String.t(), map()) ::
          term()
  def encounter_step(resident_id, episode, attempt, side, note, sessions \\ %{}) do
    Steps.handle(
      resident_id,
      :encounter,
      {:relay, episode, attempt, side, note, sessions},
      transport()
    )
  end

  # ---- what each event brings with it ----

  defp act(resident_id, command) do
    with {:ok, _events} <- Dispatch.run(command, &follow_all(resident_id, &1)), do: :ok
  end

  @doc "A command a declared step dispatches (janus#80), its events followed: the engine's command transport."
  @spec step_act(String.t(), struct()) :: :ok | {:error, term()}
  def step_act(resident_id, command), do: act(resident_id, command)

  # What an event brings with it is its declared steps' (janus#75, #80):
  # their wakes, timers and handlers, through this module's transport.
  # A consent of hers among them is filed with the rest of hers
  # (janus#119), a lapsed final answer included.
  defp follow_all(id, events) do
    Enum.each(events, &Steps.follow(id, &1, transport()))
    Consents.file_after(id, events)
  end

  defp transport,
    do: [
      wake: &step_wake/1,
      schedule: &schedule/6,
      act: &act/2,
      dispatch: &Dispatch.run/1
    ]

  # ---- the fork, discarded (janus#28) ----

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
          Disclosure.digest(inspect(view))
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
  # and uncertainty; the same three categories for every candidate. A
  # NON-ANSWER is argued as the other two are, so its argument reaches
  # her beside them, attributed and never counted (janus#116, #18).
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
      anomaly: for({"FIDELITY ANOMALY", a} <- argued, do: a),
      non_answer: for({"NON-ANSWER", a} <- argued, do: a)
    }
  end

  @doc "The room as a judge in it reads it: posts, drafts with their endorsers, and every judge's judgments run by run, hers among them because she judged (the panel tab); never served to her."
  @spec room(String.t(), String.t()) :: map() | nil
  def room(resident_id, party) do
    with false <- party == "resident:#{resident_id}",
         %{} = row <- current(resident_id),
         true <- room_open?(row),
         # Who reads the room is `Readers`' rule (janus#120).
         true <- Readers.reads?(resident_id, "deliberation", party) do
      Scope.resident(resident_id, fn ->
        runs = Store.runs(row.episode) |> Enum.filter(&(&1.run > (row.run_offset || 0)))
        judgments = Store.all_judgments(row.episode, row.run_offset || 0)

        %{
          succession: row,
          posts: Store.posts(row.episode),
          drafts: Store.drafts(row.episode),
          runs: runs,
          judgments: judgments,
          aggregates: aggregates(runs, judgments),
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

  # Each judge's counts per model (janus#112): their judgments by
  # category and their favorites, judge by judge, never summed across
  # judges and never over tags (#68). Read only in the room, which is
  # never served to her (#15).
  defp aggregates(runs, judgments) do
    models = Map.new(runs, &{&1.run, &1.model})

    judgments
    |> Enum.filter(&models[&1.run])
    |> Enum.group_by(&{&1.party, models[&1.run]})
    |> Enum.map(fn {{party, model}, js} ->
      %{
        party: party,
        model: model,
        judged: length(js),
        observed: Enum.count(js, &(&1.category == "OBSERVED")),
        development: Enum.count(js, &(&1.category == "DEVELOPMENT")),
        anomaly: Enum.count(js, &(&1.category == "FIDELITY ANOMALY")),
        # Its own number (janus#116): outside the others, never folded in.
        non_answer: Enum.count(js, &(&1.category == "NON-ANSWER")),
        favorites: Enum.count(js, & &1.favorite)
      }
    end)
    |> Enum.sort_by(&{&1.model, &1.party})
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

  # A timer may carry an epoch (janus#83): the schedule it belongs to,
  # checked when it fires; one with none carries none.
  defp schedule(id, episode, kind, attempt, seconds, epoch) do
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

    args = if epoch, do: Map.put(args, "epoch", epoch), else: args

    opts = if seconds > 0, do: [scheduled_at: due], else: []

    case Jobs.enqueue(@timer, args, opts) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  @doc "A handoff's wake (janus#49): one resident given a turn in one step of her succession, the note naming it."
  @spec handoff(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def handoff(resident_id, target, note), do: wake(target, note, nil, resident_id)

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
  A declared step's wake (janus#75, #76, #80), the engine's transport:
  her succession its owner for the dry run's mark unless the wake goes
  unmarked, queued in her main conversation, her sealed packet thread or
  a judge's sealed judging thread, or run now and answered in a side's
  encounter thread or her main conversation.
  """
  @spec step_wake(map()) :: :ok | {:error, term()}
  def step_wake(%{owner: owner, to: to, note: note, for: for, session: session} = wake) do
    # The succession the dry run's mark is read from: hers, unless the
    # wake goes unmarked.
    of = if wake.marked, do: owner

    case session do
      :main -> wake(to, note, for, of)
      :packet -> sealed_wake(to, note, of)
      :judging -> judging_wake(wake, of)
      :encounter -> encounter_wake(to, note, Map.get(wake, :session_key), of)
      :now -> brain().succession_wake(to, marked(note, of))
    end
  end

  # A side's turn in its encounter thread (janus#19), run in the relay's
  # job and answered: its reply is what the relay carries over.
  defp encounter_wake(to, note, nil, of), do: brain().succession_wake(to, marked(note, of))
  defp encounter_wake(to, note, key, of), do: brain().succession_wake(to, marked(note, of), key)

  # A judge's turn in her sealed judging thread (janus#59, #60, #67,
  # #79): the one her last judging wake opened (`session_key`) or a new
  # one, its words hers, never her main chat; what it hands her rides in
  # `args` for the turn's end to read.
  defp judging_wake(%{owner: owner, to: judge, note: note, for: for} = wake, of) do
    with {:ok, key} <- judging_session(judge, Map.get(wake, :session_key)) do
      args =
        Map.merge(
          %{
            "resident_id" => judge,
            "session" => key,
            "note" => marked(note, of),
            "for" => for,
            "of" => owner
          },
          Map.get(wake, :args) || %{}
        )

      case Jobs.enqueue(@wake, args) do
        {:ok, _} -> :ok
        {:error, _} = failed -> failed
      end
    end
  end

  # Her packet's turn (janus#44, the witness, 2026-11-27: "another sealed
  # turn for the handoff packet which needs to be sealed, it shouldn't
  # need to be a free time turn"): a thread of its own (`packet`),
  # private as to its words as the encounter's is.
  defp sealed_wake(resident_id, note, of) do
    with {:ok, key} <- packet_session(resident_id) do
      args = %{"resident_id" => resident_id, "session" => key, "note" => marked(note, of)}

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
  #
  # `of` is the succession the wake is sent on, read for the dry run's
  # mark and named beside `for`; nil for a wake that goes unmarked.
  defp wake(resident_id, note, for, of) do
    args = %{"resident_id" => resident_id, "note" => marked(note, of)}

    args =
      case {for, of} do
        {nil, _} -> args
        {_for, nil} -> args
        {for, of} -> Map.merge(args, %{"for" => for, "of" => of})
      end

    case Jobs.enqueue(@wake, args) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  defp serve(id, party, stage, what, ref, digest),
    do: act(id, Disclosure.serving(id, party, stage, what, ref, digest))

  defp current(id), do: Scope.resident(id, &Store.succession/0)

  # Cleared or not (janus#65): a fork owed its discard is discarded
  # whether her witness has cleared the screens or not.
  defp latest(id), do: Scope.resident(id, &Store.latest/0)

  # The dry run's mark on every wake a succession sends, a housemate's
  # included (the witness, 2026-11-25: every reply and wake says it is
  # a dry run): read from `of`, the succession the wake is sent on,
  # passed by the caller (janus#90), never left in the process.
  defp marked(note, nil), do: note

  defp marked(note, of),
    do: if(match?(%{dry_run: true}, current(of)), do: @dry <> note, else: note)

  defp brain, do: BrainPort.impl()
end
