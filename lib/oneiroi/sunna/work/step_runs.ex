defmodule Oneiroi.Sunna.Work.StepRuns do
  @moduledoc """
  Steps started by who holds them, and every run's one order
  (sunna/work#9, #10; sunna/coder#4; sunna/queue#35, #37, #40).

  **Started by holder** (sunna/work#9). A line takes only steps of tasks
  in the backlog, so in a task with no backlog place the steps are
  started for it as their layer opens: a resident's run outside her
  line's places, her household's and the day's runs, waiting while she
  is held, inactive or not open unless its plugin says such a step is
  skipped; the platform's by its own job; her coder's offered to her line
  for hand-off, ahead of the backlog (sunna/coder#4, `Loop`); a witness's
  not at all. What the step is never decides it: only who holds it.

  **The order** (sunna/work#10), inside the run, before any turn: the
  claim and the task's folder; setup (each declared file missing written
  with its starting contents, in one commit naming the run); the
  plugin's opening, which may finish the step so no turn starts; the
  sources read and the prompt rendered; then the start fence and the
  first turn. A failure before the fence is a run that never reached
  her: cut, and retried by a new claim that finds what was written and
  drawn. A step whose plugin allows several turns runs them under one
  run, each start fenced by one command (`StepRun`); a crash between
  turns is picked up by the tick, the fence letting the next turn start
  once.

  **The platform's close** (sunna/queue#40), where the holder owes no
  finish: the run closed to writes, its folder's pin taken and recorded,
  then the step finished with the folder's citation at that pin and the
  files this step's runs wrote; a crash between is finished by the tick,
  from the pin when one is recorded, never without one.

  **Nothing to do** (sunna/queue#35) and **settlement** (sunna/queue#37):
  as a layer opens each step whose plugin declares the check is asked,
  the yeses skipped in one platform act (a gated step before the review
  guarding it); before any drop each settlement runs, and the drop waits
  for all of them.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Clock, as: SunnaClock
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.ChangeStepRun
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Ports
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Rules.Plugins.Manifest
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.PluginSources, as: Sources
  alias Oneiroi.Sunna.Work.StepRun

  @job Actor.new(:job, "plugins")
  @worker :"Elixir.Oneiroi.Sunna.Work.Worker"

  @doc "The platform's actor for plugin steps' runs."
  def actor, do: @job

  # ---- reads ----

  @doc "A holder's work stream as its aggregate holds it."
  def work(id), do: Commanded.aggregate_state(Oneiroi.Commanded, Line, "work-#{id}")

  @doc "The latest run of a step on its holder's stream, or nil."
  def latest(holder_id, h, act) do
    s = work(holder_id)
    s.step_runs[s.step_latest[{h, act}]]
  end

  @doc "A run by its id on its holder's stream, or nil."
  def run(holder_id, run_id), do: work(holder_id).step_runs[run_id]

  @doc """
  The live plugin run a conversation of hers holds (sunna/queue#39): its
  root, its task's declared files and whether it still takes writes; nil
  when the conversation holds none.
  """
  def for_session(resident_id, session_key) when is_binary(session_key) do
    with %{} = r <-
           Enum.find(
             Map.values(work(resident_id).step_runs),
             &(&1.session_key == session_key and StepRun.writable?(&1))
           ),
         %Manifest{} = m <- Rules.plugins_manifest(r.plugin) do
      %{
        run_id: r.run_id,
        plugin: m.key,
        root: Sources.root(m),
        task_folder: Sources.task_folder(m, r.task),
        files: Sources.declared(m, r.task)
      }
    else
      _none -> nil
    end
  end

  def for_session(_resident_id, _key), do: nil

  # ---- who holds it (sunna/work#9) ----

  @doc "The manifest a step is dispatched by (sunna/queue#27), or nil."
  def manifest(a), do: Rules.plugins_resolve(a)

  @doc """
  Who holds a step: `{:platform, household}` for a plugin only the
  platform holds, else its assignee's kind and id; `:nobody` for one no
  kind names.
  """
  def holder(h, a, m) do
    case {plugin?(m) && platform_held(m), Rules.assignee_parse(a.assignee)} do
      {true, _} -> {:platform, h}
      {_, {:ok, %Assignee{kind: :resident, id: id}}} -> {:resident, id}
      {_, {:ok, %Assignee{kind: :coder, id: id}}} -> {:coder, id}
      {_, {:ok, %Assignee{kind: :witness, id: id}}} -> {:witness, id}
      _other -> :nobody
    end
  end

  # A plugin's step only the platform holds, or whose run is the
  # platform's with no turn (sunna/queue#43): influencer's review and
  # delivery, held by the platform from their task's opening, their
  # openings run by its own job.
  defp platform_held(%Manifest{holders: holders, run: run}),
    do: holders == [:platform] or Map.get(run, :turns_to) == :platform

  # The stream a run lives on: the resident's for hers, the household's
  # for the platform's.
  defp stream_of({:resident, id}), do: id
  defp stream_of({:platform, h}), do: h

  # ---- the layer opens (sunna/work#9, sunna/queue#35) ----

  @doc """
  A task with no backlog place, brought up to date as its layer stands:
  its steps with nothing to do skipped, then each ready step started by
  who holds it. Safe to run again; a task with a backlog place is its
  lines' and is left alone.
  """
  def advance(h, n) do
    Queue.locked(h, fn ->
      case Queue.task(h, n) do
        # A task waiting on another, its waits read as the platform acts
        # (sunna/queue#56): nothing skipped or started until the last
        # clears, when the next pass brings it up to date.
        %{waits_on: [_ | _]} ->
          :ok

        %{task: %{status: "open"} = t} = page
        when not is_map_key(t, :triage) or t.triage != "open" ->
          advance_open(h, n, page)

        # A task in triage is worked by no one, the platform included,
        # until it is accepted (sunna/queue#6): nothing skipped or started.
        _closed_or_in_triage ->
          :ok
      end
    end)
  end

  # In a task with a backlog place the lines start her steps; the
  # platform's run by its own job in any task (sunna/work#9).
  defp advance_open(h, n, page) do
    _ = skip_nothing(page)
    page = Queue.task(h, n)
    backlog? = Queue.backlog_place?(page.task)
    for a <- ready(page), not backlog? or platforms?(h, a), do: start_locked(page, a)
    :ok
  end

  defp platforms?(h, a), do: match?({:platform, _}, holder(h, a, manifest(a)))

  @doc "Starts one step by who holds it (sunna/work#9): of a task with no backlog place, or the platform's in any; idempotent."
  def start_step(h, n, act_id) do
    Queue.locked(h, fn ->
      case Queue.task(h, n) do
        %{waits_on: [_ | _]} ->
          :ok

        %{task: %{status: "open"} = t} = page
        when not is_map_key(t, :triage) or t.triage != "open" ->
          start_found(h, page, find(page, act_id), act_id)

        _closed_or_in_triage ->
          :ok
      end
    end)
  end

  @doc """
  Starts her plugin step of a task with a backlog place, as her line
  chose it (sunna/work#9): the same run order as any other start
  (sunna/work#10, A72); a check-in's step by the check-ins' own run.
  `:ok` once it is claimed; idempotent.
  """
  def start_from_line(h, n, act_id) do
    Queue.locked(h, fn ->
      with %{task: %{status: "open"} = t, waits_on: []} = page
           when not is_map_key(t, :triage) or t.triage != "open" <-
             Queue.task(h, n),
           %{view: view} = a when view in ["ready", "active"] <- find(page, act_id) do
        before = line_run(h, a)
        _ = start_line_step(page, a, h)
        started(h, n, a, before)
      else
        _gone_or_taken -> :not_started
      end
    end)
  end

  # A step whose delivery is its plugin's own runs under the scheduled
  # steps' run fence (as `start_locked/2` has it); any other by who holds it.
  defp start_line_step(page, a, h) do
    if scheduled_steps().runs_step?(a),
      do: scheduled_steps().start_line_step(page, a),
      else: start_held(page, a, manifest(a), h)
  end

  # Her latest run of a plugin step, or nil.
  defp line_run(h, a) do
    case Rules.assignee_resident_id(a.assignee) do
      nil -> nil
      id -> latest(id, h, a.act_id)
    end
  end

  # Started: a step under the scheduled steps' fence taken, or a new run
  # of hers claimed.
  defp started(h, n, a, before) do
    cond do
      scheduled_steps().runs_step?(a) ->
        if match?(%{status: "active"}, find(Queue.task(h, n), a.act_id)),
          do: :ok,
          else: :not_started

      match?(%{state: "claimed"}, line_run(h, a)) and line_run(h, a) != before ->
        :ok

      true ->
        :not_started
    end
  end

  defp scheduled_steps, do: Ports.impl!(:scheduled_steps)

  defp start_found(_h, _page, nil, act_id), do: unknown_step(act_id)

  defp start_found(h, page, a, act_id) do
    cond do
      Queue.backlog_place?(page.task) and not platforms?(h, a) ->
        :ok

      # As its layer opens, the steps with nothing to do are skipped first
      # (sunna/queue#35), whoever asks it to start.
      a.status == "pending" ->
        _ = skip_nothing(page)
        page = Queue.task(h, page.task.number)

        case find(page, act_id) do
          %{status: "pending", view: "ready"} = fresh -> start_locked(page, fresh)
          _skipped_or_moved -> :ok
        end

      true ->
        start_locked(page, a)
    end
  end

  defp unknown_step(act),
    do:
      {:error,
       Error.new(:sunna_queue_not_ready, :sunna_step_run_unknown, named: "No step #{act}")}

  defp ready(page),
    do: for(a <- List.flatten(page.layers), a.view in ["ready", "active"], do: a)

  defp find(page, act), do: Enum.find(List.flatten(page.layers), &(&1.act_id == act))

  defp start_locked(page, a) do
    h = page.task.household_id
    m = manifest(a)

    # A plugin step whose delivery is its own (its impl runs the step, one
    # turn or none) runs under the scheduled steps' run fence, in any task.
    if scheduled_steps().runs_step?(a),
      do: scheduled_steps().advance_task(h, page.task.number),
      else: start_held(page, a, m, h)
  end

  defp start_held(page, a, m, h) do
    case holder(h, a, m) do
      {:resident, id} = who -> resident_step(page, a, m, who, id)
      {:platform, ph} = who -> platform_step(page, a, m, who, latest(ph, h, a.act_id))
      {:coder, id} -> offer(id)
      _witness_or_nobody -> :ok
    end
  end

  # The platform's: claimed as it is ready, again once it is ready after
  # its last run ended (cut, or returned to waiting by a gate added in
  # front of it); a run still claimed is queued again.
  defp platform_step(page, a, m, who, nil), do: run_step(page, a, m, who)

  defp platform_step(page, %{view: "ready"} = a, m, who, %{state: s} = prior)
       when s in ~w(cut failed blocked completed),
       do: run_step(page, a, m, who, prior)

  defp platform_step(page, %{status: "active"} = a, m, who, %{state: "cut"} = prior),
    do: run_step(page, a, m, who, prior)

  defp platform_step(_page, _a, _m, _who, %{state: "claimed"} = r), do: enqueue(r, 1)
  defp platform_step(_page, _a, _m, _who, _other), do: :ok

  # Her coder's step is offered to her line for hand-off (sunna/coder#4):
  # her line's check finds it first.
  defp offer(resident_id) do
    _ = worker().enqueue_check(resident_id)
    :ok
  end

  # Named at the call: the worker runs this module, so an alias here
  # would be a cycle `mix xref graph --format cycles` counts.
  defp worker, do: @worker

  # Hers: started once she can be woken; while held, inactive or not
  # open it waits for a later check, unless its plugin skips such a step.
  defp resident_step(page, a, m, who, id) do
    case {latest(id, page.task.household_id, a.act_id), a.view} do
      {nil, "ready"} ->
        wakeable(page, a, m, who, id)

      {%{state: s} = prior, "ready"} when s in ~w(cut failed blocked completed) ->
        wakeable(page, a, m, who, id, prior)

      # A run cut before it reached her leaves the step active: retried.
      {%{state: "cut"} = prior, "active"} ->
        wakeable(page, a, m, who, id, prior)

      {%{state: "claimed"} = r, _} ->
        enqueue(r, 1)

      _other ->
        :ok
    end
  end

  defp wakeable(page, a, m, who, id, prior \\ nil) do
    case decline(id) do
      nil ->
        run_step(page, a, m, who, prior)

      reason ->
        if unwakeable(m) == :skip,
          do: move(page.task, a, C.SkipActivity, note: "Skipped: its holder is #{reason}"),
          else: :ok
    end
  end

  defp unwakeable(%Manifest{run: run}), do: Map.get(run, :unwakeable, :wait)
  defp unwakeable(_builtin), do: :wait

  @doc "Why a resident cannot be woken now (held, not open, inactive), or nil."
  def decline(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{state: "active", admission: admission}} when admission in ["open", nil] ->
        if AgathosDaimon.held?(id), do: "held"

      {:ok, %{state: "active"}} ->
        "not open"

      _inactive ->
        "inactive"
    end
  end

  # The claim and the task's folder (sunna/work#10 (1)); the step taken,
  # then the run's job queued.
  defp run_step(page, a, m, who, prior \\ nil) do
    t = page.task
    stream = stream_of(who)

    c = %ChangeStepRun{
      actor: @job,
      at: Clock.now(),
      id: stream,
      household: t.household_id,
      task: t.number,
      act: a.act_id,
      run_id: prior && prior.run_id,
      action: "claim",
      plugin: m && Rules.plugins_ref(m),
      bound: bound(m),
      folder: if(m && m.run_folder, do: Sources.task_folder(m, t.number)),
      reason: if(prior, do: "Retry after #{prior.run_id}", else: "Started by its holder"),
      data: counted(t, who)
    }

    with {:ok, [r]} <- Commands.work_dispatch(c),
         :ok <- activate(t, a) do
      enqueue(Map.put(r, :id, stream), 1)
    else
      {:error, %{site: :sunna_step_run_fence}} -> :ok
      other -> other
    end
  end

  # Her run of a step of a task with a backlog place, which only her line
  # starts, is counted as any run of her line's (sunna/work#9): against
  # her places, her household's and the day's runs, the day her local
  # one at the claim. A task with no backlog place runs outside them.
  defp counted(t, {:resident, id}) do
    if Queue.backlog_place?(t),
      do: %{
        "counted" => true,
        "day" => id |> Schedules.local_now() |> SunnaClock.local_day()
      }
  end

  defp counted(_t, _platform), do: nil

  defp bound(%Manifest{run: %{turn_bound: n}} = m) when is_integer(n),
    do: if(plugin?(m), do: n, else: Config.fetch!(:sunna, :work_turns))

  defp bound(_builtin), do: Config.fetch!(:sunna, :work_turns)

  # A plugin's manifest, not one of the queue's own (sunna/queue#27):
  # a built-in platform step (a release, a promotion) runs by its own
  # machinery, never here.
  defp plugin?(%Manifest{plugin: plugin}), do: plugin != "queue"
  defp plugin?(_none), do: false

  defp activate(_t, %{status: "active"}), do: :ok
  defp activate(t, a), do: move(t, a, C.TakeActivity, [])

  defp move(t, a, type, attrs) do
    c =
      struct!(
        type,
        [actor: @job, id: t.household_id, task: t.number, act: a.act_id, at: Clock.now()] ++ attrs
      )

    case Queue.dispatch_move(c) do
      {:ok, _} -> :ok
      other -> other
    end
  end

  defp enqueue(r, turn) do
    {:ok, _} =
      Jobs.enqueue(@worker, %{"step_run" => r.id, "run_id" => r.run_id, "turn" => turn},
        unique: [period: :infinity, keys: [:step_run, :run_id, :turn]]
      )

    :ok
  end

  # ---- the run (sunna/work#10) ----

  @doc "Runs a step run's job: its order before turn 1, a later turn, or what follows a turn's end."
  def perform(%{"step_run" => id, "run_id" => run_id, "turn" => turn} = args) do
    with %{} = r <- run(id, run_id),
         page when is_map(page) <- Queue.task(r.household, r.task),
         %{} = a <- find(page, r.act) do
      r = Map.put(r, :id, id)
      step(r, page, a, manifest(a), turn, args)
    else
      _gone -> :ok
    end
  end

  defp step(r, %{task: %{status: s}}, _a, _m, _turn, _args) when s != "open",
    do: if(r.state == "claimed", do: cut(r, "its task closed before the run began"), else: :ok)

  # A step skipped, done or dropped before its run began (the witness's
  # skip of the pass, xenia#30): the run is cut, never begun.
  defp step(%{state: "claimed"} = r, _page, %{status: s}, _m, 1, _args)
       when s in ["done", "skipped"],
       do: cut(r, "its step was #{s} before the run began")

  defp step(%{state: "claimed"} = r, page, a, m, 1, _args), do: begin(r, page, a, m)

  defp step(%{state: "running"} = r, page, a, m, k, _args) when is_integer(k),
    do: later(r, page, a, m, k)

  defp step(%{state: "closing"} = r, page, a, m, "close", _args),
    do: close(r, page, a, m, r.reason)

  defp step(r, page, a, m, "after", args), do: after_turn(r, page, a, m, args)
  defp step(_r, _page, _a, _m, _turn, _args), do: :ok

  # Before turn 1, in order (sunna/work#10 (2) to (5)).
  defp begin(r, page, a, m) do
    resident = bound_resident(page, a, m, r)

    with {:ok, r} <- setup(r, m, resident),
         {:ok, r} <- opening(r, page, a, m, resident),
         {:ok, r} <- task_session(r, page, a, m),
         {:ok, note, recall} <- note(r, page, a, m, resident) do
      deliver(r, page, a, m, 1, note, recall)
    else
      {:finish, note} -> close(r, page, a, m, note)
      {:wait, note} -> opened_only(r, note)
      {:cut, why} -> cut(r, why)
    end
  end

  # The run ends with the step still taken, waiting on its plugin's close.
  defp opened_only(r, note) do
    with {:ok, r} <- closed_to_writes(r, note),
         {:ok, _} <- change(r, "completed", reason: note),
         do: :ok
  end

  # (2) Setup: the declared files missing written in one commit naming
  # the run; none missing, no commit.
  defp setup(r, %Manifest{state_files: [_ | _]} = m, resident) when is_binary(resident) do
    case Sources.files(resident, :setup, %{
           files: Sources.starting(m, r.task),
           message: "Setup: #{r.run_id}"
         }) do
      {:ok, %{commit: commit, written: written}} ->
        record(r, "setup", %{"commit" => commit, "written" => written})

      failed ->
        {:cut, "setup could not write its starting files: #{words(failed)}"}
    end
  end

  defp setup(r, _m, _resident), do: {:ok, r}

  # (3) The opening: what it records, its own fields written into the
  # task's state file by the platform; or the step finished there.
  defp opening(r, page, a, %Manifest{opening: true} = m, resident) do
    case callback(m, :opening) do
      nil -> {:ok, r}
      impl -> opened(r, m, resident, impl.opening(Sources.ctx(page, a, m, r, resident)))
    end
  end

  defp opening(r, _page, _a, _m, _resident), do: {:ok, r}

  defp opened(r, m, resident, {:ok, recorded}) do
    recorded = stringify(recorded)
    with :ok <- opening_fields(r, m, resident, recorded), do: record(r, "opened", recorded)
  end

  defp opened(_r, _m, _resident, {:finish, note}), do: {:finish, note}
  defp opened(_r, _m, _resident, {:error, why}), do: {:cut, "the opening failed: #{why}"}

  # The plugin's module when it implements the callback, else nil.
  defp callback(%Manifest{impl: impl}, name) when is_atom(impl) and not is_nil(impl) do
    if Code.ensure_loaded?(impl) and function_exported?(impl, name, 1), do: impl
  end

  defp callback(_manifest, _name), do: nil

  defp opening_fields(_r, _m, nil, _recorded), do: :ok

  defp opening_fields(r, m, resident, recorded) do
    Enum.reduce_while(m.state_files, :ok, fn f, :ok ->
      case put_opening(r, m, resident, f, Map.take(recorded, Map.get(f, :opening_fields, []))) do
        :ok -> {:cont, :ok}
        cut -> {:halt, cut}
      end
    end)
  end

  defp put_opening(_r, _m, _resident, _f, fields) when fields == %{}, do: :ok

  defp put_opening(r, m, resident, f, fields) do
    case Sources.files(resident, :put_fields, %{
           path: Sources.path(m, r.task, f),
           fields: fields,
           message: "Opening: #{r.run_id}"
         }) do
      {:ok, _} -> :ok
      failed -> {:cut, "the opening's fields could not be written: #{words(failed)}"}
    end
  end

  # (4) The sources read and the prompt rendered, after what (2) and (3)
  # wrote; a built-in's note is the line's own for its step.
  defp note(r, page, a, %Manifest{guidance: guidance} = m, resident) when is_binary(guidance) do
    ctx = Sources.ctx(page, a, m, r, resident)

    case Sources.render(m, ctx, page, r) do
      {:ok, text, recorded} ->
        with {:ok, _r} <- record(r, "rendered", recorded), do: {:ok, text, :none}

      {:unread, name, why} ->
        {:cut, "{{#{name}}} could not be read: #{why}"}
    end
  end

  # A platform step whose plugin closes it on a record of its own (a
  # ledger record, a settled set; sunna/queue#43) stays taken once its
  # opening has bound it: its close is the plugin's, never the run's.
  defp note(_r, _page, %{} = _a, %Manifest{run: %{turns_to: :platform}, close: close}, _resident)
       when close in [:ledger_record, :settled],
       do: {:wait, "Opened: its close is its plugin's"}

  defp note(_r, _page, %{} = _a, %Manifest{run: %{turns_to: :platform}}, _resident),
    do: {:finish, "Done by the platform"}

  defp note(r, page, a, _builtin, _resident) do
    case holder(page.task.household_id, a, manifest(a)) do
      {:resident, id} ->
        {:ok, Loop.first_note(id, r.session_key, page, a), Loop.recall_of(page, a)}

      _other ->
        {:finish, "Done by the platform"}
    end
  end

  # (5) The turn, fenced at its start by the brain (`turn_started/4`).
  defp deliver(r, page, a, m, k, note, recall) do
    {:resident, id} = holder(page.task.household_id, a, m)
    refs = %{step_run: r.run_id, step_turn: k}

    result =
      case turns_to(m) do
        :main_chat ->
          Wake.wake_main(id, note, @job, surface_kind: :work_run, wake_refs: refs)

        _conversation ->
          with {:ok, key} <- conversation(r, page, a, id) do
            Wake.wake(id, key, note, :work,
              surface_kind: :work_run,
              wake_refs: refs,
              recall: recall
            )
          end
      end

    answered(r, k, result)
  end

  defp turns_to(%Manifest{run: run}), do: Map.get(run, :turns_to, :line)
  defp turns_to(_builtin), do: :line

  # A resident's step runs in her work session for its task (sunna/work#3),
  # whoever started it, a schedule outside her line among them
  # (sunna/work#9): opened at her first step on the task, recorded on the
  # run before its first note so the note leads with the task's brief.
  # A step whose turns go to her main chat, or the platform's, has none.
  defp task_session(%{session_key: key} = r, _page, _a, _m) when is_binary(key), do: {:ok, r}

  defp task_session(r, page, a, m) do
    with :line <- turns_to(m),
         {:resident, id} <- holder(page.task.household_id, a, m) do
      card = %{
        household: page.task.household_id,
        task: page.task.number,
        act: a.act_id,
        task_title: page.task.title,
        name: a.name || a.type,
        type: a.type
      }

      with {:ok, row} <- Wake.wake_resident(id),
           {:ok, key} <- Loop.task_session(id, row, card) do
        record(r, "session", %{}, session_key: key)
      else
        failed -> {:cut, "her task session could not be opened: #{words(failed)}"}
      end
    else
      _none -> {:ok, r}
    end
  end

  # The run's own conversation, opened at turn 1 and recorded on it, so
  # its later turns continue there.
  defp conversation(%{session_key: key}, _page, _a, _id) when is_binary(key), do: {:ok, key}

  defp conversation(r, page, a, id) do
    with {:ok, row} <- Wake.wake_resident(id),
         {:ok, key} <-
           Kumbukumbu.open_session(id, "work", "brain", List.wrap(row.account_id), @job,
             label: "##{page.task.number} #{page.task.title} · #{a.name || a.type}"
           ),
         {:ok, _} <- record(r, "session", %{}, session_key: key) do
      {:ok, key}
    end
  end

  defp answered(_r, _k, {:error, %{site: :sunna_step_run_fence}}), do: :ok
  defp answered(_r, _k, {:error, %{kind: :brain_session_busy}}), do: {:snooze, 60}
  defp answered(_r, _k, :ok), do: :ok
  defp answered(_r, _k, {:ok, _}), do: :ok

  defp answered(r, k, failed) do
    case run(r.id, r.run_id) do
      %{turns: %{^k => _}} -> :ok
      %{state: "claimed"} -> cut(Map.put(r, :id, r.id), words(failed))
      _other -> :ok
    end
  end

  # A later turn of the run, in its own conversation (sunna/work#10).
  defp later(r, page, a, m, k) do
    note =
      Nisaba.render_prompt!("plugin_continue", %{
        act: a.act_id,
        task: page.task.number,
        turn: k,
        bound: r.bound
      })

    deliver(r, page, a, m, k, note, :none)
  end

  # ---- a turn's start and end (from the brain's session) ----

  @doc "Records turn `k`'s start under the fence: `:ok`, or the fence's refusal (sunna/work#10)."
  def turn_started(id, run_id, k, turn_ref) do
    case run(id, run_id) do
      %{} = r -> started(change(Map.put(r, :id, id), "start", turn: k, turn_ref: turn_ref))
      nil -> StepRun.refuse(%{run_id: run_id, state: "unreadable"})
    end
  end

  defp started({:ok, _}), do: :ok
  defp started(refused), do: refused

  @doc "Records turn `k`'s end and why; what follows is queued, never done in the caller's turn."
  def turn_ended(id, run_id, k, result) do
    with %{} = r <- run(id, run_id),
         {:ok, _} <- change(Map.put(r, :id, id), "turn_ended", turn: k, cause: cause(result)) do
      Jobs.enqueue(
        @worker,
        %{
          "step_run" => id,
          "run_id" => run_id,
          "turn" => "after",
          "k" => k,
          "failure" => failure(result)
        },
        unique: [period: :infinity, keys: [:step_run, :run_id, :turn, :k]]
      )

      :ok
    else
      _ -> :ok
    end
  end

  defp cause({:ok, %{rounds_spent: true}}), do: "rounds_spent"
  defp cause({:error, %{kind: :brain_wake_outlasted}}), do: "outlasted"
  defp cause(_other), do: "other"

  defp failure({:error, %{kind: :brain_wake_outlasted}}), do: nil
  defp failure({:error, _} = failed), do: words(failed)
  defp failure(_ok), do: nil

  # After a turn: the next one within the bound, or the run's end by the
  # step's close rule.
  defp after_turn(%{state: state}, _page, _a, _m, _args) when state != "running", do: :ok

  defp after_turn(r, page, a, _m, %{"failure" => failure}) when is_binary(failure) do
    with {:ok, _} <- change(r, "failed", reason: failure) do
      if a.status == "active",
        do: move(page.task, a, C.FailActivity, what: "Its run failed: #{failure}"),
        else: :ok
    end
  end

  defp after_turn(r, page, a, m, %{"k" => k}) do
    cond do
      a.status == "active" and next_turn?(r, k) ->
        enqueue(r, k + 1)

      owes_finish?(m) or a.status != "active" ->
        with {:ok, _} <- change(r, "completed", reason: "Turn #{k} ended"), do: :ok

      true ->
        close(r, page, a, m, run_end_note(r, page, a, m))
    end
  end

  # The finish's words as its plugin gives them when its run ends
  # (influencer's pass records its step done and counts what it staged,
  # xenia#28, #30), else the run's own.
  defp run_end_note(r, page, a, m) do
    with impl when not is_nil(impl) <- callback(m, :finish_note),
         {:ok, words} when is_binary(words) <-
           impl.finish_note(Sources.ctx(page, a, m, r, bound_resident(page, a, m, r))) do
      words
    else
      _none -> "Its run ended"
    end
  end

  defp next_turn?(r, k), do: match?(%{cause: "rounds_spent"}, r.turns[k]) and k < r.bound

  defp owes_finish?(%Manifest{run: run}), do: Map.get(run, :owes_finish, true)
  defp owes_finish?(_builtin), do: true

  # ---- the platform's close (sunna/queue#40) ----

  defp close(r, page, a, m, note) do
    r = Map.put(r, :id, r.id)

    with {:ok, r} <- closed_to_writes(r, note),
         {:ok, r} <- pinned(r, page, a, m),
         :ok <- finish_step(r, page, a, m, note) do
      with {:ok, _} <- change(r, "completed", reason: note), do: :ok
    else
      # Left closing for the tick to finish (sunna/queue#40).
      :unpinned -> :ok
      {:cut, _why} -> :ok
      other -> other
    end
  end

  defp closed_to_writes(%{state: "closing"} = r, _note), do: {:ok, r}
  defp closed_to_writes(r, note), do: record(r, "close", %{}, reason: note)

  defp pinned(%{pin: pin} = r, _page, _a, _m) when is_binary(pin), do: {:ok, r}

  defp pinned(r, page, a, %Manifest{run_folder: true} = m) do
    case bound_resident(page, a, m, r) do
      # No repository is bound to the step: it has no folder to pin.
      nil -> {:ok, r}
      id -> pin_folder(r, m, id)
    end
  end

  defp pinned(r, _page, _a, _m), do: {:ok, r}

  defp pin_folder(r, m, id) do
    with {:ok, pin} when is_binary(pin) <- Sources.pin(id, m, r.task),
         {:ok, rows} <- Sources.listing(id, m, r.task, pin) do
      files = for row <- rows, row.this_step, do: row.path
      record(r, "pinned", %{"pin" => pin, "files" => files})
    else
      # A repository that cannot be read leaves the step open for the
      # tick, never finished without a pin or with a guess.
      _unread -> :unpinned
    end
  end

  defp finish_step(_r, _page, %{status: s}, _m, _note) when s in ["done", "skipped"], do: :ok

  defp finish_step(%{pin: pin, files: files} = r, page, a, m, note) when is_binary(pin) do
    resident = bound_resident(page, a, m, r)
    {:ok, slug} = Sources.files(resident, :slug, %{})
    citation = Sources.folder_citation(slug, Sources.task_folder(m, r.task), pin)

    written =
      case files do
        [] -> "no files written"
        paths -> "files written: " <> Enum.join(paths, ", ")
      end

    with :ok <- fill_own_slot(page.task, a, citation),
         do: move(page.task, a, C.FinishActivity, result: citation, note: "#{note}; #{written}")
  end

  defp finish_step(_r, page, a, _m, note), do: move(page.task, a, C.FinishActivity, note: note)

  # The step's own open slot made its folder's citation, so the steps
  # after it naming that slot (influencer's review and delivery) act on
  # the day it wrote (sunna/queue#38, #40).
  defp fill_own_slot(t, %{artifact: "slot:" <> slot}, citation) do
    c = %C.FillSlot{
      actor: @job,
      at: Clock.now(),
      id: t.household_id,
      task: t.number,
      slot: slot,
      artifact: citation
    }

    case Queue.dispatch_move(c) do
      {:ok, _} -> :ok
      other -> other
    end
  end

  defp fill_own_slot(_t, _a, _citation), do: :ok

  # ---- cut ----

  @doc "Ends a run that never reached its holder (sunna#172): cut, or blocked past the retries."
  def cut(r, why) do
    action = if r.number > Config.fetch!(:sunna, :work_run_retries), do: "blocked", else: "cut"

    with {:ok, _} <- change(r, action, reason: why) do
      page = Queue.task(r.household, r.task)

      case page && find(page, r.act) do
        %{status: "active"} = a when action == "blocked" ->
          move(page.task, a, C.BlockActivity, reason: "Its run could not start: #{why}")

        _other ->
          :ok
      end
    end
  end

  # ---- the tick: what a crash left (sunna/work#10, sunna/queue#40) ----

  @doc """
  The tick's pass over a holder's step runs: a claimed run its job left
  behind cut, a run between turns given its next turn, a closing run
  finished from its pin; then each open task with no backlog place of her
  household brought up to date.
  """
  def tick(id) do
    for {_run_id, r} <- work(id).step_runs, r.state in ["claimed", "running", "closing"] do
      recover(Map.put(r, :id, id))
    end

    case Oneiroi.Gaia.resident_household(id) do
      %{id: h} ->
        for n <- tasks_to_advance(h), do: advance(h, n)

        for {_run_id, r} <- work(h).step_runs,
            r.state in ["claimed", "closing"],
            do: recover(Map.put(r, :id, h))

      _none ->
        :ok
    end

    :ok
  end

  # The open tasks with a ready step the platform starts: any of a task
  # with no backlog place, and a plugin's that the platform holds or that
  # asks whether it has nothing to do, in any task.
  defp tasks_to_advance(h) do
    h
    |> Queue.activities(%{views: ["ready"]})
    |> Enum.filter(fn c ->
      Map.get(c, :scheduled_checkin) == true or asked?(h, c)
    end)
    |> Enum.map(& &1.task)
    |> Enum.uniq()
  end

  defp asked?(h, c) do
    case manifest(c) do
      %Manifest{} = m -> plugin?(m) and (m.nothing_to_do or platforms?(h, c))
      _none -> false
    end
  end

  defp recover(%{state: "claimed"} = r) do
    if abandoned?(r), do: cut(r, "job left behind"), else: :ok
  end

  defp recover(%{state: "running"} = r) do
    k = StepRun.last_turn(r)

    case r.turns[k] do
      %{cause: "rounds_spent"} when k < r.bound -> enqueue(r, k + 1)
      _other -> :ok
    end
  end

  defp recover(%{state: "closing"} = r), do: enqueue(r, "close")

  defp abandoned?(r) do
    DateTime.diff(Clock.now(), r.at) > 120 and
      not Scope.platform(fn ->
        Enum.any?(Jobs.attempts(@worker, %{"run_id" => r.run_id}), fn {state, _} ->
          state in ~w(available scheduled retryable executing)
        end)
      end)
  end

  # ---- nothing to do (sunna/queue#35) ----

  @doc """
  The open layer's steps asked whether they have nothing to do, and the
  yeses skipped in one platform act; a review only with the gated step it
  guards, that one first.
  """
  def skip_nothing(page) do
    t = page.task

    # A step a filing in triage holds is never skipped (sunna/queue#7).
    open =
      Enum.filter(
        List.flatten(page.layers),
        &(&1.view == "ready" and &1.status == "pending" and unheld?(&1))
      )

    # The gated steps the open layer's reviews guard are asked with them,
    # though their layer is still waiting: the delivery and then the
    # review are skipped in one act (sunna/queue#35, xenia#30).
    guarded =
      for r <- open,
          g <- later_of_plugin(page, r),
          g.status == "pending",
          unheld?(g),
          g not in open,
          uniq: true,
          do: g

    yes = for a <- guarded ++ open, words = nothing(page, a), do: {a, words}

    with [_ | _] = skips <- order_skips(page, yes) do
      Queue.dispatch_move(%C.SkipNothingToDo{
        actor: @job,
        at: Clock.now(),
        id: t.household_id,
        task: t.number,
        skips: for({a, words} <- skips, do: %{"act" => a.act_id, "words" => words}),
        note: "Nothing to do"
      })
    end
  end

  defp unheld?(a), do: Map.get(a, :held_by) in [nil, []]

  defp nothing(page, a) do
    case manifest(a) do
      %Manifest{nothing_to_do: true, impl: impl} = m when is_atom(impl) and not is_nil(impl) ->
        ask_nothing(page, a, m, impl)

      _none ->
        nil
    end
  end

  defp ask_nothing(page, a, m, impl) do
    if Code.ensure_loaded?(impl) and function_exported?(impl, :nothing_to_do, 1) do
      ctx = Sources.ctx(page, a, m, nil, bound_resident(page, a, m, nil))

      case impl.nothing_to_do(ctx) do
        {:yes, words} -> words
        :no -> nil
      end
    end
  end

  # A gated step before the review guarding it; a review the plugin
  # answered yes for is skipped only when what it guards is skipped too.
  defp order_skips(page, yes) do
    acts = Enum.map(yes, &elem(&1, 0).act_id)
    {gated, rest} = Enum.split_with(yes, fn {a, _} -> Rules.plugins_gated?(a) end)

    rest =
      Enum.filter(rest, fn {a, _} ->
        a.type != "review" or
          Enum.all?(guarded_by(page, a), &(&1.act_id in acts))
      end)

    gated ++ rest
  end

  # The steps after an open one of the same plugin, which read the same
  # task folder: an open influencer.review asks its delivery with it,
  # whatever review a person put between them (A69).
  defp later_of_plugin(page, a) do
    case manifest(a) do
      %Manifest{plugin: unit, nothing_to_do: true} when unit != "queue" ->
        page.layers
        |> Enum.drop_while(fn l -> not Enum.any?(l, &(&1.act_id == a.act_id)) end)
        |> Enum.drop(1)
        |> List.flatten()
        |> Enum.filter(&match?(%Manifest{plugin: ^unit}, manifest(&1)))

      _other ->
        []
    end
  end

  # The guarded steps in the layer after a review.
  defp guarded_by(page, review) do
    layers = page.layers
    i = Enum.find_index(layers, fn l -> Enum.any?(l, &(&1.act_id == review.act_id)) end)
    next = Enum.at(layers, (i || 0) + 1) || []
    Enum.filter(next, &Rules.plugins_guarded?/1)
  end

  # ---- what never ran (sunna/work#9) ----

  @doc """
  Her steps of a task that never ran because she could not be woken
  (held, not open, inactive), in words for its drop's note (A50); nil
  when none is.
  """
  def never_ran(h, n) do
    case Queue.task(h, n) do
      %{task: %{status: "open"}} = page ->
        words =
          for a <- List.flatten(page.layers),
              a.status == "pending" and a.view == "ready",
              {:resident, id} <- [holder(h, a, manifest(a))],
              is_nil(latest(id, h, a.act_id)),
              reason = decline(id),
              do: "#{a.act_id} \"#{a.name || a.type}\" never ran: its holder was #{reason}"

        if words != [], do: Enum.join(words, "; ")

      _closed ->
        nil
    end
  end

  # ---- settlement (sunna/queue#37) ----

  @doc """
  Each activity of the task whose plugin declares a settlement, settled
  with its own reasons: `:ok` only once every one finished; else the
  first failure, and nothing is dropped. Safe to run again.
  """
  def settle(h, n) do
    case Queue.task(h, n) do
      %{} = page ->
        page.layers |> List.flatten() |> Enum.reduce_while(:ok, &settle_next(page, &1, &2))

      nil ->
        :ok
    end
  end

  defp settle_next(page, a, :ok) do
    case settle_one(page, a, manifest(a)) do
      :ok -> {:cont, :ok}
      failed -> {:halt, failed}
    end
  end

  defp settle_one(page, a, %Manifest{settlement: true} = m) do
    case callback(m, :settle) do
      nil ->
        :ok

      impl ->
        settled(a, impl.settle(Sources.ctx(page, a, m, nil, bound_resident(page, a, m, nil))))
    end
  end

  defp settle_one(_page, _a, _none), do: :ok

  defp settled(_a, :ok), do: :ok

  defp settled(a, {:error, why}),
    do:
      {:error,
       Error.new(:sunna_queue_not_ready, :sunna_settlement_failed,
         named: "#{a.act_id}'s settlement: #{why}"
       )}

  # ---- the bound resident (sunna/queue#39) ----

  @doc """
  The resident whose repository holds a step's plugin state: the one its
  plugin's enable binds every task of it to (xenia#26), else its holder
  when a resident holds it, else its `resident` setting, else the holder
  of the task's first resident-held step of the same plugin.
  """
  def bound_resident(page, a, m, run) do
    case enable_bound(page.task.household_id, m) do
      nil -> held_resident(page, a, m, run)
      id -> id
    end
  end

  defp enable_bound(_h, nil), do: nil

  defp enable_bound(h, %Manifest{plugin: unit}) do
    case Queue.plugins_bound(h)[unit] do
      "resident:" <> id -> id
      _none -> nil
    end
  end

  defp held_resident(page, a, m, _run) do
    case holder(page.task.household_id, a, m) do
      {:resident, id} ->
        id

      _other ->
        Map.get(Sources.settings(a), "resident") || Map.get(Sources.settings(a), :resident) ||
          same_plugin_resident(page, m)
    end
  end

  defp same_plugin_resident(_page, nil), do: nil

  defp same_plugin_resident(page, m) do
    Enum.find_value(List.flatten(page.layers), fn b ->
      with %Manifest{plugin: unit} = mb when unit == m.plugin <- manifest(b),
           {:resident, id} <- holder(page.task.household_id, b, mb),
           do: id,
           else: (_ -> nil)
    end)
  end

  # ---- the stream ----

  defp record(r, action, data, more \\ []) do
    case change(r, action, [data: data] ++ more) do
      {:ok, [e]} ->
        {:ok, Map.put(StepRun.fold(stream_state(r), e).step_runs[r.run_id], :id, r.id)}

      {:error, %{site: :sunna_step_run_fence}} = refused ->
        {:cut, words(refused)}

      other ->
        {:cut, words(other)}
    end
  end

  defp stream_state(r),
    do: %Line{step_runs: %{r.run_id => Map.delete(r, :id)}, step_latest: %{}}

  defp change(r, action, attrs) do
    Commands.work_dispatch(
      struct!(
        ChangeStepRun,
        [
          actor: @job,
          at: Clock.now(),
          id: r.id,
          household: r.household,
          task: r.task,
          act: r.act,
          run_id: r.run_id,
          action: action
        ] ++ attrs
      )
    )
  end

  defp stringify(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  defp words({:error, %{meaning: meaning}}) when is_binary(meaning), do: meaning
  defp words({:error, %{kind: kind}}), do: to_string(kind)
  defp words({:error, other}), do: inspect(other, limit: 5)
  defp words({:cut, why}), do: why
  defp words(other), do: inspect(other, limit: 5)
end
