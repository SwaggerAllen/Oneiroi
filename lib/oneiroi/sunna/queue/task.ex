defmodule Oneiroi.Sunna.Queue.Task do
  @moduledoc """
  One house queue task (sunna#80, #124), on its own stream,
  `task-<household_id>-<number>`: the task, its layers and its
  activities. The household's aggregate (`Oneiroi.Sunna.Queue.Household`) numbers
  it; this one opens it and holds every move on it.

  The rules are `Oneiroi.Sunna.Rules.Graph`'s and `QueueRules`'; this
  aggregate holds the state they read and the permissions:

  - an activity is worked (taken, finished, blocked, failed) by its
    assignee, the task's owner or a witness; an `unknown` one by whoever
    takes it, and a resident's Claude Code one (`claude-code:<id>`) by
    that resident, whose memories it runs on (§3), once she has handed it
    off to it (sunna#117);
  - a review is decided by its assignee alone, since the decision is the
    authorization (§6.1);
  - an activity is skipped by the task's owner, or by its assignee when
    the template declared it optional (§7), and a review standing in front
    of a live gated activity is never skipped;
  - a task is dropped by its owner or a witness.

  Scarlett's guards (her revision-3 review): a gated activity runs only on
  the pin its review approved, re-read at execution, and a head that moved
  lapses the approval (1); a task imported part-way carries no approval,
  so it cannot start at a gated layer (3); blocks refuse cycles at any
  length (4), read across the house's tasks by the caller (`waits` on
  `SetTaskWait`, sunna#124, #144). Promotion's own audience check (2) is the
  library's, run by the caller before it finishes a `promote-to-house`.

  A task's completion, or its drop, clears the waits of the tasks that
  wait on it; that is not this stream's to write, and
  `Oneiroi.Sunna.Queue.Release` does it (`ClearTaskWait`, sunna#125,
  #144).

  The state keeps the shape the household's queue had before the split,
  `tasks` (this one, by its number) and `acts` (its activities), so every
  rule reads it as it did; and its questions (sunna#197).

  One stream and one state, its clauses split by concern (sunna#136):
  this module holds the state and the opening (`OpenTask`, `TaskOpened`,
  and a copied event from before the split folded as its original), then
  hands each command to the part that decides it and each event to the
  part that folds it:

  - `QueueTask.Work`: an activity taken, finished, skipped, blocked,
    failed, reopened or released;
  - `QueueTask.Holders`: an activity assigned, or handed off to Claude
    Code;
  - `QueueTask.Review`: a review decided, a lapsed approval, a merge
    awaited and settled, a release awaited and settled (sunna#161);
  - `QueueTask.Layers`: the layers edited, an activity moved to a layer
    of its own;
  - `QueueTask.Gates`: the gate act, a review added or dropped, and the
    drops it records (sunna/queue#29, #30), carried from a template as
    the task opens;
  - `QueueTask.Documents`: documents attached and detached, a slot filled;
  - `QueueTask.Closing`: the task dropped, archived, completed or
    noted (sunna#159);
  - `QueueTask.Waits`: the task set waiting on other tasks, and the
    wait cleared (sunna#144);
  - `QueueTask.Questions`: a question asked on the step that asks it,
    answered, withdrawn, superseded or routed (sunna#197); its own
    object, never an activity: `questions` by citation, and `aliases`, an
    old question activity's id to its citation. Every activity move
    naming a question is refused by name before any part decides it, and
    an old event naming an old question activity is folded onto its
    question before any part folds it (`Questions.before_fold/2`).
  - `QueueTask.MergePass`: a pull request returned, held, its checks
    re-run, its approvals lapsed (sunna#199 to #204);
  - `QueueTask.Reset`: the task reset onto its template, or its
    documents (sunna#205, #206);
  - `QueueTask.Binding`: a step handed to her coder bound to her
    primary's conversation, that conversation's end and resumption, a
    pending binding settled, and her primary's limit blocking it once
    (sunna#219);
  - `QueueTask.Listening`: her own active step set listening for named
    arrivals, and the listen's one end (sunna#216). Every other move on
    a listening step goes through `Listening.around/4`: it first ends the
    listen (cause move, or close when the task closes), then applies as it
    would to an active step.
  - `QueueTask.Workers`: the task's worker under her coder, started,
    replaced and released by the events a binding or a closing writes,
    in the same command (sunna/coder#3).
  - `QueueTask.Rests`: a step whose run ended with one of its questions
    open rests, and is lifted (sunna#225). Every other command goes
    through `Rests.around/4`: the resting steps its events touch are
    lifted after them.

  Each part names what it handles (`handles/0`, `folds/0`), and
  `QueueTask.Acts` and `QueueTask.Guards` are what they share. The parts
  read the state as a map and never name this module, so the edges run
  one way.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Events.Restream
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Binding
  alias Oneiroi.Sunna.Queue.Task.Closing
  alias Oneiroi.Sunna.Queue.Task.Documents
  alias Oneiroi.Sunna.Queue.Task.Gates
  alias Oneiroi.Sunna.Queue.Task.Holders
  alias Oneiroi.Sunna.Queue.Task.Layers
  alias Oneiroi.Sunna.Queue.Task.Listening
  alias Oneiroi.Sunna.Queue.Task.Marks
  alias Oneiroi.Sunna.Queue.Task.MergePass
  alias Oneiroi.Sunna.Queue.Task.Questions
  alias Oneiroi.Sunna.Queue.Task.Reset
  alias Oneiroi.Sunna.Queue.Task.Rests
  alias Oneiroi.Sunna.Queue.Task.Review
  alias Oneiroi.Sunna.Queue.Task.Session
  alias Oneiroi.Sunna.Queue.Task.Triage
  alias Oneiroi.Sunna.Queue.Task.Waits
  alias Oneiroi.Sunna.Queue.Task.Work
  alias Oneiroi.Sunna.Queue.Task.Workers
  alias Oneiroi.Sunna.Rules

  defstruct tasks: %{}, acts: %{}, questions: %{}, aliases: %{}

  # The parts, in no order that matters: each command and each event
  # belongs to exactly one (`test/oneiroi/sunna/queue_task_parts_test.exs`).
  @parts [
    Work,
    Holders,
    Review,
    Layers,
    Gates,
    Documents,
    Closing,
    Waits,
    Questions,
    Marks,
    MergePass,
    Reset,
    Listening,
    Binding,
    Rests,
    Session,
    Workers,
    Triage
  ]

  @doc "The parts the aggregate's clauses are split into (sunna#136)."
  @spec parts() :: [module()]
  def parts, do: @parts

  # ---- execute: the opening ----

  # Opened once, with the number the household gave it, checked as the
  # household checked it.
  def execute(%__MODULE__{tasks: tasks}, %C.OpenTask{} = c) when map_size(tasks) == 0 do
    n = c.task

    with true <- Rules.task_head_valid?(c) || Rules.task_head_invalid(c),
         {:ok, layers} <- Rules.opening(c, n) do
      opened = %E.TaskOpened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: n,
        project: c.project,
        slug: c.slug,
        title: String.trim(c.title),
        outcome: String.trim(c.outcome),
        owner: c.owner,
        index: c.index || "tasks/#{c.project}/#{c.slug}.md",
        template: c.template,
        layers: layers,
        start_layer: c.start_layer || 0,
        links: List.wrap(c.links),
        source: c.source,
        checkin: c.checkin,
        template_version: c.template_version,
        session: c.session,
        timing: c.timing,
        settings: c.settings || frozen_settings(c.layers, layers),
        opened_by: c.opened_by
      }

      # Its template's drops come with its layers (sunna/queue#30); an agent's
      # filing, or a witness's own, is recorded with its opening
      # (sunna/queue#6).
      [opened | Gates.carried(%{c | task: n}, layers) ++ Triage.filed(c)]
    end
  end

  def execute(%__MODULE__{}, %C.OpenTask{}),
    do: {:error, Error.new(:sunna_queue_task_exists, :sunna_queue_task_open_twice)}

  # ---- execute: the parts ----

  # A move naming a question is refused by name first (sunna#197). A
  # listen's own commands are its part's; every other move on a listening
  # step ends the listen first (sunna#216). A rest's own commands are its
  # part's; every other command lifts the resting steps it touches after
  # its own events (sunna#225).
  # A held close taken up when what held it has gone, with the head read
  # for it now (sunna/queue#7, #11): decided again through every guard
  # here. One still held, or none, is left as it is.
  def execute(%__MODULE__{} = s, %C.TakeHeldClose{} = c) do
    task = s.tasks[c.task]

    if task && Triage.free?(task, c.act),
      do: Triage.take(s, c, c.act, c.head, &apply/2, &execute/2),
      else: []
  end

  # Triage's guard runs around every other (sunna/queue#6, #7, #10, #11):
  # the command's own guards decide first, and only a close they accept
  # is held.
  def execute(%__MODULE__{} = s, %command{} = c) do
    with :ok <- scheduled_move(s, c), :ok <- Questions.refuse_move(s, c) do
      Triage.around(s, c, &run_command(s, command, &1), &apply/2, &execute/2)
    end
  end

  defp run_command(s, command, c) do
    s
    |> Marks.around(c, fn -> dispatch_part(part!(command, :handles), s, c) end, &apply/2)
    # A delegated session's terminal transition, in the same command
    # (sunna#268).
    |> Session.ended(s, c, &apply/2)
    # The task's worker started, replaced or released by the binding or
    # the closing this command made (sunna/coder#3), in the same command.
    |> Workers.around(s, c, &apply/2)
  end

  # A task a schedule opened (sunna/checkins#5): a step whose plugin's
  # close is the platform's (sunna/queue#43) is moved by the schedule
  # alone, apart from the queue's ordinary skip, block and drop, a
  # finished step's reopen (sunna/queue#47, sunna/checkins#12) and
  # triage's hold on it; a failed or blocked one's retry is a reopen,
  # which goes through the schedule. Every other step moves by the
  # queue's ordinary rules.
  defp scheduled_move(s, c) do
    with %{scheduled: true} <- s.tasks[Map.get(c, :task)],
         %{} = act <- s.acts[Map.get(c, :act)],
         %{close: :platform} <- Rules.plugins_resolve(act) do
      platform_move(c, act)
    else
      _ -> :ok
    end
  end

  # A finished step reopens as any reopen does, by the queue's ordinary
  # rules and the one check (sunna/queue#47); its next run is claimed as
  # its layer starts again (sunna/checkins#12).
  defp platform_move(%C.ReopenActivity{}, %{status: status}) when status in ~w(done skipped),
    do: :ok

  defp platform_move(c, _act), do: platform_move(c)

  defp platform_move(%{actor: %{kind: :job, id: "schedule"}}), do: :ok
  # A step started by its holder (sunna/work#9), its run's moves.
  defp platform_move(%{actor: %{kind: :job, id: "plugins"}}), do: :ok

  defp platform_move(%type{})
       when type in [C.NoteTask, C.DropTask, C.SkipActivity, C.BlockActivity], do: :ok

  # Triage's hold on the step a filing names, and its held close taken up
  # or returned (sunna/queue#7): a filing from a step the schedule runs
  # holds its close as from any other.
  defp platform_move(%type{})
       when type in [C.HoldStep, C.ReleaseHold, C.TakeHeldClose, C.WithdrawHeldClose],
       do: :ok

  defp platform_move(_),
    # Its reason says what to do, so the not-ready remedy (wait for the
    # layer before) is not said after it (sunna/queue#45).
    do:
      {:error,
       %{
         Error.new(:sunna_queue_not_ready, :sunna_queue_schedule_runs_step,
           named:
             "The schedule runs this step and the platform ends it. Retry a failed or blocked step.",
           whole: true
         )
         | remedy: nil
       }}

  defp dispatch_part(Rests, s, c), do: Rests.execute(s, c)
  defp dispatch_part(part, s, c), do: Rests.around(s, c, &decide(part, &1, &2), &apply/2)

  defp decide(Listening, s, c), do: Listening.execute(s, c)
  defp decide(part, s, c), do: Listening.around(s, c, &part.execute/2, &apply/2)

  # ---- apply ----

  # A task's event from before the split, copied to its stream
  # (sunna#126): folded as the original.
  def apply(%__MODULE__{} = s, %Restream.Copied{} = copied),
    do: apply(s, Restream.original(copied))

  def apply(%__MODULE__{} = s, %E.TaskOpened{} = e) do
    start = e.start_layer || 0

    layers =
      Enum.map(e.layers, fn layer -> Enum.map(layer, &Acts.get(&1, :id)) end)

    acts =
      for {layer, i} <- Enum.with_index(e.layers), spec <- layer, into: s.acts do
        act = Acts.activity_from(spec, e.number, i < start)
        {act.id, Map.put(act, :settings, setting_of(e.settings, act.id))}
      end

    task = %{
      scheduled: not is_nil(e.checkin),
      number: e.number,
      status: "open",
      layers: layers,
      owner: e.owner,
      outcome: e.outcome,
      project: e.project,
      slug: e.slug,
      next_k: Acts.next_k(layers),
      template: e.template,
      template_version: e.template_version,
      # On a doc-to-pr version with resolve-conflicts (sunna#199 (b)):
      # opened from a template whose copy holds the step.
      resolve_conflicts: Acts.resolves_conflicts?(e.template, e.layers),
      bounces: 0,
      escalation: nil,
      reruns: [],
      held: nil,
      removed: %{},
      # What it hands its steps (sunna/queue#36): its timing, and what
      # opened it when no person did; nil for each on an older task.
      timing: e.timing,
      opened_from: e.opened_by
    }

    task = if e.session, do: Session.opened(task, e.session), else: task
    %{s | tasks: Map.put(s.tasks, e.number, task), acts: acts}
  end

  # An old event naming an old question activity folds onto its question
  # (sunna#197); every other event, its aliases filtered out, folds in its
  # own part.
  def apply(%__MODULE__{} = s, %event{} = e) do
    case Questions.before_fold(s, e) do
      {:folded, s} ->
        s

      {:fold, s, e} ->
        event |> part!(:folds) |> Kernel.apply(:apply, [s, e]) |> Session.after_fold(e)
    end
  end

  # The part that handles a command or folds an event. None is a command
  # or an event the stream does not know, as a missing clause was before.
  defp part!(module, list) do
    case Enum.find(@parts, &(module in Kernel.apply(&1, list, []))) do
      nil -> raise ArgumentError, "no part of the task aggregate takes #{inspect(module)}"
      part -> part
    end
  end

  defp setting_of(settings, id), do: Rules.step_settings(settings, id)

  # Each step's settings as the opening gave them (sunna/queue#36),
  # frozen into the task by activity id; nil when none has any.
  defp frozen_settings(given, numbered) when is_list(given) do
    pairs =
      for {raw, step} <- Enum.zip(List.flatten(given), List.flatten(numbered)),
          is_map(raw),
          %{} = s <- [Rules.get(raw, :settings)],
          s != %{},
          into: %{},
          do: {step.id, Map.new(s, fn {k, v} -> {to_string(k), v} end)}

    if pairs == %{}, do: nil, else: pairs
  end

  defp frozen_settings(_given, _numbered), do: nil
end
