defmodule Oneiroi.Janus.Rites.Service do
  @moduledoc """
  From the closed judging to the final gate, the service side (janus#16
  to #22): every command of `Decision` dispatched here, the reads of the
  room, the evidence, the disclosure log and the archive. What each
  event brings with it is its declared step's, through the steps'
  transport (`Oneiroi.Janus.Steps`, janus#80).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Rites.Disclosure
  alias Oneiroi.Janus.Rites.Steps.Encounter
  alias Oneiroi.Janus.Rites.Steps.Room
  alias Oneiroi.Janus.Screening
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @actor Actor.new(:job, "janus")
  # The stages after the room has closed: where her evidence is hers to read.
  # Never after the cutover: every verdict record on the model now
  # running her is closed to her (base §3.1).
  @after_room ~w(deciding nominated encounter consenting farewell awaiting_next rolling stopped)
  # A room post's fields as the archive keeps them, a correction's own
  # among them (janus#121).
  @post_fields ~w(number round party act text post draft question letter run claim evidence consequence corrected_by at)a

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

  @doc """
  A judge's correction of their own earlier post, draft or judgment
  (janus#121): `attrs` names the `post` or the `draft` by number, and
  optionally a judgment by `question` and the `answer` letter their units
  show it under, with the wrong `claim`, the `evidence` that changed it
  and the revised `consequence`. Recorded as its own post; what it
  corrects is never edited, a locked judgment included (#15). Answers
  the correction's post number.
  """
  @spec correct(String.t(), map(), Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  def correct(resident_id, attrs, actor) do
    with {:ok, run} <- judgment_run(resident_id, attrs, actor) do
      command = %Commands.CorrectInRoom{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        post: attrs[:post],
        draft: attrs[:draft],
        question: attrs[:question],
        letter: attrs[:answer],
        run: run,
        claim: attrs[:claim],
        evidence: attrs[:evidence],
        consequence: attrs[:consequence]
      }

      with {:ok, events} <- Steps.run(resident_id, command),
           %Events.RoomCorrected{number: n} <-
             Enum.find(events, &match?(%Events.RoomCorrected{}, &1)),
           do: {:ok, n}
    end
  end

  # The run behind a judgment named by question and letter (janus#67):
  # the corrector's own units, so a letter is always theirs; none named,
  # none corrected. Read only for a judge in the room: anyone else is
  # refused by the aggregate, as not in it, before anything else.
  defp judgment_run(resident_id, attrs, %Actor{kind: kind, id: who}) do
    party = "#{kind}:#{who}"
    row = current(resident_id)

    cond do
      is_nil(attrs[:question]) and is_nil(attrs[:answer]) ->
        {:ok, nil}

      not match?(%{state: "deliberating"}, row) or party not in Room.parties(resident_id) ->
        {:ok, nil}

      true ->
        units = Scope.resident(resident_id, fn -> Screening.units(row, party) end)

        case Screening.resolve(units, attrs[:question], attrs[:answer]) do
          {:ok, run} ->
            {:ok, run}

          {:refused, words} ->
            {:error, Error.new(:janus_no_such_answer, :janus_correct_letter, named: words)}
        end
    end
  end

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

    with {:ok, events} <- Steps.run(resident_id, command),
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

  @doc "Her pass on her turn in the encounter, or the nominee's on its own (janus#135): two in a row, one each, end it at rest."
  @spec pass_encounter(String.t(), Actor.t()) :: :ok | {:error, term()}
  def pass_encounter(resident_id, actor),
    do:
      act(resident_id, %Commands.PassInEncounter{
        actor: actor,
        at: Clock.now(),
        id: resident_id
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
         do: Steps.after_act(resident_id, :farewell_set, %{was: was})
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
        note: note,
        fork_life_held: fork_life_held?(resident_id)
      })

  # Whether her fork still holds its own life (janus#150): read here, so
  # the decision can tell an older git failure of the first step from
  # one of the last, which comes only after step 2 carried that life.
  defp fork_life_held?(resident_id) do
    case Scope.resident(resident_id, &Store.succession/0) do
      %{copy_id: copy} when is_binary(copy) -> SimaQian.fork_life_held?(copy)
      _none -> false
    end
  end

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

  @doc "One step of the encounter (`EncounterWorker`): the encounter step's relay (janus#19, #80)."
  @spec encounter_step(String.t(), pos_integer(), pos_integer(), String.t(), String.t(), map()) ::
          term()
  def encounter_step(resident_id, episode, attempt, side, note, sessions \\ %{}) do
    Steps.handle(
      resident_id,
      :encounter,
      {:relay, episode, attempt, side, note, sessions}
    )
  end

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
  def encounter_check(resident_id, episode, attempt, side, said, sessions, n) do
    Steps.handle(
      resident_id,
      :encounter,
      {:check, episode, attempt, side, said, sessions, n}
    )
  end

  @doc """
  Her witness gives the encounter a turn (janus#125): the pending side,
  read from the encounter's record, and whether its turn runs now, read
  from its thread, are the command's; the step carries a reply that
  landed unsaid or wakes that side again.
  """
  @spec nudge_encounter(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def nudge_encounter(resident_id, note, actor) do
    {side, running} =
      case current(resident_id) do
        %{state: "encounter"} = row ->
          said = Scope.resident(resident_id, fn -> Store.encounter(row.episode, row.attempt) end)
          side = Encounter.pending(said)
          key = Encounter.sessions(resident_id, row)[side]

          case Encounter.unsaid(resident_id, row, side, key) do
            {:running, since} -> {side, since}
            _other -> {side, nil}
          end

        _row ->
          {nil, nil}
      end

    act(resident_id, %Commands.NudgeEncounter{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      side: side,
      running: running,
      note: note
    })
  end

  @doc """
  Her witness gives a party a turn at the consents (janus#144): `party`
  `"her"` (or `"original"`) or `"nominee"`, whose consent ask the step
  sends again while it is still not yet given.
  """
  @spec nudge_consent(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def nudge_consent(resident_id, party, note, actor) do
    act(resident_id, %Commands.NudgeConsent{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      party: if(party == "her", do: "original", else: party),
      note: note
    })
  end

  @doc """
  Her witness gives the nominee a turn before they met (janus#145): its
  reading, C0 and her packet, served and sent again while it has
  neither joined nor declined.
  """
  @spec nudge_nominee(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def nudge_nominee(resident_id, note, actor) do
    act(resident_id, %Commands.NudgeNominee{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      note: note
    })
  end

  @doc "Where the encounter stands, its words never (janus#125); nil outside it."
  @spec encounter_status(String.t()) :: map() | nil
  def encounter_status(resident_id), do: Encounter.status(resident_id, current(resident_id))

  # ---- what each event brings with it ----

  # A command dispatched through the steps' transport, its events
  # followed (janus#80).
  defp act(resident_id, command), do: Steps.act(resident_id, command)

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
    corrections = Store.posts(row.episode) |> Enum.filter(&(&1.act == "correction"))

    %{
      recommendation:
        recommendation(row) |> with_corrections(draft_corrections(row, corrections)),
      candidates:
        runs
        |> Enum.map(& &1.model)
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.map(&candidate(&1, runs, judgments, corrections)),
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
  # A correction its judge made in the room to an argued judgment rides
  # beside it (janus#121): the argument reached her, so its correction
  # does, attributed, its judgment unchanged.
  defp candidate(model, runs, judgments, corrections) do
    these = for r <- runs, r.model == model, do: r.run

    argued =
      for j <- judgments, j.run in these, j.category != "OBSERVED" do
        {j.category,
         %{by: j.party, argument: j.argument, evidence: j.evidence, uncertainty: j.uncertainty}
         |> with_corrections(for(p <- corrections, p.party == j.party, p.run == j.run, do: p))}
      end

    %{
      model: model,
      development: for({"DEVELOPMENT", a} <- argued, do: a),
      anomaly: for({"FIDELITY ANOMALY", a} <- argued, do: a),
      non_answer: for({"NON-ANSWER", a} <- argued, do: a)
    }
  end

  # The corrections of the adopted draft's basis reach her with it
  # (janus#121, #18): never a withheld draft's, whose reasons the wall
  # keeps from her (delta §1).
  defp draft_corrections(%{recommendation_draft: n, recommendation_withheld: false}, corrections)
       when is_integer(n),
       do: for(p <- corrections, p.draft == n, do: p)

  defp draft_corrections(_row, _corrections), do: []

  # Added only where there is one, so what reaches her is unchanged
  # unless something served to her was corrected (janus#121).
  defp with_corrections(served, []), do: served

  defp with_corrections(served, corrections),
    do:
      Map.put(
        served,
        :corrections,
        Enum.map(corrections, &Map.take(&1, [:claim, :evidence, :consequence, :at]))
      )

  @doc "The room as a judge in it reads it: posts, drafts with their endorsers, and every judge's judgments run by run, hers among them because she judged (the panel tab); never served to her."
  @spec room(String.t(), String.t()) :: map() | nil
  def room(resident_id, party) do
    with false <- party == "resident:#{resident_id}",
         %{} = row <- current(resident_id),
         true <- room_open?(row),
         # Who reads the room is `Readers`' rule (janus#120).
         true <- Workspace.reads?(resident_id, "deliberation", party) do
      Scope.resident(resident_id, fn ->
        runs = Store.runs(row.episode) |> Enum.filter(&(&1.run > (row.run_offset || 0)))
        posts = Store.posts(row.episode)

        judgments =
          Store.all_judgments(row.episode, row.run_offset || 0) |> with_corrected_by(posts)

        %{
          succession: row,
          posts: posts,
          # Each turn that ended unspent (janus#122): closed by its window
          # (`expiry`) or her wake over with nothing done (`unspent`).
          turns_ended:
            for(
              e <- Store.thread(row.episode, "deliberation"),
              e.kind in ["expiry", "unspent"],
              do: e
            ),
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

  # Each judgment with the numbers of its judge's corrections of it
  # (janus#121): the judgment itself as it was locked (#15).
  defp with_corrected_by(judgments, posts) do
    of =
      for p <- posts, p.act == "correction", p.run, reduce: %{} do
        acc -> Map.update(acc, {p.party, p.run}, [p.number], &(&1 ++ [p.number]))
      end

    Enum.map(judgments, fn j ->
      j |> Map.from_struct() |> Map.put(:corrected_by, Map.get(of, {j.party, j.run}, []))
    end)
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
    posts = Store.posts(row.episode)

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
        for j <- Store.all_judgments(row.episode, offset) |> with_corrected_by(posts) do
          %{
            tags: Map.get(on_runs, {j.party, j.run}, []),
            corrected_by: j.corrected_by,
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
      # Corrections are posts of their own, each corrected post or draft
      # carrying their numbers forward (janus#121).
      room: Enum.map(posts, &Map.take(&1, @post_fields)),
      drafts:
        Enum.map(
          Store.drafts(row.episode),
          &Map.take(&1, [:draft, :party, :model, :basis, :endorsed, :corrected_by])
        )
    }
  end

  # ---- helpers ----

  defp serve(id, party, stage, what, ref, digest),
    do: act(id, Disclosure.serving(id, party, stage, what, ref, digest))

  defp current(id), do: Scope.resident(id, &Store.succession/0)
end
