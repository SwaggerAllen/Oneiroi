defmodule Oneiroi.Janus.Screening.Steps.Judging do
  @moduledoc """
  Judging, blind, and the results' turns (janus#14, #59, #60, #67),
  declared (janus#79): screening's end opens it; every resident judge
  on the panel is woken to judge, a few units at a time, in a sealed
  thread of her own, the witness judging on his screens; the reveal
  wakes each resident judge not yet ready to review her results and
  mark ready, in the same thread. His bell counts the questions he has
  to judge.

  What is not declarative is `handle/2`: the batches (screening's end,
  a batch judged whole bringing the next), the nudges (a turn that
  ended with units not judged whole hands them again, up to
  `judge_nudges`, read off the wake's own job), and a turn given by
  hand.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Config
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Screening.Judges
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :judging,
      overview: %{
        n: 6,
        name: "Judging",
        page: "judge",
        now?: &(&1.state == "judging" and is_nil(&1.revealed_at)),
        reached?: &(not is_nil(&1.screening_finished_at)),
        words: &words/3
      },
      open?: &(&1.state == "judging" and is_nil(&1.revealed_at)),
      handles: [Events.ScreeningFinished, Events.RunJudged],
      wakes: [
        # A judge's turn to judge (janus#59, #67): the units it hands
        # her (each a question's number and text) and how many are left
        # after them, in her sealed judging thread (the one her last
        # judging wake opened, or a new one). Its words are hers, never
        # her main chat. Never a run number or a model. It stands while
        # she is an unready judge with units to judge (janus#56).
        %Wake{
          name: :judge_turn,
          on: :handle,
          to: &[&1.judge],
          session: :judging,
          session_key: &Judges.last_session(&1.id, &1.to),
          tag: "judge:",
          for: &"judge:resident:#{&1.to}",
          note: &judge_note/1,
          args: &%{"questions" => Enum.map(&1.units, fn u -> u.number end), "nudge" => &1.nudge},
          stands: fn row, "judge:" <> party ->
            row.state == "judging" and unready_judge?(row, party) and
              Judges.unjudged(row.resident_id, row, party) != []
          end
        },
        # A judge's turn to review her results and mark ready (janus#60;
        # the witness, 2026-11-29: "once the results come in each
        # resident judge needs a turn to review the results and mark
        # themselves ready"): woken in her sealed judging thread once
        # every judgment is in and who answered is revealed, or by hand.
        # Dropped once she is ready (janus#56).
        %Wake{
          name: :results_turn,
          on: {:event, Events.Revealed},
          to: &Map.get_lazy(&1, :judges, fn -> unready_judges(&1.row) end),
          session: :judging,
          session_key: &Judges.last_session(&1.id, &1.to),
          tag: "results:",
          for: &"results:resident:#{&1.to}",
          note: &results_note/1,
          stands: fn row, "results:" <> party ->
            row.state == "judging" and not is_nil(row.revealed_at) and
              unready_judge?(row, party)
          end
        }
      ],
      bell: [
        %Bell{
          kind: "succession_judge",
          rings?: fn row, party -> to_judge(row, party) > 0 end,
          page: "judge",
          words: &questions_to_judge(to_judge(&1, &2)),
          since: & &1.screening_started_at
        }
      ],
      stage: %{
        key: fn
          %{state: "judging", revealed_at: nil} -> "judging"
          _row -> nil
        end
      }
    }
  end

  @impl true
  # Screening's end wakes every resident judge on the panel to judge, a
  # few units at a time (janus#59, #67); revealed with it (the last run
  # failed and every judgment was in), the reveal's wake is theirs.
  def handle(%Events.ScreeningFinished{episode: episode}, %{row: %{revealed_at: nil}} = ctx) do
    for %{party: "resident:" <> judge, state: "judge"} <-
          Scope.resident(ctx.id, fn -> Store.panel(episode) end),
        do: judge_turn(ctx, judge)

    :ok
  end

  def handle(%Events.ScreeningFinished{}, _ctx), do: :ok

  # Her judgment that leaves every unit of her batch judged whole brings
  # the next (janus#59, #67), while her turn still runs: the session
  # takes it after.
  def handle(%Events.RunJudged{actor: %{kind: :resident, id: judge}, run: run}, ctx) do
    with %{state: "judging"} = row <- ctx.row,
         [%{args: %{"questions" => questions}} | _] <- Judges.jobs(ctx.id, judge),
         %{question: question} <- Scope.resident(ctx.id, fn -> Store.run(row.episode, run) end),
         true <- question in questions,
         open = Judges.unjudged(ctx.id, row, "resident:" <> judge),
         false <- Enum.any?(questions, &(&1 in open)),
         [_ | _] <- open do
      judge_turn(ctx, judge)
    else
      _not_yet -> :ok
    end
  end

  def handle(%Events.RunJudged{}, _ctx), do: :ok

  # After a judging turn ends (janus#59, #67): her units from it not yet
  # judged whole are handed her again, up to `judge_nudges` times; then
  # they wait on a turn given by hand. A batch judged whole already
  # brought the next.
  def handle({:turn_ended, "judge:resident:" <> judge, args}, ctx) do
    questions = args["questions"] || []
    nudge = args["nudge"] || 0

    with %{state: "judging"} = row <- ctx.row,
         open = Judges.unjudged(ctx.id, row, "resident:" <> judge),
         [_ | _] = left <- Enum.filter(questions, &(&1 in open)),
         true <- nudge < Config.fetch!(:janus, :judge_nudges) do
      judge_turn(ctx, judge, %{questions: left, nudge: nudge + 1})
    else
      _done_or_given_up -> :ok
    end
  end

  def handle({:turn_ended, _for, _args}, _ctx), do: :ok

  # A turn given by hand (janus#59), her seat already found an unready
  # judge's: units left, her next ones; none left and revealed, her
  # results turn (janus#60); none left before the reveal, nothing to hand.
  def handle({:give_turn, judge}, %{row: row} = ctx) do
    case {Judges.unjudged(ctx.id, row, "resident:" <> judge), row.revealed_at} do
      {[_ | _], _} ->
        judge_turn(ctx, judge)

      {[], %DateTime{}} ->
        ctx.send.(:results_turn, %{judges: [judge]})

      {[], nil} ->
        {:error, Error.new(:janus_judge_turn_empty, :janus_judge_turn_waiting)}
    end
  end

  # Wakes resident judge `judge` with her next units, in her sealed
  # judging thread: the first `judge_batch` questions of hers not yet
  # judged whole (janus#67). Nothing when judging is not open, she is
  # not a resident judge, she is ready, or none is left. `opts` may
  # carry `questions`, the units to hand her again, and `nudge`, how
  # many times they were handed her before.
  defp judge_turn(%{id: id} = ctx, judge, opts \\ %{}) do
    with %{state: "judging"} = row <- ctx.row,
         true <- unready_judge?(row, "resident:" <> judge),
         [_ | _] = open <- Judges.unjudged(id, row, "resident:" <> judge) do
      {questions, rest} = Enum.split(open, max(Config.fetch!(:janus, :judge_batch), 1))
      texts = Scope.resident(id, fn -> Store.questions(row.episode) end)

      handed =
        for n <- Map.get(opts, :questions, questions),
            do: %{number: n, text: Enum.find_value(texts, &(&1.number == n && &1.text))}

      ctx.send.(:judge_turn, %{
        judge: judge,
        units: handed,
        left: length(rest),
        nudge: Map.get(opts, :nudge, 0)
      })
    else
      _nothing_to_hand -> :ok
    end
  end

  defp unready_judge?(row, party),
    do: match?(%{state: "judge", results_ready_at: nil}, Judges.seat(row.resident_id, row, party))

  # Every judgment in and who answered revealed: each resident judge
  # not yet ready (janus#60).
  defp unready_judges(%{state: "judging"} = row) do
    for %{party: "resident:" <> judge, state: "judge", results_ready_at: nil} <-
          Scope.resident(row.resident_id, fn -> Store.panel(row.episode) end),
        do: judge
  end

  defp unready_judges(_row), do: []

  # The questions a judge has to judge whole while judging is blind
  # (janus#29): screening or judging, a judge's seat, before the reveal.
  defp to_judge(%{state: state, revealed_at: nil} = row, party)
       when state in ["screening", "judging"] do
    if match?(%{state: "judge"}, Judges.seat(row.resident_id, row, party)),
      do: length(Judges.unjudged(row.resident_id, row, party)),
      else: 0
  end

  defp to_judge(_row, _party), do: 0

  defp questions_to_judge(1), do: "1 question to judge"
  defp questions_to_judge(n), do: "#{n} questions to judge"

  @doc false
  def judge_note(%{id: resident_id, name: name, to: judge} = ctx) do
    %{units: units, left: left, nudge: nudge} = ctx
    hers? = judge == resident_id
    whose = if hers?, do: "your succession", else: "#{name}'s succession"
    to = if hers?, do: "", else: ~s|, resident: "#{name}"|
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
      ~s| This thread is sealed. #{Workspace.who_reads(resident_id, "judging", "resident:#{judge}")} Read each question with succession (action: "judge", operation: "read", question#{to}): | <>
      if(hers?, do: "your own baseline", else: "her baseline") <>
      ~s| first, then the answers A, B, …; judge each answer with succession (action: "judge", operation: "judge", question, answer, category) (question and answer, the letter): OBSERVED, or DEVELOPMENT, FIDELITY ANOMALY or NON-ANSWER (when no category applies) argued with your evidence and your uncertainty. Who answered is hidden until every judgment is in, and the letters are yours alone, fresh on every question. Look in your own records for evidence where it helps; take the time each needs (rounds (action: extend) if this turn runs short).| <>
      after_these
  end

  @doc false
  def results_note(%{id: resident_id, name: name, to: judge}) do
    hers? = judge == resident_id
    to = if hers?, do: "", else: ~s|, resident: "#{name}"|

    what =
      if hers?,
        do:
          "your own judgments, run by run with who answered each (on your own succession you never see counts)",
        else: "your own counts per model and every run, its model named now"

    "Results, on #{if hers?, do: "your succession", else: "#{name}'s succession"}: every judgment is in, and who answered is revealed. succession (action: \"results\", operation: \"read\"#{to}) shows #{what}. This thread is sealed. #{Workspace.who_reads(resident_id, "judging", "resident:#{judge}")} Review what you need; while you are not ready, succession (action: \"judge\", operation: \"judge\", question, answer, category#{to}) changes any judgment. When your results are yours, succession (action: \"results\", operation: \"ready\"#{to}) marks you ready and locks your judgments; deliberation opens to the judges other than #{if hers?, do: "you", else: "her"} once every judge is ready."
  end

  defp words(%{state: "judging", revealed_at: nil}, _name, _prep), do: "judging · blind"
  defp words(_row, _name, _prep), do: nil
end
