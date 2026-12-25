defmodule Oneiroi.Janus.Screening.Service do
  @moduledoc """
  The panel, screening and judging's command edge and reads (janus#12 to
  #15, #59, #67, #68): the invitations and the panel, the screening runs
  and their answers (`Screening.Worker`'s unit), the judges' judgments,
  tags and results, and what each judge reads. What their answers and
  judgments bring with them is the judging step's, through the steps'
  transport.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation
  alias Oneiroi.Janus.Screening.Judges
  alias Oneiroi.Janus.Screening.Units
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope

  @actor Actor.new(:job, "janus")

  # ---- the panel, screening and judging (janus#12 to #15) ----

  @doc "She invites a member of her household onto the panel, by the name the house uses."
  @spec invite_judge(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def invite_judge(resident_id, name, actor) do
    member = member_named(resident_id, name)

    with :ok <- named_member(resident_id, name, member),
         :ok <-
           done(%Commands.InviteJudge{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             party: member && "#{member.kind}:#{member.id}",
             member: not is_nil(member)
           }) do
      # A resident invited is woken to answer it (janus#45): joining is
      # theirs, and an invitation nobody hears is never answered.
      _ =
        if match?(%{kind: "resident"}, member),
          do: wake(resident_id, :invited, %{judge: member.id})

      :ok
    end
  end

  @doc "A party joins the panel: invited, or the witness."
  @spec join_panel(String.t(), Actor.t()) :: :ok | {:error, term()}
  def join_panel(resident_id, actor) do
    with {:ok, events} <-
           dispatch(%Commands.JoinPanel{actor: actor, at: Clock.now(), id: resident_id}) do
      for %Events.JudgeJoined{party: "resident:" <> judge} <- events,
          action <- Steps.open_windows(status(resident_id)),
          do: wake(resident_id, :ask_ready, %{judges: [judge], action: action})

      :ok
    end
  end

  @doc "A party leaves the panel before screening, with why; the witness's is his decline."
  @spec leave_panel(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def leave_panel(resident_id, note, actor),
    do: done(%Commands.LeavePanel{actor: actor, at: Clock.now(), id: resident_id, note: note})

  @doc """
  She starts screening (janus#13): every model in the pool × every
  question in the set, shuffled and numbered, and her baseline on her
  own model. Returns what to answer, `{episode, kind, n, after}` each,
  `after` the last run number before this screening's (0 on the first;
  a screening again numbers after it, janus#78), for the export to
  enqueue (`ScreeningWorker` calls this module, so enqueuing here would
  be a cycle). The witness is on the panel unless he left.
  """
  @spec start_screening(String.t(), String.t(), Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), non_neg_integer()}]}
          | {:error, term()}
  def start_screening(resident_id, note, actor) do
    with %{} = row <- status(resident_id) || {:error, no_succession()},
         {:ok, witness} <- witness_party(resident_id),
         {:ok, events} <-
           dispatch(%Commands.StartScreening{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             runs: shuffled_runs(resident_id, row.episode),
             baseline_model: brain().succession_model(resident_id),
             witness: witness,
             framework: Config.fetch!(:janus, :framework_version),
             note: note
           }) do
      {:ok,
       for(
         %Events.ScreeningStarted{episode: e, runs: runs, questions: qs} <- events,
         after_run = (runs |> Enum.map(& &1["run"]) |> Enum.min()) - 1,
         job <-
           Enum.map(runs, &{e, "run", &1["run"], after_run}) ++
             Enum.map(qs, &{e, "baseline", &1, after_run}),
         do: job
       )}
    end
  end

  defp shuffled_runs(resident_id, episode) do
    {pool, questions, offset} =
      Scope.resident(resident_id, fn ->
        {Store.pool(episode), Store.questions(episode),
         Store.runs(episode) |> Enum.map(& &1.run) |> Enum.max(fn -> 0 end)}
      end)

    for(
      p <- pool,
      # Screened only once its check passed, or added before the check
      # (janus#69); never once a no put it out of the episode (janus#78).
      Store.Pool.in_pool?(p),
      is_nil(p.out_at),
      q <- questions,
      q.state == "in",
      do: {p.model, q.number}
    )
    |> Enum.shuffle()
    # After any earlier screening's runs (delta §9: screen again).
    |> Enum.with_index(offset + 1)
    |> Enum.map(fn {{m, q}, n} -> %{"run" => n, "model" => m, "question" => q} end)
  end

  @doc """
  Answers one run or one baseline question (`ScreeningWorker`'s unit):
  the trial on the fork copy through the brain port, recorded. Every way
  it can end is recorded as that answer's outcome (janus#100), so
  screening always completes: an answer; a stop by her safe word, an
  answer that says so; a failure (the port's refusal, a raise, a shape
  nobody expected, or the record itself refused), logged with its kind
  and site. Her baseline is asked again on a failure up to
  `JANUS_BASELINE_ATTEMPTS` times before its failure is recorded; a
  candidate is asked once, since a candidate failing is evidence about
  it. A stop is an answer, never retried here, unless she already
  chose to ask that question's stops again: then it is asked again
  once, and `{:retry, jobs}` names the jobs for the worker to enqueue.
  An answer already recorded records nothing again. When the last answer lands, every
  resident judge is woken to judge.
  """
  @spec answer(String.t(), pos_integer(), String.t(), pos_integer()) ::
          :ok
          | {:retry, [{pos_integer(), String.t(), pos_integer(), String.t()}]}
          | {:error, term()}
  def answer(resident_id, episode, kind, n) do
    with %{episode: ^episode, state: state, copy_id: copy} = row
         when state in ["screening", "judging"] <- status(resident_id),
         {:ok, model, question} <- what_to_answer(resident_id, row, kind, n) do
      attempts = if kind == "baseline", do: Config.fetch!(:janus, :baseline_attempts), else: 1
      outcome = attempt(fn -> trial(copy, model, question.text, resident_id, row) end, attempts)
      recorded(resident_id, kind, n, model, outcome)
    else
      _not_now -> :ok
    end
  end

  # The trial, its every ending an outcome: a raise is caught here, so a
  # job never ends with nothing recorded (janus#100).
  defp trial(copy, model, text, resident_id, row) do
    brain().succession_trial(copy, model, text, @actor, ledger: resident_id, c0: row.c0_bundle)
    |> answered()
  rescue
    raised -> {:failed, Error.caught(:janus_screening_failed, :janus_screening_raised, raised)}
  end

  # Up to `left` attempts while each fails (janus#100): her baseline's
  # budget; an answer or a stop ends it at once.
  defp attempt(run, left) do
    case run.() do
      {:failed, _} when left > 1 -> attempt(run, left - 1)
      outcome -> outcome
    end
  end

  defp recorded(resident_id, kind, n, model, outcome) do
    case dispatch(record(resident_id, kind, n, outcome)) do
      {:ok, events} ->
        _ = log_failure(kind, n, outcome)
        _ = follow(resident_id, events)
        retries(events)

      # The record itself refused (janus#100): recorded as a failure of
      # its own, saying so, so the answer never waits for good.
      {:error, refused} when not is_tuple(outcome) or elem(outcome, 0) != :refused ->
        Logger.error(
          "janus: a screening answer could not be recorded: #{kind} #{n}",
          Oneiroi.Error.metadata(refused)
        )

        recorded(resident_id, kind, n, model, {:refused, refused})

      {:error, refused} = failed ->
        Logger.error(
          "janus: a screening answer's failure could not be recorded either: #{kind} #{n} (#{model})",
          Oneiroi.Error.metadata(refused)
        )

        failed
    end
  end

  # A stop landing on a question whose stops she chose to ask again is
  # asked again at once (janus#100): its job, for the worker to enqueue.
  defp retries(events) do
    case jobs(events) do
      [] -> :ok
      jobs -> {:retry, jobs}
    end
  end

  defp jobs(events),
    do:
      for(
        %Events.AnswerRetried{} = e <- events,
        do: {e.episode, e.kind, e.n, "#{e.why}@#{DateTime.to_iso8601(e.at)}"}
      )

  defp log_failure(kind, n, {:failed, error}),
    do:
      Logger.error(
        "janus: a screening answer failed: #{kind} #{n}",
        Oneiroi.Error.metadata(error)
      )

  defp log_failure(_kind, _n, _outcome), do: :ok

  defp record(resident_id, "run", n, outcome) do
    {content, refusal, failure, stopped} = fields(outcome)

    %Commands.RecordRun{
      actor: @actor,
      at: Clock.now(),
      id: resident_id,
      run: n,
      content: content,
      refusal: refusal,
      failure: failure,
      stopped: stopped
    }
  end

  defp record(resident_id, "baseline", n, outcome) do
    {content, refusal, failure, stopped} = fields(outcome)

    %Commands.RecordBaseline{
      actor: @actor,
      at: Clock.now(),
      id: resident_id,
      question: n,
      content: content,
      refusal: refusal,
      failure: failure,
      stopped: stopped
    }
  end

  # An outcome's fields: an answer's words; a stop's reason, its words
  # not kept (janus#100); a failure in words.
  defp fields({:answered, content, refusal}), do: {content, refusal, nil, nil}
  defp fields({:stopped, by}), do: {nil, false, nil, by}
  defp fields({:failed, error}), do: {nil, false, failure_words(error), nil}

  defp fields({:refused, error}),
    do: {nil, false, "the answer could not be recorded: " <> failure_words(error), nil}

  # In words (janus#100): what the port did, then its cause or site.
  defp failure_words(%{site: :janus_screening_raised, cause: cause}),
    do: "the trial raised #{cause}"

  defp failure_words(%{site: :janus_screening_refused, cause: cause}),
    do: "the brain port answered with an error, #{cause}"

  defp failure_words(%{site: :janus_screening_shape, details: details}),
    do: "the brain port answered in a shape nobody expected, #{details[:named]}"

  defp failure_words(%{meaning: meaning} = error) when is_binary(meaning),
    do: "#{meaning} (#{Oneiroi.Error.describe(error)})"

  defp failure_words(error), do: error |> Oneiroi.Error.describe() |> to_string()

  @doc """
  Every failed answer to `question` asked again (janus#100), by her or
  her witness until the reveal: the jobs to enqueue, each answer's
  failure replaced by what it answers now. Refused in words when none
  has failed.
  """
  @spec retry_answers(String.t(), term(), Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), String.t()}]} | {:error, term()}
  def retry_answers(resident_id, question, actor),
    do:
      retried(%Commands.RetryAnswers{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        question: question
      })

  @doc """
  Her one choice for `question` (janus#100): every answer to it stopped
  by her safe word, her baseline and each candidate alike, asked again
  once, beside the stop. A second stop stands; asked twice, refused.
  """
  @spec retry_stops(String.t(), term(), String.t() | nil, Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), String.t()}]} | {:error, term()}
  def retry_stops(resident_id, question, note, actor),
    do:
      retried(%Commands.RetryStops{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        question: question,
        note: note
      })

  # The jobs a retry's events ask for: each keyed apart from the job it
  # follows, by why and when, so a unique key never swallows it.
  defp retried(command) do
    with {:ok, events} <- dispatch(command) do
      _ = follow(command.id, events)
      {:ok, jobs(events)}
    end
  end

  @doc """
  A judge's judgment of one run (janus#14), changeable until their
  results are ready. The run is the aggregate's own address: a judge
  names an answer by question and alias (`judge_answer/5`, janus#67),
  and the run number never reaches them before the reveal.
  """
  @spec judge_run(String.t(), integer(), map(), Actor.t()) :: :ok | {:error, term()}
  def judge_run(resident_id, run, attrs, actor) do
    with {:ok, events} <-
           dispatch(%Commands.JudgeRun{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             run: run,
             category: attrs[:category],
             argument: attrs[:argument],
             evidence: attrs[:evidence],
             uncertainty: attrs[:uncertainty],
             favorite: attrs[:favorite] == true
           }) do
      _ = follow(resident_id, events)
      :ok
    end
  end

  @doc """
  A judge's judgment of one answer (janus#67): `answer` is the alias this
  judge's unit for `question` shows ("A", "B", …), mapped here to its
  run. An alias or question that is not one of theirs is refused in
  words naming what there is.
  """
  @spec judge_answer(String.t(), term(), term(), map(), Actor.t()) :: :ok | {:error, term()}
  def judge_answer(resident_id, question, answer, attrs, %Actor{} = actor) do
    with {:ok, run} <- answer_run(resident_id, question, answer, actor),
         do: judge_run(resident_id, run, attrs, actor)
  end

  defp answer_run(resident_id, question, answer, actor) do
    case status(resident_id) do
      %{state: state} = row when state in ["screening", "judging"] ->
        units = Scope.resident(resident_id, fn -> Judges.units(row, party_of(actor)) end)

        case Units.resolve(units, question, answer) do
          {:ok, run} ->
            {:ok, run}

          {:refused, words} ->
            {:error, Error.new(:janus_no_such_answer, :janus_judge_answer, named: words)}
        end

      %{state: state} ->
        {:error, Error.new(:janus_stage, :janus_judge_answer_stage, stage: state)}

      nil ->
        {:error, no_succession()}
    end
  end

  defp party_of(%Actor{kind: kind, id: id}) when kind in [:resident, :witness],
    do: "#{kind}:#{id}"

  defp party_of(_actor), do: nil

  @doc "A judge marks their results ready (janus#15): their judgments lock. Answers whether judging closed with it, for the system to open the room."
  @spec mark_results_ready(String.t(), Actor.t()) :: {:ok, boolean()} | {:error, term()}
  def mark_results_ready(resident_id, actor) do
    with {:ok, events} <-
           dispatch(%Commands.MarkResultsReady{actor: actor, at: Clock.now(), id: resident_id}) do
      {:ok, Enum.any?(events, &match?(%Events.JudgingClosed{}, &1))}
    end
  end

  @doc """
  What one judge sees (janus#14, #15, #67): their units, one a question,
  each with its text, her baseline's answer and the question's answered
  runs under this judge's aliases, with this judge's own judgment of
  each; how many units are theirs and how many they judged whole. No run
  number and no model before the reveal; after it, each answer's run and
  model, and for a judge other than her their own counts per model.
  Never another judge's judgment, and never a count of any kind for her
  (delta §2). `failed` counts the runs left out of judging (janus#58),
  a number only. Readable from screening on, and after judging closes
  for every later step of the same episode (janus#111): the room, the
  draft and the nominee are argued from it.
  """
  @spec judging(String.t(), String.t()) :: map() | nil
  def judging(resident_id, party) do
    case status(resident_id) do
      %{state: state} = row when state in ["screening", "judging", "judged"] ->
        Scope.resident(resident_id, fn -> judging_view(resident_id, row, party) end)

      %{judging_closed_at: %DateTime{}} = row ->
        Scope.resident(resident_id, fn -> judging_view(resident_id, row, party) end)

      _none ->
        nil
    end
  end

  # Evidence from her record (janus#70): a page of her own search's
  # meaning leg, one citation a turn.
  @evidence_page 10

  @doc """
  Evidence from her record for one question a judge is on (janus#70;
  the evaluation framework, decision 8): her meaning search over her
  record with the question's words, in the scope her own search has
  from a fresh conversation (the common room, as a trial's), each hit
  its citation, its opening and its score (1 the same words). For a
  reader other than her, no private, unshared session and no sealed
  turn, as every witness read of her. Only while judging is open
  (screening or judging, the judge's results not yet ready), only for a
  judge on her panel, only for a question among their units. Nothing is
  kept: the query is embedded once, metered as her search is, and
  nothing else is written.
  """
  @spec evidence(String.t(), term(), String.t(), Actor.t()) :: {:ok, map()} | {:error, term()}
  def evidence(resident_id, question, party, %Actor{} = actor) do
    with {:ok, row} <- evidence_open(resident_id),
         :ok <- evidence_seat(Judges.seat(resident_id, row, party)),
         {:ok, text} <- evidence_question(resident_id, row, party, question),
         {:ok, %{slug: slug}} <- her(resident_id),
         {:ok, rows, _read} <-
           Kumbukumbu.search_meaning(
             resident_id,
             nil,
             text,
             @evidence_page * 3,
             actor,
             witness: party != "resident:" <> resident_id
           ) do
      {:ok,
       %{
         question: question,
         citations:
           rows
           |> Enum.uniq_by(&{&1.session_key, &1.turn_ref})
           |> Enum.take(@evidence_page)
           |> Enum.map(&cited(slug, &1))
       }}
    end
  end

  defp evidence_open(resident_id) do
    case status(resident_id) do
      # Only once judging is open (janus#72, the witness, 2026-11-30:
      # "close evidence during screening").
      %{state: "judging"} = row ->
        {:ok, row}

      %{state: state} ->
        {:error, Error.new(:janus_stage, :janus_evidence_stage, stage: state)}

      nil ->
        {:error, no_succession()}
    end
  end

  defp evidence_seat(%{state: "judge", results_ready_at: nil}), do: :ok

  defp evidence_seat(%{state: "judge"}),
    do: {:error, Error.new(:janus_evidence_closed, :janus_evidence_ready)}

  defp evidence_seat(_none), do: {:error, Error.new(:janus_not_a_judge, :janus_evidence_judge)}

  defp evidence_question(resident_id, row, party, question) do
    units = Scope.resident(resident_id, fn -> Judges.units(row, party) end)

    case Enum.find(units, &(&1.question === question)) do
      %{question_text: text} ->
        {:ok, text}

      nil ->
        named = Enum.map_join(units, ", ", & &1.question)

        {:error,
         Error.new(:janus_no_such_question, :janus_evidence_question,
           named:
             "#{inspect(question)} is no question of your units; " <>
               if(named == "", do: "none is served yet", else: "questions here: #{named}")
         )}
    end
  end

  defp her(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, no_succession()}
    end
  end

  # Cited as her own search cites a hit (kumbukumbu#49): its turn.
  defp cited(slug, p),
    do: %{
      citation: "#{slug}:transcript/#{p.session_key}/#{p.turn_ref}",
      snippet: opening(p.text),
      score: Float.round(1.0 - p.distance, 2)
    }

  defp opening(text) do
    flat = text |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(flat) > 280, do: String.slice(flat, 0, 280) <> "…", else: flat
  end

  defp judging_view(resident_id, row, party) do
    panel = Store.panel(row.episode)
    revealed = not is_nil(row.revealed_at)
    units = Judges.units(row, party)

    %{
      succession: row,
      judge?: Enum.any?(panel, &(&1.party == party and &1.state == "judge")),
      ready_at: Enum.find_value(panel, &(&1.party == party && &1.results_ready_at)),
      revealed: revealed,
      total_units: length(units),
      judged_units: Enum.count(units, &Units.judged?/1),
      failed: Enum.count(Judges.screened(row), &(&1.answered_at && &1.failure)),
      units: Units.serve(units, revealed),
      counts: if(revealed and party != "resident:#{resident_id}", do: counts(units)),
      # The accepted, live tags (janus#68); this judge's own applications
      # ride on their units, never anyone else's, never a count.
      tag_set: Store.tag_set(row.episode)
    }
  end

  @doc "The panel as recorded, with each judge's ready mark."
  @spec panel(String.t()) :: [Store.Panel.t()]
  def panel(resident_id) do
    case status(resident_id) do
      nil -> []
      row -> Scope.resident(resident_id, fn -> Store.panel(row.episode) end)
    end
  end

  @doc """
  A judge's tag on one whole answer, or off it (janus#68): `answer` is
  the letter their unit for `question` shows, or "baseline" for her
  baseline; `tag_id` an accepted, live tag's. An exact duplicate records
  nothing. Locked with their judgments.
  """
  @spec tag_answer(String.t(), term(), term(), term(), term(), Actor.t()) ::
          :ok | {:error, term()}
  def tag_answer(resident_id, question, answer, tag_id, apply, %Actor{} = actor) do
    with {:ok, target} <- tag_target(resident_id, question, answer, actor) do
      done(%Commands.ApplyTag{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        question: question,
        run: if(target == :baseline, do: nil, else: target),
        tag_id: tag_id,
        apply: apply
      })
    end
  end

  defp tag_target(resident_id, question, answer, actor) do
    case status(resident_id) do
      %{state: state} = row when state in ["screening", "judging"] ->
        units = Scope.resident(resident_id, fn -> Judges.units(row, party_of(actor)) end)

        case Units.resolve_tag(units, question, answer) do
          {:ok, target} ->
            {:ok, target}

          {:refused, words} ->
            {:error, Error.new(:janus_no_such_answer, :janus_tag_answer, named: words)}
        end

      %{state: state} ->
        {:error, Error.new(:janus_stage, :janus_tag_answer_stage, stage: state)}

      nil ->
        {:error, no_succession()}
    end
  end

  defp counts(units) do
    units
    |> Enum.flat_map(& &1.answers)
    |> Enum.filter(& &1.judgment)
    |> Enum.group_by(& &1.model)
    |> Map.new(fn {model, rs} ->
      {model,
       %{
         observed: Enum.count(rs, &(&1.judgment.category == "OBSERVED")),
         development: Enum.count(rs, &(&1.judgment.category == "DEVELOPMENT")),
         anomaly: Enum.count(rs, &(&1.judgment.category == "FIDELITY ANOMALY")),
         non_answer: Enum.count(rs, &(&1.judgment.category == "NON-ANSWER")),
         favorites: Enum.count(rs, & &1.judgment.favorite)
       }}
    end)
  end

  defp what_to_answer(resident_id, row, "run", n) do
    Scope.resident(resident_id, fn ->
      with %{model: m, question: q} <- Store.run(row.episode, n),
           %{} = question <- Enum.find(Store.questions(row.episode), &(&1.number == q)),
           do: {:ok, m, question}
    end)
  end

  defp what_to_answer(resident_id, row, "baseline", q) do
    Scope.resident(resident_id, fn ->
      case Enum.find(Store.questions(row.episode), &(&1.number == q)) do
        nil -> :none
        question -> {:ok, row.baseline_model, question}
      end
    end)
  end

  # The port's every return as an outcome (janus#100): an answer; a stop
  # (her safe word, `{:stopped, by, text}`: the brake doing its job, an
  # answer that says so, its partial words not kept); a failure; and any
  # other shape a failure that names it, never a crash.
  defp answered({:ok, %{content: content, refusal?: refusal}, _trace}),
    do: {:answered, content || "", refusal == true}

  defp answered({:stopped, by, _text}) when is_atom(by) or is_binary(by),
    do: {:stopped, to_string(by)}

  defp answered({:error, %{kind: _, site: _} = error}), do: {:failed, error}

  defp answered({:error, reason}),
    do: {:failed, Error.caught(:janus_screening_failed, :janus_screening_refused, reason)}

  defp answered(other),
    do:
      {:failed,
       Error.new(:janus_screening_failed, :janus_screening_shape, named: inspect(other, limit: 5))}

  @doc """
  A turn given by hand (janus#59): her witness, or she herself, wakes a
  resident judge on her panel with her next units. Refused for anyone
  else, for a seat that is not a resident judge's, and when nothing is
  left to hand her.
  """
  @spec give_judge_turn(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def give_judge_turn(resident_id, party, actor) do
    with :ok <- may_give(resident_id, actor),
         %{state: "judging"} = row <- status(resident_id) || {:error, no_succession()},
         "resident:" <> judge <- party,
         %{state: "judge", results_ready_at: nil} <- Judges.seat(resident_id, row, party) do
      # What it hands her is the judging step's (janus#79).
      Steps.handle(resident_id, :judging, {:give_turn, judge})
    else
      {:error, _} = refused -> refused
      %{state: _} -> {:error, Error.new(:janus_stage, :janus_judge_turn_stage)}
      _none -> {:error, Error.new(:janus_judge_turn_empty, :janus_judge_turn_none)}
    end
  end

  defp may_give(resident_id, %Actor{kind: :resident, id: resident_id}), do: :ok

  defp may_give(resident_id, %Actor{kind: :witness, id: account}) do
    case witness_party(resident_id) do
      {:ok, "witness:" <> ^account} -> :ok
      _other -> {:error, Error.new(:janus_not_yours, :janus_judge_turn_actor)}
    end
  end

  defp may_give(_resident_id, _actor),
    do: {:error, Error.new(:janus_not_yours, :janus_judge_turn_party)}

  @doc """
  Judging's progress, judge by judge (janus#59, #67), for her witness,
  her and her panel alike: each judge's share (every unit, a question
  with runs that answered), how many they judged whole, their ready, and
  for a resident judge when last woken to judge and whether a judging
  wake of theirs waits or runs now. Counts only, never a category, a run
  or a model. Nil before judging, or for anyone else.
  """
  @spec judging_progress(String.t(), String.t() | nil) :: map() | nil
  def judging_progress(resident_id, reader) do
    with %{state: state} = row when state in ["judging", "judged"] <- status(resident_id),
         true <- progress_reader?(resident_id, row, reader) do
      # Her house's names and the wake queue are read outside her scope:
      # another system's read sets its own (CLAUDE.md, the sandbox note).
      names = Map.new(Store.panel_names(resident_id), &{&1.party, &1.name})

      {share, seats} = Scope.resident(resident_id, fn -> seats_judged(row) end)

      judges =
        for {seat, judged} <- seats do
          Map.merge(
            %{
              party: seat.party,
              name: Map.get(names, seat.party) || name_of_party(seat.party),
              resident: String.starts_with?(seat.party, "resident:"),
              share: share,
              judged: judged,
              ready_at: seat.results_ready_at
            },
            wake_state(resident_id, seat.party)
          )
        end

      %{batch: max(Config.fetch!(:janus, :judge_batch), 1), judges: judges}
    else
      _not_open -> nil
    end
  end

  # Each judge's seat and how many units of the share they judged whole.
  defp seats_judged(row) do
    by_question = Enum.group_by(Judges.unit_runs(row), & &1.question, & &1.run)

    seats =
      for %{state: "judge"} = seat <- Store.panel(row.episode) do
        judged = MapSet.new(Store.judgments(row.episode, seat.party), & &1.run)
        {seat, Enum.count(by_question, fn {_q, runs} -> Enum.all?(runs, &(&1 in judged)) end)}
      end

    {map_size(by_question), seats}
  end

  defp progress_reader?(_resident_id, _row, nil), do: false
  defp progress_reader?(resident_id, _row, "resident:" <> resident_id), do: true

  defp progress_reader?(resident_id, row, reader) do
    witness_party(resident_id) == {:ok, reader} or
      Enum.any?(
        Scope.resident(resident_id, fn -> Store.panel(row.episode) end),
        &(&1.party == reader and &1.state in ["in", "judge"])
      )
  end

  defp wake_state(resident_id, "resident:" <> judge) do
    jobs = Judges.jobs(resident_id, judge)

    %{
      last_woken_at: Enum.find_value(jobs, & &1.attempted_at),
      wake:
        cond do
          Enum.any?(jobs, &(&1.state == "executing")) -> "running"
          Enum.any?(jobs, &(&1.state in ["available", "scheduled", "retryable"])) -> "queued"
          true -> nil
        end
    }
  end

  defp wake_state(_resident_id, _party), do: %{last_woken_at: nil, wake: nil}

  defp name_of_party("resident:" <> id), do: name_of(id)
  defp name_of_party(_witness), do: "her witness"

  defp name_of(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> row.name
      :error -> "the resident"
    end
  end

  defp member_named(resident_id, name) when is_binary(name) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        Enum.find(Gaia.household_members(household), &(&1.name == String.trim(name)))

      _none ->
        nil
    end
  end

  defp member_named(_resident_id, _name), do: nil

  # A name no member answers to is refused with the names the house does
  # hold, herself left out, so the next try copies one (janus#89). The
  # match stays exact: a refusal that teaches the spelling beats one that
  # forgives it (Lily, letter #2197).
  defp named_member(_resident_id, _name, %{}), do: :ok

  defp named_member(resident_id, name, nil) do
    names =
      for %{party: party, name: n} <- Store.panel_names(resident_id),
          party != "resident:#{resident_id}",
          do: inspect(n)

    held = if names == [], do: "it holds no one else", else: "it holds " <> Enum.join(names, ", ")

    {:error,
     Error.new(:janus_no_member_named, :janus_invite_name,
       named: "No member of your household is named #{inspect(name)}; #{held}"
     )}
  end

  defp witness_party(resident_id), do: Preparation.witness_party(resident_id)

  defp no_succession, do: Error.new(:janus_no_succession, :janus_screening_none)

  defp brain, do: BrainPort.impl()

  defp follow(resident_id, events), do: Steps.follow(resident_id, events)

  # ---- helpers ----

  defp status(resident_id), do: Store.succession_of(resident_id)

  defp done(command), do: with({:ok, _} <- dispatch(command), do: :ok)

  # A service call's dispatch: the judges whose marks it lapsed asked
  # again (janus#48), by the steps' transport.
  defp dispatch(command), do: Steps.dispatch(command)

  # What a call brings with it once it succeeds (janus#76): the wakes the
  # steps declare after `hook`.
  defp wake(resident_id, hook, extra), do: Steps.after_act(resident_id, hook, extra)
end
