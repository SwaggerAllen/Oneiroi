defmodule Oneiroi.Janus.Screening do
  @moduledoc """
  The panel, screening and judging (janus#12 to #15): pure rules over
  the episode the aggregate holds, as `Preparation` is.

  - **The panel.** She invites members of the household; each joins by
    their own act, or leaves; the witness is on it unless he leaves
    (the witness, 2026-11-25: he judges unless he declines, as anyone
    may). It is fixed when screening starts, never changed during it.
  - **Screening.** Hers to start, once C0 is frozen and the fork made:
    every model of the pool answers every question in the set, and her
    own model answers each as her baseline, each a one-shot run on the
    fork copy in its own thread (base §2 Stage 2; the witness: the
    baseline written exactly as if it were one of the candidates, never
    mixed into the runs). The runs arrive shuffled and numbered.
  - **Judging.** Every judge judges every answered run (the witness,
    2026-11-25), blind: one classification a run (delta §4), OBSERVED,
    or an argued DEVELOPMENT, FIDELITY ANOMALY or NON-ANSWER (janus#116)
    with evidence and uncertainty, and a favorite or nothing. A judge may change any of
    theirs until they mark their results ready. When every judgment is
    in, who answered is revealed; when every judge is ready, judging
    closes and the judgments are locked.
  """

  use Boundary,
    deps: [
      Oneiroi.Janus,
      Oneiroi.Janus.Preparation,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu
    ],
    exports: [Judges, ToolUse, ToolUseWorker, Units, Worker]

  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation

  import Oneiroi.Janus.Preparation.Stamp, only: [stamped: 3]

  # NON-ANSWER (janus#116): the honest out when no other category
  # applies to an answer, argued as the interpretations are.
  @categories ["OBSERVED", "DEVELOPMENT", "FIDELITY ANOMALY", "NON-ANSWER"]
  @uncertainties ["low", "medium", "high"]
  @argument_chars 4_000
  @party ~r/\A(resident|witness):[0-9a-f-]{36}\z/

  @doc "The classifications a run takes: four categories, not a scale."
  def categories, do: @categories

  @doc "The panel and screening's part of a fresh episode."
  def fresh,
    do: %{
      panel: %{},
      judges: [],
      runs: %{},
      baseline: %{},
      judgments: %{},
      results_ready: MapSet.new(),
      revealed: false,
      # janus#68: each judge's live applications, `{party, question, run,
      # tag_id}`, run nil for her baseline.
      tag_applications: MapSet.new(),
      # janus#100: the questions whose stopped answers she chose to ask
      # again, and each answer (`{kind, n}`) so asked, once.
      stops_chosen: MapSet.new(),
      stop_retried: MapSet.new()
    }

  @doc "An actor's party: `resident:<id>` or `witness:<id>`."
  def party(%{kind: kind, id: id}) when kind in [:resident, :witness], do: "#{kind}:#{id}"
  def party(_actor), do: nil

  # ---- the panel ----

  def execute(%{state: state}, %command{})
      when command in [Commands.InviteJudge, Commands.JoinPanel, Commands.LeavePanel] and
             state not in [:open, :forked],
      do: {:error, Error.new(:janus_stage, :janus_panel_stage, stage: state)}

  def execute(cur, %Commands.InviteJudge{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_invite_actor)}

      # Each check refuses in its own words (janus#89): one sentence for
      # three failures left her unable to tell a misspelling from a bug.
      c.member != true ->
        {:error, Error.new(:janus_no_member_named, :janus_invite_member)}

      c.party == "resident:#{c.id}" ->
        {:error, Error.new(:janus_not_a_member, :janus_invite_self)}

      not (is_binary(c.party) and Regex.match?(@party, c.party)) ->
        {:error, Error.new(:janus_party_malformed, :janus_invite_party, named: inspect(c.party))}

      Map.get(cur.panel, c.party) in [:invited, :in] ->
        []

      true ->
        stamped(
          %Events.JudgeInvited{
            party: c.party
          },
          c,
          cur.episode
        )
    end
  end

  def execute(cur, %Commands.JoinPanel{} = c) do
    me = party(c.actor)

    cond do
      Map.get(cur.panel, me) == :in ->
        []

      # The witness joins of his own, unless she took him off (janus#48);
      # then her invitation brings him back.
      Map.get(cur.panel, me) == :invited or
          (witness?(c) and Map.get(cur.panel, me) not in [:removed, :withdrawn]) ->
        %Events.JudgeJoined{actor: c.actor, at: c.at, id: c.id, episode: cur.episode, party: me}

      true ->
        {:error, Error.new(:janus_not_invited, :janus_join_uninvited)}
    end
  end

  def execute(cur, %Commands.LeavePanel{} = c) do
    me = party(c.actor)

    if Map.get(cur.panel, me) in [:invited, :in] or (witness?(c) and is_nil(cur.panel[me])),
      do:
        stamped(
          %Events.JudgeLeft{
            party: me,
            note: c.note
          },
          c,
          cur.episode
        ),
      else: {:error, Error.new(:janus_not_invited, :janus_leave_absent)}
  end

  # ---- screening ----

  def execute(cur, %Commands.StartScreening{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_screening_actor)}

      cur.state != :forked ->
        {:error, Error.new(:janus_stage, :janus_screening_stage, stage: cur.state)}

      not cur.frozen ->
        {:error, Error.new(:janus_not_ready_to_screen, :janus_screening_unfrozen)}

      not runs_match?(cur, c.runs) ->
        {:error, Error.new(:janus_not_ready_to_screen, :janus_screening_runs)}

      not is_binary(c.baseline_model) ->
        {:error, Error.new(:janus_not_ready_to_screen, :janus_screening_baseline)}

      first_screening?(cur) and not present?(c.framework) ->
        {:error, Error.new(:janus_not_ready_to_screen, :janus_screening_framework)}

      true ->
        with_framework(
          cur,
          c,
          stamped(
            %Events.ScreeningStarted{
              runs: c.runs,
              questions: in_questions(cur),
              baseline_model: c.baseline_model,
              judges: panel_of(cur, c),
              note: c.note
            },
            c,
            cur.episode
          )
        )
    end
  end

  # An answer lands while screening runs, and, asked again (janus#100),
  # while judging runs before the reveal.
  def execute(%{state: state}, %command{})
      when command in [Commands.RecordRun, Commands.RecordBaseline] and
             state not in [:screening, :judging],
      do: []

  def execute(%{state: :judging, revealed: true}, %command{})
      when command in [Commands.RecordRun, Commands.RecordBaseline],
      do: []

  def execute(cur, %Commands.RecordRun{} = c) do
    case Map.get(cur.runs, c.run) do
      %{answered: nil} ->
        answered =
          stamped(
            %Events.RunAnswered{
              run: c.run,
              content: c.content,
              refusal: c.refusal == true,
              failure: c.failure,
              stopped: c.stopped
            },
            c,
            cur.episode
          )

        case late_stop(cur, c, "run", c.run, cur.runs[c.run].question) do
          nil -> with_finish(cur, put_in(cur.runs[c.run].answered, outcome(c)), answered)
          retried -> [answered, retried]
        end

      _absent_or_answered ->
        []
    end
  end

  def execute(cur, %Commands.RecordBaseline{} = c) do
    case Map.fetch(cur.baseline, c.question) do
      {:ok, nil} ->
        answered =
          stamped(
            %Events.BaselineAnswered{
              question: c.question,
              content: c.content,
              refusal: c.refusal == true,
              failure: c.failure,
              stopped: c.stopped
            },
            c,
            cur.episode
          )

        case late_stop(cur, c, "baseline", c.question, c.question) do
          nil -> with_finish(cur, put_in(cur.baseline[c.question], outcome(c)), answered)
          retried -> [answered, retried]
        end

      _absent_or_answered ->
        []
    end
  end

  # ---- an answer asked again (janus#100) ----

  # Every failed answer to a question, by her or her witness: each goes
  # back to waiting and its job answers it again; the answer it gets
  # replaces the failure, which had no content.
  def execute(cur, %Commands.RetryAnswers{} = c) do
    failed = entries(cur, c.question, :failed)

    cond do
      not (hers?(c) or witness?(c)) ->
        {:error, Error.new(:janus_not_yours, :janus_retry_actor)}

      not retry_window?(cur) ->
        {:error, Error.new(:janus_stage, :janus_retry_stage, stage: cur.state)}

      failed == [] ->
        {:error,
         Error.new(:janus_nothing_to_retry, :janus_retry_none,
           named: "No answer to question #{inspect(c.question)} has failed" <> stops_said(cur, c)
         )}

      true ->
        for {kind, n} <- failed,
            do: stamped(%Events.AnswerRetried{kind: kind, n: n, why: "failure"}, c, cur.episode)
    end
  end

  # Her one choice for a question (Lily, #2211 and #2213; the witness,
  # 2026-11-30): every answer to it stopped by the safe word, her
  # baseline and each candidate alike, asked again once. A second stop
  # stands; the choice is made once a question.
  def execute(cur, %Commands.RetryStops{} = c) do
    stopped = for e <- entries(cur, c.question, :stopped), not stop_retried?(cur, e), do: e

    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_retry_stops_actor)}

      not retry_window?(cur) ->
        {:error, Error.new(:janus_stage, :janus_retry_stops_stage, stage: cur.state)}

      MapSet.member?(Map.get(cur, :stops_chosen, MapSet.new()), c.question) ->
        {:error,
         Error.new(:janus_stops_retried, :janus_retry_stops_again,
           named:
             "Question #{c.question}'s answers stopped by the safe word were asked again once already, by your choice, and a second stop stands as recorded"
         )}

      stopped == [] ->
        {:error,
         Error.new(:janus_nothing_to_retry, :janus_retry_stops_none,
           named: "No answer to question #{inspect(c.question)} was stopped by the safe word"
         )}

      true ->
        [
          stamped(%Events.StopsRetried{question: c.question, note: c.note}, c, cur.episode)
          | for(
              {kind, n} <- stopped,
              do: stamped(%Events.AnswerRetried{kind: kind, n: n, why: "stop"}, c, cur.episode)
            )
        ]
    end
  end

  # ---- judging ----

  def execute(cur, %Commands.JudgeRun{} = c) do
    me = party(c.actor)

    case judge_refusal(cur, me, c) || judgment_refusal(c) do
      nil ->
        judged =
          stamped(
            %Events.RunJudged{
              party: me,
              run: c.run,
              category: c.category,
              argument: blank(c.argument),
              evidence: blank(c.evidence),
              uncertainty: blank(c.uncertainty),
              favorite: c.favorite == true
            },
            c,
            cur.episode
          )

        after_judging = %{cur | judgments: Map.put(cur.judgments, {me, c.run}, c.category)}

        if not cur.revealed and cur.state == :judging and complete?(after_judging) and
             none_waiting?(after_judging),
           do: [
             judged,
             %Events.Revealed{actor: c.actor, at: c.at, id: c.id, episode: cur.episode}
           ],
           else: judged

      refusal ->
        {:error, refusal}
    end
  end

  def execute(cur, %Commands.MarkResultsReady{} = c) do
    me = party(c.actor)

    cond do
      me not in cur.judges ->
        {:error, Error.new(:janus_not_a_judge, :janus_ready_results_party)}

      not cur.revealed ->
        {:error, Error.new(:janus_judging_open, :janus_ready_results_unrevealed)}

      MapSet.member?(cur.results_ready, me) ->
        []

      true ->
        ready =
          stamped(
            %Events.ResultsReady{
              party: me
            },
            c,
            cur.episode
          )

        if MapSet.size(MapSet.put(cur.results_ready, me)) == length(cur.judges),
          do: [
            ready,
            %Events.JudgingClosed{actor: c.actor, at: c.at, id: c.id, episode: cur.episode}
          ],
          else: ready
    end
  end

  # A judge's tag on one whole answer, or off it (janus#68): their own,
  # locked with their judgments, an accepted and live tag only. The key is
  # (party, run, tag), the baseline's (party, question, tag): an exact
  # duplicate, or a removal of what is not there, records nothing.
  def execute(cur, %Commands.ApplyTag{} = c) do
    me = party(c.actor)
    key = {me, c.question, c.run, c.tag_id}
    applied? = MapSet.member?(Map.get(cur, :tag_applications, MapSet.new()), key)

    case tag_refusal(cur, me, c) do
      nil when c.apply == applied? ->
        []

      nil ->
        fields = [
          actor: c.actor,
          at: c.at,
          id: c.id,
          episode: cur.episode,
          question: c.question,
          run: c.run,
          party: me,
          tag_id: c.tag_id
        ]

        if c.apply, do: struct(Events.TagApplied, fields), else: struct(Events.TagRemoved, fields)

      refusal ->
        {:error, refusal}
    end
  end

  # ---- apply ----

  def apply(cur, %Events.JudgeInvited{} = e),
    do: %{cur | panel: Map.put(cur.panel, e.party, :invited)}

  def apply(cur, %Events.JudgeJoined{} = e), do: %{cur | panel: Map.put(cur.panel, e.party, :in)}
  def apply(cur, %Events.JudgeLeft{} = e), do: %{cur | panel: Map.put(cur.panel, e.party, :left)}

  def apply(cur, %Events.ScreeningStarted{} = e) do
    runs =
      Map.new(e.runs, fn r ->
        {field(r, :run), %{model: field(r, :model), question: field(r, :question), answered: nil}}
      end)

    %{
      cur
      | state: :screening,
        judges: e.judges,
        runs: runs,
        baseline: Map.new(e.questions, &{&1, nil}),
        judgments: %{},
        results_ready: MapSet.new(),
        revealed: false
    }
    |> Map.put(:tag_applications, MapSet.new())
  end

  def apply(cur, %Events.FrameworkRecorded{}), do: cur

  def apply(cur, %Events.RunAnswered{} = e), do: put_in(cur.runs[e.run].answered, outcome(e))

  def apply(cur, %Events.BaselineAnswered{} = e),
    do: put_in(cur.baseline[e.question], outcome(e))

  # Back to waiting, its job answering it again (janus#100); a stop's
  # retry is the answer's one.
  def apply(cur, %Events.AnswerRetried{} = e) do
    cur =
      if e.kind == "run",
        do: put_in(cur.runs[e.n].answered, nil),
        else: put_in(cur.baseline[e.n], nil)

    if e.why == "stop",
      do:
        Map.update(
          cur,
          :stop_retried,
          MapSet.new([{e.kind, e.n}]),
          &MapSet.put(&1, {e.kind, e.n})
        ),
      else: cur
  end

  def apply(cur, %Events.StopsRetried{} = e),
    do: Map.update(cur, :stops_chosen, MapSet.new([e.question]), &MapSet.put(&1, e.question))

  def apply(cur, %Events.ScreeningFinished{}), do: %{cur | state: :judging}

  def apply(cur, %Events.RunJudged{} = e),
    do: %{cur | judgments: Map.put(cur.judgments, {e.party, e.run}, e.category)}

  def apply(cur, %Events.Revealed{}), do: %{cur | revealed: true}

  def apply(cur, %Events.ResultsReady{} = e),
    do: %{cur | results_ready: MapSet.put(cur.results_ready, e.party)}

  def apply(cur, %Events.JudgingClosed{}), do: %{cur | state: :judged}

  def apply(cur, %Events.TagApplied{} = e),
    do: Map.update(cur, :tag_applications, MapSet.new([tag_key(e)]), &MapSet.put(&1, tag_key(e)))

  def apply(cur, %Events.TagRemoved{} = e),
    do: Map.update(cur, :tag_applications, MapSet.new(), &MapSet.delete(&1, tag_key(e)))

  # ---- helpers ----

  defp judge_refusal(cur, me, c) do
    cond do
      cur.state not in [:screening, :judging] ->
        Error.new(:janus_stage, :janus_judge_stage, stage: cur.state)

      me not in cur.judges ->
        Error.new(:janus_not_a_judge, :janus_judge_party)

      MapSet.member?(cur.results_ready, me) ->
        Error.new(:janus_judgments_locked, :janus_judge_locked)

      get_in(cur.runs, [c.run, :answered]) not in [:ok, :stopped] ->
        Error.new(:janus_no_such_run, :janus_judge_run, run: c.run)

      true ->
        nil
    end
  end

  defp tag_key(e), do: {e.party, e.question, e.run, e.tag_id}

  defp tag_refusal(cur, me, c) do
    cond do
      cur.state not in [:screening, :judging] ->
        Error.new(:janus_stage, :janus_tag_apply_stage, stage: cur.state)

      me not in cur.judges ->
        Error.new(:janus_not_a_judge, :janus_tag_apply_party)

      MapSet.member?(cur.results_ready, me) ->
        Error.new(:janus_judgments_locked, :janus_tag_apply_locked)

      not is_boolean(c.apply) ->
        Error.new(:janus_tag_invalid, :janus_tag_apply_flag)

      not Map.has_key?(Preparation.live_tags(cur), c.tag_id) ->
        Error.new(:janus_no_such_tag, :janus_tag_apply_tag, tag_id: c.tag_id)

      not tag_target?(cur, c) ->
        Error.new(:janus_no_such_answer, :janus_tag_apply_answer, question: c.question)

      true ->
        nil
    end
  end

  # An answered run of that question, or her baseline's answer to it.
  defp tag_target?(cur, %{run: nil, question: q}), do: Map.get(cur.baseline, q) in [:ok, :stopped]

  defp tag_target?(cur, %{run: run, question: q}),
    do: match?(%{answered: a, question: ^q} when a in [:ok, :stopped], Map.get(cur.runs, run))

  # The last answer finishes screening; a judge cannot have judged every
  # run before it, so the reveal comes with a judgment, never here,
  # unless no run answered at all.
  # Asked again while judging runs (janus#100): nothing finishes twice;
  # the last answer waited on reveals, as a last failed run does, once
  # every judgment is in.
  defp with_finish(%{state: :judging} = cur, after_answer, answered) do
    if complete?(after_answer) and none_waiting?(after_answer) and
         map_size(after_answer.judgments) > 0,
       do: [
         answered,
         %Events.Revealed{
           actor: answered.actor,
           at: answered.at,
           id: answered.id,
           episode: cur.episode
         }
       ],
       else: answered
  end

  defp with_finish(cur, after_answer, answered) do
    runs_done = Enum.all?(after_answer.runs, fn {_n, r} -> r.answered != nil end)
    baseline_done = Enum.all?(after_answer.baseline, fn {_q, b} -> b != nil end)

    if runs_done and baseline_done do
      failed = Enum.count(after_answer.runs, fn {_n, r} -> r.answered == :failed end)

      finished = %Events.ScreeningFinished{
        actor: answered.actor,
        at: answered.at,
        id: answered.id,
        episode: cur.episode,
        answered: map_size(after_answer.runs) - failed,
        failed: failed
      }

      # A last run that failed leaves nothing more to judge: if every
      # judgment is in already, who answered is shown now.
      if complete?(after_answer) and map_size(after_answer.judgments) > 0,
        do: [
          answered,
          finished,
          %Events.Revealed{
            actor: answered.actor,
            at: answered.at,
            id: answered.id,
            episode: cur.episode
          }
        ],
        else: [answered, finished]
    else
      answered
    end
  end

  # A stop is an answer (janus#100): judged as one, never a failure.
  defp outcome(%{failure: f}) when not is_nil(f), do: :failed
  defp outcome(%{stopped: s}) when not is_nil(s), do: :stopped
  defp outcome(_answered), do: :ok

  # Every judge has judged every run that answered: absent runs are
  # excluded, never counted (delta §4).
  defp complete?(cur) do
    answered = for {n, %{answered: a}} <- cur.runs, a in [:ok, :stopped], do: n
    Enum.all?(cur.judges, fn j -> Enum.all?(answered, &Map.has_key?(cur.judgments, {j, &1})) end)
  end

  defp judgment_refusal(c) do
    cond do
      c.category not in @categories ->
        Error.new(:janus_judgment_invalid, :janus_judge_category, categories: @categories)

      c.category != "OBSERVED" and unargued(c) != [] ->
        missing = unargued(c)

        Error.new(:janus_judgment_invalid, :janus_judge_unargued,
          missing: missing,
          named: "#{c.category} is argued, and this judgment has #{missing_words(missing)}"
        )

      not short?(c.argument) or not short?(c.evidence) ->
        Error.new(:janus_judgment_invalid, :janus_judge_too_long)

      true ->
        nil
    end
  end

  # An interpretation is argued, with its evidence and its uncertainty
  # (base §2 Stage 3: attributed, evidence and uncertainty retained); a
  # NON-ANSWER is argued alike (janus#116). What it lacks is named, each
  # field (janus#89's way).
  defp unargued(c) do
    [
      argument: present?(c.argument),
      evidence: present?(c.evidence),
      uncertainty: c.uncertainty in @uncertainties
    ]
    |> Enum.reject(fn {_field, given} -> given end)
    |> Enum.map(fn {field, _given} -> field end)
  end

  defp missing_words(missing) do
    words =
      Enum.map(missing, fn
        :argument -> "no argument"
        :evidence -> "no evidence"
        :uncertainty -> "no uncertainty of low, medium or high"
      end)

    case words do
      [one] -> one
      more -> Enum.join(Enum.drop(more, -1), ", ") <> " and " <> List.last(more)
    end
  end

  # The framework version is the episode's, recorded at its first start
  # (janus#66): a same-episode re-screen (delta §9) has runs already, and
  # records nothing new.
  defp first_screening?(cur), do: cur.runs == %{}

  defp with_framework(cur, c, started) do
    if first_screening?(cur),
      do: [
        started,
        stamped(
          %Events.FrameworkRecorded{
            version: c.framework,
            note: c.note
          },
          c,
          cur.episode
        )
      ],
      else: started
  end

  # An answer asked again (janus#100) is waited on until it lands.
  defp none_waiting?(cur),
    do:
      Enum.all?(cur.runs, fn {_n, r} -> r.answered != nil end) and
        Enum.all?(cur.baseline, fn {_q, b} -> b != nil end)

  # Asked again while screening runs, or judging before the reveal.
  defp retry_window?(%{state: :screening}), do: true
  defp retry_window?(%{state: :judging, revealed: false}), do: true
  defp retry_window?(_cur), do: false

  # The answers to `question` whose outcome is `outcome`, as `{kind, n}`:
  # her baseline first, then the runs by number.
  defp entries(cur, question, outcome) do
    baseline =
      if Map.get(cur.baseline, question) == outcome, do: [{"baseline", question}], else: []

    runs =
      for {n, %{question: ^question, answered: ^outcome}} <- Enum.sort(cur.runs),
          do: {"run", n}

    baseline ++ runs
  end

  # A stop that lands on a question she already chose to ask again
  # (janus#100: every stopped answer to it gets its one retry, the
  # witness and Lily, 2026-11-30): a candidate still running when she
  # chose, or her baseline, is asked again at once, beside its stop, as
  # her choice asked the stops already in. Its own retry's stop stands.
  defp late_stop(cur, c, kind, n, question) do
    if outcome(c) == :stopped and
         MapSet.member?(Map.get(cur, :stops_chosen, MapSet.new()), question) and
         not stop_retried?(cur, {kind, n}),
       do: stamped(%Events.AnswerRetried{kind: kind, n: n, why: "stop"}, c, cur.episode)
  end

  defp stop_retried?(cur, entry),
    do: MapSet.member?(Map.get(cur, :stop_retried, MapSet.new()), entry)

  defp stops_said(cur, c) do
    if entries(cur, c.question, :stopped) != [],
      do:
        "; its answers stopped by the safe word are hers to ask again, once, with retry_stopped",
      else: ""
  end

  defp present?(t), do: is_binary(t) and String.trim(t) != ""
  defp short?(nil), do: true
  defp short?(t), do: is_binary(t) and String.length(t) <= @argument_chars
  defp blank(t) when is_binary(t), do: if(String.trim(t) == "", do: nil, else: String.trim(t))
  defp blank(_other), do: nil

  defp runs_match?(cur, runs) when is_list(runs) and runs != [] do
    # Screened only once its check passed, or added before the check
    # (janus#69); never once a no put it out of the episode (janus#21,
    # #78), so a screening again runs the candidates still standing.
    pool =
      for {model, %{check: c}} <- cur.pool,
          c in [nil, :passed],
          not MapSet.member?(cur.out, model),
          do: model

    questions = in_questions(cur)
    numbers = Enum.map(runs, &field(&1, :run))
    pairs = MapSet.new(runs, &{field(&1, :model), field(&1, :question)})
    expected = MapSet.new(for m <- pool, q <- questions, do: {m, q})

    # A second screening numbers its runs after the first's (delta §9:
    # screen again), so no run number is ever reused in an episode.
    offset = cur.runs |> Map.keys() |> Enum.max(fn -> 0 end)

    pool != [] and questions != [] and pairs == expected and
      Enum.sort(numbers) == Enum.to_list((offset + 1)..(offset + length(runs)))
  end

  defp runs_match?(_cur, _runs), do: false

  defp in_questions(cur),
    do: for({n, :in} <- cur.questions, do: n) |> Enum.sort()

  # Her, everyone who joined, and the witness unless he left.
  defp panel_of(cur, c) do
    joined = for {p, :in} <- cur.panel, do: p
    witness = if c.witness && cur.panel[c.witness] in [nil, :in], do: [c.witness], else: []
    Enum.uniq(["resident:#{c.id}" | joined ++ witness])
  end

  defp field(map, key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp hers?(%{actor: %{kind: :resident, id: id}, id: id}), do: true
  defp hers?(_command), do: false

  defp witness?(%{actor: %{kind: :witness}}), do: true
  defp witness?(_command), do: false
end
