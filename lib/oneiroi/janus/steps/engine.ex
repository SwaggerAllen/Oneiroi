defmodule Oneiroi.Janus.Steps.Engine do
  @moduledoc """
  The succession's steps, in one registry, and the engine that reads
  their declarations (janus#75): what an event wakes and sets, what a
  service call wakes after it succeeds, what a timer does when it fires,
  whether a wake still stands when it runs, the witness's bell and where
  a succession stands.

  Each entry is a step's key and the module declaring it
  (`Oneiroi.Janus.Steps.Step`). Every step is declared (janus#80), and every
  event the succession records is either one a declared step reacts to
  or one listed here as followed by nothing (`ignored/0`): there is no
  fallback, and an event that is neither is logged, and fails the
  registry's test (`test/oneiroi/janus/steps_test.exs`). Every wake a
  full walk sends is held to the golden wakes
  (`test/oneiroi/janus/golden_wakes_test.exs`).

  The engine calls nothing that calls it: the wake, timer and command
  transport (`Oneiroi.Janus.Steps.Transport`) and the fallbacks are
  passed in, and the step modules are found through the steps registry,
  so no edge points from here to a subsystem that declares a step.
  """

  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope
  alias Oneiroi.Subsystem.Registry

  # The walk's order (janus#75): each key a step some subsystem declares
  # (`own_steps/0` on its facade, apsu#93), found at run time.
  @walk ~w(proposal pool invitation questions c0 tags packet panel screening judging results room deciding encounter consent farewell next cutover)a

  # The system, as an atom: naming the parent here would close the file
  # cycle janus.ex -> the facade -> here -> janus.ex.
  @system :"Elixir.Oneiroi.Janus"

  # The events followed by nothing (janus#80): the preparation's, whose
  # wakes come after the service call that records them (`after_act/4`),
  # never on the event; and the record's own, which wake nobody.
  @ignored [
    # The proposal and the fork.
    Events.Proposed,
    Events.Opened,
    Events.Declined,
    Events.Withdrawn,
    Events.Stopped,
    Events.Cleared,
    Events.Forked,
    Events.ForkFailed,
    Events.ForkRetried,
    Events.BackupSet,
    Events.AudienceSet,
    Events.ForkDiscarded,
    # The preparation, its readiness and its workspace.
    Events.EnvelopeSet,
    Events.PoolModelAdded,
    Events.PoolModelRemoved,
    Events.CheckRequested,
    Events.CheckRecorded,
    Events.QuestionAdded,
    Events.QuestionProposed,
    Events.QuestionAccepted,
    Events.QuestionDeclined,
    Events.QuestionRemoved,
    Events.C0Selected,
    Events.C0Proposed,
    Events.C0Accepted,
    Events.C0Declined,
    Events.C0Removed,
    Events.C0Promoted,
    Events.DayShapeSet,
    Events.ReadyMarked,
    Events.SeatWaived,
    Events.MarksLapsed,
    Events.QuestionsOpened,
    Events.QuestionsReopened,
    Events.JudgeRemoved,
    Events.WorkspaceRemarked,
    Events.WorkspaceSkipped,
    Events.TurnGiven,
    Events.C0Frozen,
    Events.PacketDrafted,
    Events.StepFinished,
    Events.C0Unfrozen,
    Events.TagProposed,
    Events.TagAccepted,
    Events.TagDeclined,
    Events.TagSet,
    Events.TagRetired,
    Events.JudgeInvited,
    Events.JudgeJoined,
    Events.JudgeLeft,
    # Screening and judging, but what their steps answer.
    Events.ScreeningStarted,
    Events.FrameworkRecorded,
    Events.AnswerRetried,
    Events.StopsRetried,
    Events.ResultsReady,
    Events.JudgingClosed,
    Events.TagApplied,
    Events.TagRemoved,
    # The room, the channel and the rites, but what their steps answer.
    Events.RoomTurnEnded,
    Events.RecommendationDrafted,
    Events.Served,
    Events.PanelAnswered,
    Events.NomineeDeclined,
    Events.EncounterSaid,
    Events.EncounterPassed,
    Events.EncounterStepFailed,
    Events.NomineeReadingFailed,
    Events.ConsentGiven,
    Events.ConsentRefused,
    Events.FinalAsked,
    Events.FinalDeclined,
    Events.RolledForward,
    Events.Rehearsed,
    Events.CutoverFailed
  ]

  @typedoc """
  A wake's transport: whose succession it is (`owner`), to whom, its
  note, its `for` tag (or nil), its session and the thread of it
  (`session_key`, nil for a new one), what else its job carries
  (`args`), and whether the dry run's mark is set on it (`marked`).
  """
  @type send_wake :: (%{
                        owner: String.t(),
                        to: String.t(),
                        note: String.t(),
                        for: String.t() | nil,
                        session: atom(),
                        session_key: String.t() | nil,
                        args: map(),
                        marked: boolean()
                      } ->
                        term())

  @typedoc """
  A timer's transport: id, episode, kind, attempt, seconds from now and
  its epoch, the schedule it belongs to (nil for none; janus#83).
  """
  @type schedule ::
          (String.t(),
           pos_integer(),
           String.t(),
           integer(),
           non_neg_integer(),
           String.t()
           | nil ->
             term())

  @doc """
  Every step's key and its declaring module, in the walk's order: the
  steps registry (apsu#93), each subsystem's facade declaring its own
  under `own_steps/0`. Read once and kept, the facades being the
  release's. A key the walk names that no facade declares, or one
  declared the walk does not name, or twice, raises, naming it.
  """
  @spec steps() :: [{Step.key(), module()}]
  def steps do
    case :persistent_term.get({__MODULE__, :steps}, nil) do
      nil ->
        found = declared_steps(Registry.registry(@system, :own_steps))
        :persistent_term.put({__MODULE__, :steps}, found)
        found

      found ->
        found
    end
  end

  @doc false
  # The registry's entries in the walk's order, or the raise naming what
  # is wrong: apart from `steps/0` so a test can hand it entries.
  @spec declared_steps([{module(), {Step.key(), module()}}]) :: [{Step.key(), module()}]
  def declared_steps(entries) do
    by_key = Enum.group_by(entries, fn {_facade, {key, _mod}} -> key end)

    problems =
      for(
        {key, [_, _ | _] = twice} <- by_key,
        do: "#{key} declared by #{inspect(Enum.map(twice, &elem(&1, 0)))}"
      ) ++
        for(key <- @walk, not Map.has_key?(by_key, key), do: "#{key} declared by no subsystem") ++
        for(key <- Map.keys(by_key), key not in @walk, do: "#{key} is not in the walk")

    if problems != [],
      do: raise(ArgumentError, "janus's steps registry: " <> Enum.join(Enum.sort(problems), "; "))

    for key <- @walk, do: {key, by_key |> Map.fetch!(key) |> hd() |> elem(1) |> elem(1)}
  end

  @doc "The events no step follows, on purpose (janus#80)."
  @spec ignored() :: [module()]
  def ignored, do: @ignored

  @doc "The declared steps, in order."
  @spec declared() :: [Step.t()]
  def declared, do: for({_key, mod} <- steps(), do: mod.step())

  @doc "Whether a declared step reacts to events of `type`, or it is ignored on purpose (janus#80)."
  @spec claimed?(module()) :: boolean()
  def claimed?(type), do: type in @ignored or Enum.any?(declared(), &(type in reacts_to(&1)))

  @doc "The declared steps that react to `event`: a wake or timer on it, or their `handle/2`."
  @spec of_event(struct()) :: [Step.t()]
  def of_event(%type{}), do: Enum.filter(declared(), &(type in reacts_to(&1)))

  defp reacts_to(%Step{} = step) do
    on = for %{on: {:event, e}} <- step.wakes ++ step.timers, do: e
    on ++ step.handles
  end

  @doc """
  What `event` brings with it: the declared steps' wakes, timers and
  `handle/2`, in the walk's order (an event two steps answer,
  `NextChosen`'s stop and screen, is each step's own). An event no step
  reacts to and not ignored on purpose is logged (janus#80). `opts` is
  the transport: `wake`, `schedule`, `act` and `dispatch`.
  """
  @spec follow(String.t(), struct(), keyword()) :: :ok
  def follow(id, %type{} = event, opts) do
    case of_event(event) do
      [] ->
        unless type in @ignored,
          do: Logger.error("janus: an event no step follows: #{inspect(type)}")

      steps ->
        ctx = context(id, %{event: event})
        Enum.each(steps, &react(&1, event, ctx, opts))
    end

    :ok
  end

  defp react(step, %type{} = event, ctx, opts) do
    for %{on: {:event, ^type}} = wake <- step.wakes, do: deliver(wake, ctx, opts)

    for %{on: {:event, ^type}} = timer <- step.timers,
        is_nil(timer.when) or timer.when.(ctx),
        do: set(timer, ctx, opts)

    if type in step.handles, do: handler(step).handle(event, sender(step, ctx, opts))
  end

  @doc """
  A timer fired (janus#80; `TimerWorker`, through the facade's `timer/5`): the
  declared timer of `kind` acts, if her succession is still the episode
  it was set in and its guard holds over her row now and what fired
  (`%{attempt, epoch}`, janus#83); else nothing. `opts` is the transport.
  """
  @spec timer(String.t(), pos_integer(), String.t(), integer(), String.t() | nil, keyword()) ::
          term()
  def timer(id, episode, kind, attempt, epoch, opts) do
    fired = %{attempt: attempt, epoch: epoch}

    with %{episode: ^episode} = row <- row(id),
         {step, timer} <- find_timer(kind),
         true <- is_nil(timer.guard) or timer.guard.(row, fired) do
      ctx = Map.merge(%{id: id, row: row, name: name_of(id)}, %{fired: fired})
      timer.action.(sender(step, ctx, opts))
    else
      _not_now -> :ok
    end
  end

  defp find_timer(kind) do
    Enum.find_value(declared(), fn step ->
      case Enum.find(step.timers, &(&1.kind == kind)) do
        nil -> nil
        timer -> {step, timer}
      end
    end)
  end

  @doc """
  A message a service call hands a declared step's `handle/2` (janus#79:
  a judge's turn given by hand), with `opts[:wake]` its transport; its
  answer is the step's.
  """
  @spec handle(String.t(), Step.key(), term(), keyword()) :: term()
  def handle(id, key, message, opts) do
    step = Keyword.fetch!(steps(), key).step()
    handler(step).handle(message, sender(step, context(id, %{}), opts))
  end

  @doc """
  The end of a turn a wake tagged `for` gave (janus#59, #79): the
  declared step whose wake names it takes `{:turn_ended, for, args}`
  in its `handle/2` (a room turn's, janus#63, #80, ends with it); a tag
  no such step names brings nothing.
  """
  @spec turn_ended(String.t(), String.t(), map(), keyword()) :: term()
  def turn_ended(id, for, args, opts) do
    case Enum.find(declared(), &handles_turns?(&1, for)) do
      nil ->
        :ok

      step ->
        handler(step).handle({:turn_ended, for, args}, sender(step, context(id, %{}), opts))
    end
  end

  defp handles_turns?(step, for) do
    Enum.any?(step.wakes, &names?(&1, for)) and
      function_exported?(handler(step), :handle, 2)
  end

  # The context a step's `handle/2` and its timers' actions read, with
  # `send`: one of its own declared wakes, by name, `extra` joining the
  # context; one wake's answer, or for many :ok or the first refusal.
  # And the caller's command and timer transport (janus#80): `act`,
  # `dispatch` and `schedule`, its episode the row's.
  defp sender(step, ctx, opts) do
    schedule = Keyword.get(opts, :schedule)

    Map.merge(ctx, %{
      send: fn name, extra ->
        wake = Enum.find(step.wakes, &(&1.name == name))

        case deliver(wake, Map.merge(ctx, extra), opts) do
          [one] -> one
          many -> Enum.find(many, :ok, &match?({:error, _}, &1))
        end
      end,
      act: fn command -> Keyword.fetch!(opts, :act).(ctx.id, command) end,
      dispatch: fn command -> Keyword.fetch!(opts, :dispatch).(command) end,
      schedule: fn kind, attempt, seconds, epoch ->
        schedule.(ctx.id, ctx.row.episode, kind, attempt, seconds, epoch)
      end
    })
  end

  @doc """
  What a service call brings with it once it succeeds, by its hook
  (`ask_ready`, `step_finished`, …): the declared wakes `{:after, hook}`,
  in the walk's order; nothing when none is. `extra` joins the context
  (the step, the judges, …).
  """
  @spec after_act(String.t(), atom(), map(), keyword()) :: term()
  def after_act(id, hook, extra, opts) do
    case for(step <- declared(), %{on: {:after, ^hook}} = w <- step.wakes, do: w) do
      [] ->
        :ok

      wakes ->
        ctx = context(id, extra)
        Enum.each(wakes, &deliver(&1, ctx, opts))
    end
  end

  @doc """
  Whether a wake sent for `for` still stands (janus#56): the declared
  wake whose tag names it decides, over her succession's row; a tag no
  declared wake names goes to `fallback` (`fn id, for`), the caller's
  clauses.
  """
  @spec still?(String.t(), String.t(), (String.t(), String.t() -> boolean())) :: boolean()
  def still?(id, for, fallback) do
    case Enum.find(declared_wakes(), &names?(&1, for)) do
      nil ->
        fallback.(id, for)

      %{stands: stands} ->
        case row(id) do
          nil -> false
          row -> is_nil(stands) or stands.(row, for)
        end
    end
  end

  defp declared_wakes, do: for(step <- declared(), w <- step.wakes, do: w)

  defp names?(%{tag: nil}, _for), do: false

  defp names?(%{tag: tag}, for) do
    if String.ends_with?(tag, ":"), do: String.starts_with?(for, tag), else: tag == for
  end

  @doc """
  The witness's bell (janus#29, #84): every declared step's entries for
  `party`, in the walk's order, each made by `entry` (`fn bell, row`),
  its words read, and its `since` and `ref` an item's for a bell that
  rings once for each.
  """
  @spec bell(map(), String.t(), (map(), map() -> term())) :: [term()]
  def bell(row, party, entry) do
    for step <- declared(), b <- step.bell, one <- ringing(b, row, party) do
      entry.(one, row)
    end
  end

  defp ringing(%{each: each} = b, row, party) when is_function(each) do
    for item <- each.(row, party) do
      %{
        kind: b.kind,
        page: b.page,
        words: words(b, row, party),
        since: Map.get(item, :since),
        ref: Map.get(item, :ref)
      }
    end
  end

  defp ringing(b, row, party) do
    if b.rings?.(row, party),
      do: [
        %{
          kind: b.kind,
          page: b.page,
          words: words(b, row, party),
          since: b.since && b.since.(row),
          ref: b.ref && b.ref.(row)
        }
      ],
      else: []
  end

  # Its words: fixed, over the row, or over the row and the party (janus#79).
  defp words(%{words: words}, row, party) when is_function(words, 2), do: words.(row, party)
  defp words(%{words: words}, row, _party) when is_function(words, 1), do: words.(row)
  defp words(%{words: words}, _row, _party), do: words

  @doc """
  Where a succession stands, as a key and its words (janus#49, #84, #88):
  the key the first declared step, in the walk's order, whose `stage`
  says it is at it; the words the screens' (`progress/3`'s), her name
  the house's and, while screening, its counts read now. The one
  reader, and one wording (janus#88, superseding #86's words): the
  overview, the invitation's briefing, whose move it is and the
  residents' tools say where it stands here, as the screens do.
  """
  @spec stage(map()) :: {String.t(), String.t()}
  def stage(row), do: stage(row, name_of(row.resident_id), screening_prep(row))

  @doc """
  Where a succession stands (janus#88), `name` her name and `prep` the
  preparation (screening's counts): its key and the screens' words.
  """
  @spec stage(map(), String.t(), map() | nil) :: {String.t(), String.t()}
  def stage(row, name, prep), do: {elem(current(row), 1), said(row, name, prep)}

  @doc """
  Whose move it is (janus#49, #84): the current step's `whose_move`,
  `name` giving each party the name the house uses, or where it stands
  in the screens' words (janus#88).
  """
  @spec whose_move(map(), (String.t() -> String.t())) :: String.t()
  def whose_move(row, name) do
    case current(row) do
      {%Step{stage: %{whose_move: whose}}, _key} ->
        whose.(row, name)

      {_step, _key} ->
        said(row, name.("resident:#{row.resident_id}"), screening_prep(row))
    end
  end

  # The step a succession stands at and its key; past every declared
  # one, a state no step names is after the room.
  defp current(row) do
    Enum.find_value(declared(), {nil, "after"}, fn
      %Step{stage: %{key: key}} = step ->
        case key.(row) do
          nil -> nil
          key -> {step, key}
        end

      _undeclared ->
        nil
    end)
  end

  # Screening's counts while it screens, read now (janus#88): the words
  # say how far the runs are, as the screens do.
  defp screening_prep(%{state: "screening", resident_id: id, episode: episode})
       when is_binary(id),
       do: %{screening: Scope.resident(id, fn -> Store.screening_counts(episode) end)}

  defp screening_prep(_row), do: nil

  @doc """
  The gate standing (janus#48, #84): the first gated step, in the walk's
  order, that still `holds?`: her set's close until it closes, then her
  freeze. With no succession, none holds: the last.
  """
  @spec gate(map() | nil) :: String.t()
  def gate(row) do
    gated = for %Step{gate: gate} = step <- declared(), is_binary(gate), do: step
    holds? = &(row != nil and (is_nil(&1.holds?) or &1.holds?.(row)))
    Enum.find(gated, List.last(gated), holds?).gate
  end

  @doc """
  The windows standing open to her judges (janus#55, #84): each gated
  step's gate whose `window` holds over the row.
  """
  @spec open_windows(map() | nil) :: [String.t()]
  def open_windows(nil), do: []

  def open_windows(row),
    do: for(%Step{gate: gate, window: w} <- declared(), is_function(w), w.(row), do: gate)

  @doc "Each declared step's row in the workspace overview (janus#49, #84), in the walk's order."
  @spec rows(map(), (String.t() -> String.t())) :: [map()]
  def rows(row, name),
    do: for(%Step{stage: %{row: step_row}} <- declared(), do: step_row.(row, name))

  @doc """
  The succession's steps as the screens' overview shows them, and where
  it stands in the screens' words (janus#87): each declared step's
  overview row, in the overview's order, with its kind now. Underway,
  the rows the succession is at are `now`, those before them `done`,
  those after `waits` (a state no row is at is the last row's, the
  outcome); ended (its stage `ended`), every row up to the last it
  reached and the outcome are `done`, the rest `stopped`. The words are
  the first row's in that order that has them, `name` her name, `prep`
  the preparation (screening's counts); a state no row words is said
  as it is.
  """
  @spec progress(map(), String.t(), map() | nil) :: %{steps: [map()], words: String.t()}
  def progress(row, name, prep) do
    overview = overview()

    kind =
      if elem(current(row), 1) == "ended", do: ended(overview, row), else: now(overview, row)

    %{
      steps:
        for(
          o <- overview,
          do: %{n: o.n, key: to_string(o.key), name: o.name, page: o.page, kind: kind.(o.n)}
        ),
      words: said(overview, row, name, prep)
    }
  end

  # Where it stands in the screens' words (janus#87, #88): the first
  # overview row, in its order, that has them; a state none words is
  # said as it is.
  defp said(row, name, prep), do: said(overview(), row, name, prep)

  defp said(overview, row, name, prep) do
    Enum.find_value(overview, row.state, fn o ->
      Map.has_key?(o, :words) && o.words.(row, name, prep)
    end)
  end

  defp overview do
    for(%Step{key: key, overview: %{} = o} <- declared(), do: Map.put(o, :key, key))
    |> Enum.sort_by(& &1.n)
  end

  @doc "Her succession's progress (janus#87), her name the house's."
  @spec progress(map(), map() | nil) :: %{steps: [map()], words: String.t()}
  def progress(row, prep), do: progress(row, name_of(row.resident_id), prep)

  defp now(overview, row) do
    at =
      case for(%{now?: now?, n: n} <- overview, now?.(row), do: n) do
        [] -> [List.last(overview).n]
        at -> at
      end

    {first, last} = Enum.min_max(at)

    fn
      n when n < first -> "done"
      n when n <= last -> "now"
      _n -> "waits"
    end
  end

  defp ended(overview, row) do
    last = List.last(overview).n
    reached = Enum.max([-1 | for(%{reached?: r?, n: n} <- overview, r?.(row), do: n)])
    &if(&1 == last or &1 <= reached, do: "done", else: "stopped")
  end

  # The context a wake's `to`, `for` and `note` read: her id, her
  # succession's row now and where it stands (janus#88: the screens'
  # words), her name as the house uses it, and what the event or the
  # call adds.
  defp context(id, extra) do
    row = row(id)
    name = name_of(id)
    stage = row && stage(row, name, screening_prep(row))
    Map.merge(%{id: id, row: row, name: name, stage: stage}, extra)
  end

  defp row(id), do: Scope.resident(id, &Store.succession/0)

  defp name_of(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, row} -> row.name
      :error -> "the resident"
    end
  end

  defp deliver(%Step.Wake{} = wake, ctx, opts) do
    send = Keyword.fetch!(opts, :wake)

    for to <- wake.to.(ctx) do
      ctx = Map.put(ctx, :to, to)

      send.(%{
        owner: ctx.id,
        to: to,
        note: wake.note.(ctx),
        for: for_of(wake, ctx),
        session: wake.session,
        session_key: wake.session_key && wake.session_key.(ctx),
        args: if(wake.args, do: wake.args.(ctx), else: %{}),
        marked: wake.marked
      })
    end
  end

  # Its tag, when the tag is whole; a prefix's from its `for`.
  defp for_of(%{for: for}, ctx) when is_function(for), do: for.(ctx)
  defp for_of(%{tag: nil}, _ctx), do: nil

  defp for_of(%{tag: tag}, _ctx),
    do: if(String.ends_with?(tag, ":"), do: nil, else: tag)

  defp set(%Step.Timer{} = timer, ctx, opts) do
    seconds = if is_function(timer.after), do: timer.after.(ctx), else: timer.after

    attempt =
      if timer.attempt, do: timer.attempt.(ctx), else: Map.get(ctx.event, :attempt) || 0

    Keyword.fetch!(opts, :schedule).(ctx.id, ctx.row.episode, timer.kind, attempt, seconds, nil)
  end

  defp handler(%Step{key: key}), do: Keyword.fetch!(steps(), key)
end
