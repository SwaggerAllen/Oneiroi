defmodule Oneiroi.Janus.Screening do
  @moduledoc """
  The panel, screening and judging (janus#12 to #15, #59, #67, #68,
  #100): the aggregate's screening phase (`Rules`), and its command edge
  and reads (`Service`): the invitations and the panel, the screening
  runs and their answers, the judges' units, judgments, tags and results.

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. Its steps are declared to the steps registry (`own_steps/0`),
  its nightly job to the system's crons (`crons/0`); its workers are
  enqueued by name.
  """
  use Oneiroi.Subsystem, system: :janus, slug: :screening

  use Boundary,
    deps: [
      Oneiroi.Janus.BrainPort,
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Preparation,
      Oneiroi.Janus.Steps,
      Oneiroi.Janus.Store,
      Oneiroi.Janus.Workspace,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu
    ],
    exports: []

  alias Oneiroi.Janus.Screening.Errors
  alias Oneiroi.Janus.Screening.Judges
  alias Oneiroi.Janus.Screening.Rules
  alias Oneiroi.Janus.Screening.Service
  alias Oneiroi.Janus.Screening.Steps.Screening, as: ScreeningStep
  alias Oneiroi.Janus.Screening.ToolUse
  alias Oneiroi.Janus.Screening.Units
  alias Oneiroi.Janus.Screening.Worker

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "The steps this subsystem declares (janus#75), for the steps registry (apsu#93)."
  @spec own_steps() :: [{atom(), module()}]
  def own_steps,
    do: [
      screening: Oneiroi.Janus.Screening.Steps.Screening,
      judging: Oneiroi.Janus.Screening.Steps.Judging,
      results: Oneiroi.Janus.Screening.Steps.Results
    ]

  @doc "The jobs this subsystem runs on a schedule, by queue (apsu#93): the day before's tool calls by model (janus#11)."
  @spec crons() :: [{atom(), [{String.t(), module()}]}]
  def crons, do: [{:janus_nightly, [{"45 3 * * *", Oneiroi.Janus.Screening.ToolUseWorker}]}]

  @doc "A judge's units, one a question, under their aliases (janus#14, #67)."
  @spec units(map(), String.t() | nil) :: [map()]
  defexport(units(row, party), do: Judges.units(row, party))

  @doc "A judge's seat on her panel, or nil (janus#59)."
  @spec seat(String.t(), map(), String.t()) :: map() | nil
  defexport(seat(resident_id, row, party), do: Judges.seat(resident_id, row, party))

  @doc "The run a letter of a judge's unit names, or why not (janus#67)."
  @spec resolve([map()], term(), term()) :: {:ok, pos_integer()} | {:refused, String.t()}
  defexport(resolve(units, question, answer), do: Units.resolve(units, question, answer))

  @doc "Every model's tool calls on Oneiroi, `{calls, failed}` by model (janus#11)."
  @spec tool_use_totals() :: map()
  defexport(tool_use_totals(), do: ToolUse.totals())

  @doc "The screening runs that failed, as the overview names them (janus#58)."
  @spec failures(map()) :: [%{question: pos_integer(), whose: String.t(), why: String.t()}]
  defexport(failures(row), do: ScreeningStep.failures(row))

  @doc "A screening run's or her baseline's answer enqueued (janus#13, #100)."
  @spec enqueue(String.t(), pos_integer(), String.t(), pos_integer(), term(), term()) ::
          :ok | {:error, term()}
  defexport(enqueue(resident_id, episode, kind, n, after_run, retry \\ nil),
    do: Worker.enqueue(resident_id, episode, kind, n, after_run, retry)
  )

  @doc "The classifications a run takes: four categories, not a scale."
  defexport(categories(), span: false, do: Rules.categories())

  @doc "The panel and screening's part of a fresh episode."
  defexport(fresh(), span: false, do: Rules.fresh())

  @doc "An actor's party: `resident:<id>` or `witness:<id>`."
  defexport(party(arg1), span: false, do: Rules.party(arg1))

  @doc false
  defexport(execute(cur, c), span: false, do: Rules.execute(cur, c))

  @doc false
  defexport(apply(cur, e), span: false, do: Rules.apply(cur, e))

  @doc "She invites a member of her household onto the panel, by the name the house uses."
  @spec invite_judge(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(invite_judge(resident_id, name, actor),
    do: Service.invite_judge(resident_id, name, actor)
  )

  @doc "A party joins the panel: invited, or the witness."
  @spec join_panel(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(join_panel(resident_id, actor), do: Service.join_panel(resident_id, actor))

  @doc "A party leaves the panel before screening, with why; the witness's is his decline."
  @spec leave_panel(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(leave_panel(resident_id, note, actor),
    do: Service.leave_panel(resident_id, note, actor)
  )

  @doc ~S"""
  She starts screening (janus#13): every model in the pool × every
  question in the set, shuffled and numbered, and her baseline on her
  own model. Returns what to answer, `{episode, kind, n, after}` each,
  `after` the last run number before this screening's (0 on the first;
  a screening again numbers after it, janus#78), for the export to
  enqueue (`ScreeningWorker` calls this module, so enqueuing here would
  be a cycle). The witness is on the panel unless he left.
  """
  @spec start_screening(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), non_neg_integer()}]}
          | {:error, term()}
  defexport(start_screening(resident_id, note, actor),
    do: Service.start_screening(resident_id, note, actor)
  )

  @doc ~S"""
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
  defexport(answer(resident_id, episode, kind, n),
    do: Service.answer(resident_id, episode, kind, n)
  )

  @doc ~S"""
  Every failed answer to `question` asked again (janus#100), by her or
  her witness until the reveal: the jobs to enqueue, each answer's
  failure replaced by what it answers now. Refused in words when none
  has failed.
  """
  @spec retry_answers(String.t(), term(), Oneiroi.Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), String.t()}]} | {:error, term()}
  defexport(retry_answers(resident_id, question, actor),
    do: Service.retry_answers(resident_id, question, actor)
  )

  @doc ~S"""
  Her one choice for `question` (janus#100): every answer to it stopped
  by her safe word, her baseline and each candidate alike, asked again
  once, beside the stop. A second stop stands; asked twice, refused.
  """
  @spec retry_stops(String.t(), term(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), String.t()}]} | {:error, term()}
  defexport(retry_stops(resident_id, question, note, actor),
    do: Service.retry_stops(resident_id, question, note, actor)
  )

  @doc ~S"""
  A judge's judgment of one run (janus#14), changeable until their
  results are ready. The run is the aggregate's own address: a judge
  names an answer by question and alias (`judge_answer/5`, janus#67),
  and the run number never reaches them before the reveal.
  """
  @spec judge_run(String.t(), integer(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(judge_run(resident_id, run, attrs, actor),
    do: Service.judge_run(resident_id, run, attrs, actor)
  )

  @doc ~S"""
  A judge's judgment of one answer (janus#67): `answer` is the alias this
  judge's unit for `question` shows ("A", "B", …), mapped here to its
  run. An alias or question that is not one of theirs is refused in
  words naming what there is.
  """
  @spec judge_answer(String.t(), term(), term(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(judge_answer(resident_id, question, answer, attrs, actor),
    do: Service.judge_answer(resident_id, question, answer, attrs, actor)
  )

  @doc "A judge marks their results ready (janus#15): their judgments lock. Answers whether judging closed with it, for the system to open the room."
  @spec mark_results_ready(String.t(), Oneiroi.Actor.t()) :: {:ok, boolean()} | {:error, term()}
  defexport(mark_results_ready(resident_id, actor),
    do: Service.mark_results_ready(resident_id, actor)
  )

  @doc ~S"""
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
  defexport(judging(resident_id, party), do: Service.judging(resident_id, party))

  @doc ~S"""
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
  @spec evidence(String.t(), term(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(evidence(resident_id, question, party, actor),
    do: Service.evidence(resident_id, question, party, actor)
  )

  @doc "The panel as recorded, with each judge's ready mark."
  @spec panel(String.t()) :: [Oneiroi.Janus.Store.Panel.t()]
  defexport(panel(resident_id), do: Service.panel(resident_id))

  @doc ~S"""
  A judge's tag on one whole answer, or off it (janus#68): `answer` is
  the letter their unit for `question` shows, or "baseline" for her
  baseline; `tag_id` an accepted, live tag's. An exact duplicate records
  nothing. Locked with their judgments.
  """
  @spec tag_answer(String.t(), term(), term(), term(), term(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(tag_answer(resident_id, question, answer, tag_id, apply, actor),
    do: Service.tag_answer(resident_id, question, answer, tag_id, apply, actor)
  )

  @doc ~S"""
  A turn given by hand (janus#59): her witness, or she herself, wakes a
  resident judge on her panel with her next units. Refused for anyone
  else, for a seat that is not a resident judge's, and when nothing is
  left to hand her.
  """
  @spec give_judge_turn(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(give_judge_turn(resident_id, party, actor),
    do: Service.give_judge_turn(resident_id, party, actor)
  )

  @doc ~S"""
  Judging's progress, judge by judge (janus#59, #67), for her witness,
  her and her panel alike: each judge's share (every unit, a question
  with runs that answered), how many they judged whole, their ready, and
  for a resident judge when last woken to judge and whether a judging
  wake of theirs waits or runs now. Counts only, never a category, a run
  or a model. Nil before judging, or for anyone else.
  """
  @spec judging_progress(String.t(), String.t() | nil) :: map() | nil
  defexport(judging_progress(resident_id, reader),
    do: Service.judging_progress(resident_id, reader)
  )
end
