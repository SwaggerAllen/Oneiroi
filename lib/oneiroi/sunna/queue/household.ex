defmodule Oneiroi.Sunna.Queue.Household do
  @moduledoc """
  The house queue's household aggregate (sunna#80, #124), on
  `queue-<household_id>`: what is the house's and no one task's. Its
  projects and templates, the numbering of its tasks and each task's
  project and slug (a slug is the house's to keep unique within its
  project), the backlog's batches and arrangement, and the queue's
  switch. Each task is its own stream and aggregate
  (`Oneiroi.Sunna.Queue.Task`, `task-<household_id>-<number>`); what waits
  on a task's completion is released by `Oneiroi.Sunna.Queue.Release`.

  A task is opened in two steps (`Oneiroi.Sunna.Queue.Service.open_task/3`):
  this aggregate checks it whole and gives it its number
  (`TaskNumbered`), then the task's own stream opens it (`TaskOpened`).
  The checks are `Oneiroi.Sunna.Rules.QueueRules`', the same in both, so a
  number is given only to a task that opens.

  The stream was the whole queue until the split: every task's events
  before it stay on it, as written, and fold here into the same index
  (a task's `TaskOpened`) or pass through (sunna#124). The tasks opened
  here are copied to their own streams once (`RestreamQueue`,
  `QueueRestreamed`, sunna#126).
  """
  import Kernel, except: [apply: 2]

  alias Oneiroi.Ref
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.ProjectChange
  alias Oneiroi.Sunna.Rules

  defstruct projects: %{},
            templates: %{},
            # each template's recorded drops (sunna/queue#30)
            template_drops: %{},
            next_task: 1,
            tasks: %{},
            project_moves: %{},
            occurrences: %{},
            cut_over: false,
            paused: false,
            batches: %{},
            orders: %{},
            labels: %{"feature" => false, "bug" => false, "future-work" => false},
            migrated: false,
            next_batch: 1,
            backlog_revision: "",
            opened_here: [],
            restreamed: false,
            work_runs: nil,
            # The activity plugins enabled here (sunna/queue#34): unit →
            # version; the built-ins are enabled without an entry.
            plugins: %{},
            # Unit → the resident its enable names, for a unit whose
            # enable binds its tasks to one (xenia#26).
            bound: %{}

  # A task's events, on this stream from before the split (sunna#124):
  # folded by the task's own aggregate now, passed through here.
  @task_events [
    E.ActivityTaken,
    E.ActivityDone,
    E.ActivitySkipped,
    E.ActivityBlocked,
    E.ActivityReopened,
    E.ActivityHandedOff,
    E.MergeAwaited,
    E.MergeSettled,
    E.ActivityFailed,
    E.ActivityAssigned,
    E.ReviewDecided,
    E.ApprovalLapsed,
    E.SlotFilled,
    E.DocumentAttached,
    E.DocumentDetached,
    E.LayersEdited,
    E.TaskCompleted,
    E.TaskDropped,
    E.TaskArchived
  ]

  def execute(s, %C.ChangeTaskProject{} = c), do: ProjectChange.decide(s, c)

  def execute(s, %C.CompleteTaskProjectMove{} = c),
    do: ProjectChange.complete(s, c)

  # ---- projects and templates ----

  # A delegated session's project and template are the fire's alone
  # (sunna#264): a task opens in `sessions` only by a fire, and a fire
  # opens nowhere else.
  def execute(_, %C.DefineTemplate{name: "delegated-session", actor: a})
      when a.kind != :job or a.id != "sessions", do: sessions_only()

  def execute(_, %C.OpenTask{project: p, template: t, session: nil})
      when p == "sessions" or t == "delegated-session", do: sessions_only()

  def execute(_, %C.OpenTask{project: p, session: %{}}) when p != "sessions", do: sessions_only()

  def execute(%__MODULE__{} = s, %C.OpenProject{} = c) do
    cond do
      not Rules.slug?(c.slug) or not Rules.words?(c.name, 120) or not assignee?(c.owner) ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_project_invalid)}

      Map.has_key?(s.projects, c.slug) ->
        {:error, Error.new(:sunna_queue_project_exists, :sunna_queue_project_exists)}

      true ->
        %E.ProjectOpened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          slug: c.slug,
          name: String.trim(c.name),
          owner: c.owner
        }
    end
  end

  def execute(%__MODULE__{} = s, %C.CloseProject{} = c) do
    case s.projects[c.slug] do
      %{status: "open"} ->
        %E.ProjectClosed{actor: c.actor, at: c.at, id: c.id, slug: c.slug, note: c.note}

      _none ->
        {:error, Error.new(:sunna_queue_no_such_project, :sunna_queue_close_unknown)}
    end
  end

  def execute(%__MODULE__{} = s, %C.DefineTemplate{} = c) do
    case gate_refusal(s, c, c.layers) do
      nil -> define_template(s, c)
      refusal -> refusal
    end
  end

  # ---- a task's number (sunna#124) ----

  # Checked whole, as its own stream will check it, then numbered: the
  # number is given only to a task that opens.
  def execute(%__MODULE__{} = s, %C.OpenTask{} = c) do
    n = s.next_task

    with :ok <- task_head_ok(s, c),
         {:ok, layers} <- Rules.opening(c, n),
         :ok <-
           Rules.fault_ok(
             Rules.enabled_fault(List.flatten(layers), enabled(s)),
             &Error.new(:sunna_queue_plugin_refused, :sunna_queue_task_enabled, named: &1)
           ),
         :ok <-
           Rules.fault_ok(
             Rules.bound_fault(List.flatten(layers), s.bound),
             &Error.new(:sunna_queue_bound_refused, :sunna_queue_task_bound, named: &1)
           ) do
      %E.TaskNumbered{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: n,
        project: c.project,
        slug: c.slug,
        # A task a schedule opens has no backlog place (sunna/checkins#5):
        # read off what opened it, as every reader of a backlog place
        # reads it (sunna/queue#36).
        placed: Rules.backlog_place?(c),
        occurrence: occurrence(c.checkin)
      }
    end
  end

  # ---- activity plugins (sunna/queue#34) ----

  # A witness's act alone, enabling a unit the registry knows whose every
  # precondition is met; the same version again is nothing. It changes
  # nothing else: no task, template, schedule, name or file.
  def execute(%__MODULE__{} = s, %C.EnablePlugin{actor: %{kind: :witness}} = c) do
    with :ok <- not_builtin_enable(c.key),
         {:ok, version} <- unit_version(c.key),
         :ok <- preconditions_met(c.key, c.preconditions),
         :ok <- binding_given(c.key, c.asks) do
      if s.plugins[c.key] == version,
        do: [],
        else: %E.ActivityPluginEnabled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          version: version,
          asks: c.asks || %{},
          note: c.note
        }
    end
  end

  # Refused while an open task holds one of its activities or a schedule
  # names a template holding one, each named with the way out; never
  # editing a schedule, a template or a task.
  def execute(%__MODULE__{} = s, %C.DisablePlugin{actor: %{kind: :witness}} = c) do
    with :ok <- not_builtin_disable(c.key),
         {:ok, _version} <- unit_version(c.key),
         :ok <- no_task_holds(c.key, c.holding),
         :ok <- no_schedule_names(s, c.key, c.schedules) do
      case s.plugins[c.key] do
        nil ->
          []

        version ->
          %E.ActivityPluginDisabled{
            actor: c.actor,
            at: c.at,
            id: c.id,
            key: c.key,
            version: version,
            note: c.note
          }
      end
    end
  end

  def execute(%__MODULE__{}, %mod{}) when mod in [C.EnablePlugin, C.DisablePlugin],
    do:
      {:error,
       Error.new(:sunna_queue_plugin_witness_only, :sunna_queue_plugin_witness_only,
         named: "enabling or disabling an activity plugin is a witness's act, on the app"
       )}

  # ---- the move to a stream per task (sunna#126) ----

  # Once, the platform's: the tasks opened on this stream before the
  # split, whose events `QueueRestream` copies to their own streams.
  def execute(%__MODULE__{restreamed: false} = s, %C.RestreamQueue{actor: %{kind: kind}} = c)
      when kind in [:platform, :job],
      do: %E.QueueRestreamed{actor: c.actor, at: c.at, id: c.id, tasks: Enum.sort(s.opened_here)}

  def execute(%__MODULE__{restreamed: true}, %C.RestreamQueue{}), do: []

  def execute(%__MODULE__{}, %C.RestreamQueue{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_restream_platform_only)}

  # ---- the backlog (sunna#264) ----

  def execute(%{migrated: true}, %C.MigrateBatches{actor: %{kind: :platform}}), do: []

  def execute(%{backlog_revision: rev}, %type{expected_revision: wanted})
      when type in [C.ChangeBoard, C.MigrateBatches] and rev != wanted, do: stale_backlog()

  def execute(s, %C.MigrateBatches{actor: %{kind: :platform}} = c),
    do: Backlog.board_decisions_migrate(s, c)

  def execute(_, %C.MigrateBatches{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_batch_platform_only)}

  # A move that names only what moves (sunna/backlog#5): the service
  # worked out the arranged order after it against the board as it
  # stands, under the household lock; checked here as an arrangement is.
  def execute(%__MODULE__{} = s, %C.ChangeBoard{context: %{entries: entries} = ctx} = c) do
    with :ok <- may_move(c),
         :ok <-
           Backlog.board_decisions_placement(s, %{
             entries: entries,
             rule_members: ctx[:rule_members]
           }),
         {:ok, entries} <- arranged(s, entries) do
      %E.BacklogMoved{
        actor: c.actor,
        at: c.at,
        id: c.id,
        revision: c.revision,
        entries: entries,
        moves: ctx[:moves] || [],
        scheduled: ctx[:scheduled] || []
      }
    else
      {:error, _} = error -> error
      :error -> {:error, Error.new(:sunna_queue_invalid, :sunna_queue_backlog_move_entries)}
    end
  end

  def execute(s, %C.ChangeBoard{} = c), do: Backlog.board_decisions_execute(s, c)

  # Batches are numbered in the order they are made; a witness's.
  def execute(%__MODULE__{next_batch: n}, %C.MakeBatch{actor: %{kind: :witness}} = c) do
    name = if is_binary(c.name) and String.trim(c.name) != "", do: String.trim(c.name)
    %E.BatchMade{actor: c.actor, at: c.at, id: c.id, number: n, name: name}
  end

  def execute(%__MODULE__{}, %C.MakeBatch{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_batch_witness_only)}

  # The whole arrangement at once, a witness's: every entry a known task
  # or a made batch, each task in it once.
  def execute(%__MODULE__{backlog_revision: current}, %C.ArrangeBacklog{
        actor: %{kind: :witness},
        expected_revision: revision
      })
      when not is_nil(revision) and revision != current,
      do: stale_backlog()

  def execute(%__MODULE__{} = s, %C.ArrangeBacklog{actor: %{kind: :witness}} = c) do
    with :ok <- Backlog.board_decisions_placement(s, c),
         {:ok, entries} <- arranged(s, c.entries) do
      %E.BacklogArranged{
        actor: c.actor,
        at: c.at,
        id: c.id,
        entries: entries,
        revision: c.revision
      }
    else
      {:error, _} = error ->
        error

      :error ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_backlog_entries)}
    end
  end

  # Accepted from triage into a hand batch, at its end (sunna/backlog#3):
  # the decider's, checked by the service; the batch a live hand batch.
  def execute(%__MODULE__{} = s, %C.PlaceTask{} = c) do
    case s.batches[c.batch] do
      %{deleted: false, kind: "hand"} ->
        %E.TaskPlaced{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          batch: c.batch,
          revision: c.revision
        }

      _ ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_queue_invalid,
           named:
             "batch #{c.batch} is no hand batch of this house, so nothing can be accepted into it"
         )}
    end
  end

  def execute(%__MODULE__{} = s, %C.SortBatch{actor: %{kind: :witness}} = c),
    do: Backlog.batch_order_decide(s, c)

  def execute(%__MODULE__{}, %C.SortBatch{actor: actor}), do: may_sort(actor)

  def execute(%__MODULE__{}, %C.ArrangeBacklog{actor: actor}), do: may_arrange(actor)

  # The house queue's switch (sunna#94): a witness's, said with a note;
  # pausing what is paused, or resuming what runs, is nothing.
  def execute(%__MODULE__{paused: false}, %C.PauseQueue{actor: %{kind: :witness}} = c),
    do: %E.QueuePaused{actor: c.actor, at: c.at, id: c.id, note: c.note}

  def execute(%__MODULE__{backlog_revision: current}, %C.ResumeQueue{
        actor: %{kind: :witness},
        expected_revision: revision
      })
      when not is_nil(revision) and revision != current,
      do: stale_backlog()

  def execute(%__MODULE__{paused: true}, %C.ResumeQueue{actor: %{kind: :witness}} = c),
    do: %E.QueueResumed{actor: c.actor, at: c.at, id: c.id, note: c.note}

  def execute(%__MODULE__{}, %C.PauseQueue{actor: %{kind: :witness}}), do: []
  def execute(%__MODULE__{}, %C.ResumeQueue{actor: %{kind: :witness}}), do: []

  def execute(%__MODULE__{}, %C.PauseQueue{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_pause_witness_only)}

  # The household's M (sunna#265, #179): a witness of the household's
  # (its membership is checked before the dispatch), a whole number within
  # its bounds, or nil to clear it; the same value again is nothing.
  def execute(%__MODULE__{work_runs: same}, %C.SetHouseholdRuns{
        actor: %{kind: :witness},
        runs: same
      }),
      do: []

  def execute(%__MODULE__{}, %C.SetHouseholdRuns{actor: %{kind: :witness}} = c) do
    case household_runs_refusal(c) do
      nil -> %E.HouseholdRunsSet{actor: c.actor, at: c.at, id: c.id, runs: c.runs, note: c.note}
      %Error{} = error -> {:error, error}
    end
  end

  def execute(%__MODULE__{}, %C.SetHouseholdRuns{}),
    do:
      {:error,
       Error.new(:sunna_work_household_runs_witness_only, :sunna_work_household_runs_witness_only)}

  def execute(%__MODULE__{}, %C.ResumeQueue{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_resume_witness_only)}

  # ---- apply ----

  def apply(%__MODULE__{} = s, %E.ProjectOpened{} = e) do
    %{s | projects: Map.put(s.projects, e.slug, %{status: "open", owner: e.owner})}
  end

  def apply(%__MODULE__{} = s, %E.ProjectClosed{} = e),
    do: %{s | projects: Map.update!(s.projects, e.slug, &%{&1 | status: "closed"})}

  def apply(%__MODULE__{} = s, %E.TemplateDefined{} = e) do
    %{
      s
      | templates: Map.put(s.templates, e.name, e.layers),
        template_drops: Map.put(s.template_drops, e.name, List.wrap(e.drops))
    }
  end

  # A task numbered here, or opened here before the split: its number,
  # project and slug.
  def apply(%__MODULE__{} = s, %E.TaskNumbered{} = e),
    do:
      numbered(s, e.number, e.project, e.slug, e.placed != false)
      |> record_number(e.occurrence, e.number)

  def apply(s, %E.TaskProjectChanged{} = e) do
    s = put_in(s.tasks[e.task].project, e.new_project)
    s = %{s | backlog_revision: e.revision}

    if e.old_path == e.new_path,
      do: s,
      else:
        put_in(
          s.project_moves[e.task],
          Map.take(e, [
            :id,
            :task,
            :move_id,
            :old_project,
            :new_project,
            :old_path,
            :new_path,
            :lineage,
            :left,
            :joined,
            :opened,
            :closed
          ])
        )
  end

  def apply(s, %E.TaskProjectMoveCompleted{} = e),
    do: %{s | project_moves: Map.delete(s.project_moves, e.task)}

  def apply(%__MODULE__{} = s, %E.TaskOpened{} = e),
    do: %{
      numbered(s, e.number, e.project, e.slug, is_nil(e.checkin))
      | opened_here: [e.number | s.opened_here]
    }

  def apply(%__MODULE__{} = s, %E.QueueRestreamed{}), do: %{s | restreamed: true}

  def apply(%__MODULE__{} = s, %mod{}) when mod in @task_events, do: s

  # The cutover's history (sunna#80), kept for replay since the old work
  # queue retired (sunna#102); nothing records it any more.
  def apply(%__MODULE__{} = s, %E.CutOver{}), do: %{s | cut_over: true}
  def apply(%__MODULE__{} = s, %E.CutBack{}), do: %{s | cut_over: false}

  def apply(s, %type{} = e)
      when type in [
             E.LabelDefined,
             E.LabelRetired,
             E.TaskLabelsChanged,
             E.TaskPriorityChanged,
             E.BatchCreated,
             E.BatchRuleSaved,
             E.BatchRenamed,
             E.BatchOpened,
             E.BatchClosed,
             E.BatchOrderMigrated
           ],
      do: Backlog.board_decisions_fold(%{s | backlog_revision: e.revision}, e)

  def apply(s, %E.BatchDeleted{} = e) do
    Backlog.board_decisions_fold(
      %{s | backlog_revision: e.revision, orders: Map.delete(s.orders, e.number)},
      e
    )
  end

  def apply(s, %E.BatchMade{} = e), do: Backlog.board_decisions_fold(s, e)

  def apply(%__MODULE__{} = s, %E.TaskPlaced{} = e),
    do: %{
      s
      | backlog_revision: e.revision || s.backlog_revision,
        orders: Backlog.batch_order_fold(s, e)
    }

  def apply(%__MODULE__{} = s, %mod{} = e)
      when mod in [E.BacklogArranged, E.BacklogMoved, E.BatchSorted],
      do: %{
        s
        | backlog_revision: e.revision || s.backlog_revision,
          orders: Backlog.batch_order_fold(s, e)
      }

  def apply(%__MODULE__{} = s, %E.QueuePaused{}), do: %{s | paused: true}
  def apply(%__MODULE__{} = s, %E.QueueResumed{}), do: %{s | paused: false}
  def apply(%__MODULE__{} = s, %E.HouseholdRunsSet{runs: runs}), do: %{s | work_runs: runs}

  def apply(%__MODULE__{} = s, %E.ActivityPluginEnabled{key: k, version: v} = e) do
    bound =
      case Rules.plugins_bound_resident(k, e.asks) do
        nil -> Map.delete(s.bound || %{}, k)
        who -> Map.put(s.bound || %{}, k, who)
      end

    %{s | plugins: Map.put(s.plugins || %{}, k, v), bound: bound}
  end

  def apply(%__MODULE__{} = s, %E.ActivityPluginDisabled{key: k}),
    do: %{s | plugins: Map.delete(s.plugins || %{}, k), bound: Map.delete(s.bound || %{}, k)}

  # The check that refuses a household's M, in order, or nil: nil clears
  # it; a value is a whole number, at most the platform's bound, at least
  # the platform's default and the household's resident count, each named
  # (sunna#179).
  defp household_runs_refusal(%C.SetHouseholdRuns{runs: nil}), do: nil

  defp household_runs_refusal(%C.SetHouseholdRuns{runs: runs} = c) do
    cond do
      not is_integer(runs) ->
        Error.new(:sunna_work_household_runs_invalid, :sunna_work_household_runs_invalid)

      runs > c.max ->
        Error.new(:sunna_work_household_runs_above_max, :sunna_work_household_runs_above_max,
          max: c.max
        )

      runs < c.floor ->
        Error.new(
          :sunna_work_household_runs_below_default,
          :sunna_work_household_runs_below_default,
          floor: c.floor
        )

      runs < c.residents ->
        Error.new(
          :sunna_work_household_runs_below_residents,
          :sunna_work_household_runs_below_residents,
          residents: c.residents
        )

      true ->
        nil
    end
  end

  defp occurrence(nil), do: nil
  defp occurrence(s), do: [s["scope"], s["key"], s["day"]]
  defp record_number(s, nil, _), do: s
  defp record_number(s, key, n), do: put_in(s.occurrences[key], n)

  defp numbered(s, n, project, slug, placed),
    do: %{
      s
      | next_task: n + 1,
        tasks: Map.put(s.tasks, n, %{number: n, project: project, slug: slug, placed: placed})
    }

  # ---- activity plugins' checks (sunna/queue#34) ----

  defp no_question(nil), do: :ok

  defp no_question(named),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_template_question, named: named)}

  # A template's steps held to their plugins: each plugin one, serving its
  # verb (sunna/queue#27) and enabled here (#34); its settings each one
  # its plugin lets the template give, a witness's only from a witness
  # (#36); a fixed holder one its manifest names (#26).
  # A question is asked beside a step of a task, never written into a
  # template (sunna#157).
  defp template_steps_ok(s, c, layers) do
    steps = Rules.template_holders(layers)

    with :ok <- no_question(Rules.question_fault(steps)),
         :ok <-
           Rules.fault_ok(
             Rules.plugin_fault(steps),
             &Error.new(:sunna_queue_plugin_refused, :sunna_queue_template_plugin, named: &1)
           ),
         :ok <-
           Rules.fault_ok(
             Rules.enabled_fault(steps, enabled(s)),
             &Error.new(:sunna_queue_plugin_refused, :sunna_queue_template_enabled, named: &1)
           ),
         :ok <-
           Rules.fault_ok(
             Rules.settings_fault(steps, :template, c.actor.kind == :witness),
             &Error.new(:sunna_queue_setting_refused, :sunna_queue_template_setting, named: &1)
           ),
         :ok <-
           Rules.fault_ok(
             Rules.holder_fault(steps),
             &Error.new(:sunna_queue_holder_refused, :sunna_queue_template_holder, named: &1)
           ),
         do:
           Rules.fault_ok(
             Rules.bound_fault(steps, s.bound),
             &Error.new(:sunna_queue_bound_refused, :sunna_queue_template_bound, named: &1)
           )
  end

  # A unit whose enable binds its tasks to one resident is enabled only
  # naming her (xenia#26); that she is a resident of the household is
  # read at the edge.
  defp binding_given(key, asks) do
    with true <- Rules.plugins_binding_required?(key),
         name when is_binary(name) <- Rules.plugins_binding_ask(key),
         who = Rules.plugins_bound_resident(key, asks),
         false <- is_binary(who) and String.starts_with?(who, "resident:") do
      {:error,
       Error.new(:sunna_queue_plugin_asks, :sunna_queue_plugin_bound_resident,
         named: "#{key}'s enable names the resident its tasks are bound to (#{name})"
       )}
    else
      _given_or_none -> :ok
    end
  end

  @doc "Whether an enable unit is enabled in a household's state: a built-in always (sunna/queue#34)."
  def enabled?(s, unit), do: Rules.plugins_builtin?(unit) or Map.has_key?(s.plugins || %{}, unit)

  @doc "The enable units enabled in a household's state, the built-ins first."
  def enabled(s), do: Rules.plugins_builtin_units() ++ Map.keys(s.plugins || %{})

  defp unit_version(key) do
    case Rules.plugins_of_unit(key) do
      [] ->
        {:error,
         Error.new(:sunna_queue_plugin_refused, :sunna_queue_plugin_unknown,
           named: "no activity plugin is #{key}"
         )}

      manifests ->
        {:ok, manifests |> Enum.map(& &1.version) |> Enum.max()}
    end
  end

  defp not_builtin_enable(key) do
    if Rules.plugins_builtin?(key),
      do:
        {:error,
         Error.new(:sunna_queue_plugin_builtin, :sunna_queue_plugin_builtin_enable,
           named: "#{key} is built in: it is enabled in every household"
         )},
      else: :ok
  end

  defp not_builtin_disable(key) do
    if Rules.plugins_builtin?(key),
      do:
        {:error,
         Error.new(:sunna_queue_plugin_builtin, :sunna_queue_plugin_builtin_disable,
           named:
             "#{key} is built in and cannot be disabled; a check-in stops when its schedule is removed"
         )},
      else: :ok
  end

  defp preconditions_met(key, preconditions) do
    case Enum.reject(List.wrap(preconditions), &get(&1, :met)) do
      [] ->
        :ok

      [missing | _] ->
        {:error,
         Error.new(:sunna_queue_plugin_conditional, :sunna_queue_plugin_precondition,
           named: "#{key} cannot be enabled until #{get(missing, :words)} is met",
           missing: get(missing, :key)
         )}
    end
  end

  defp no_task_holds(_key, holding) when holding in [nil, []], do: :ok

  defp no_task_holds(key, holding) do
    tasks = holding |> Enum.sort() |> Enum.map_join(", ", &"##{&1}")

    {:error,
     Error.new(:sunna_queue_plugin_in_use, :sunna_queue_plugin_disable_tasks,
       named:
         "#{key} is held by open tasks #{tasks}; finish or drop each (a task whose schedule was removed never expires) before disabling it",
       tasks: holding
     )}
  end

  defp no_schedule_names(s, key, schedules) do
    named =
      for sched <- List.wrap(schedules),
          template = get(sched, :template),
          layers = s.templates[template],
          is_list(layers),
          Enum.any?(List.flatten(layers), &(Rules.plugins_unit(get(&1, :plugin) || "") == key)),
          do: {get(sched, :schedule), template}

    case named do
      [] ->
        :ok

      [{schedule, template} | _] ->
        {:error,
         Error.new(:sunna_queue_plugin_in_use, :sunna_queue_plugin_disable_schedule,
           named:
             "the schedule #{schedule} names the template #{template}, which holds a step of #{key}; remove the schedule or point it at another template first"
         )}
    end
  end

  # ---- shared readers ----

  @doc "The events that are a task's, on this stream only from before the split (sunna#124, #126)."
  def task_events, do: [E.TaskOpened | @task_events]

  @doc "A nested field read with an atom or a string key, as a fresh event and a decoded one differ."
  def get(map, key), do: Rules.get(map, key)

  @doc "Whether an assignee is one the queue knows (`Assignee.valid?/1`)."
  def assignee?(a), do: Rules.assignee_valid?(a)

  @doc "The resident a Claude Code assignee belongs to (`Assignee.coder_of/1`), or nil."
  def coder_of(a), do: Rules.assignee_coder_of(a)

  @doc "The assignee string an actor is (`Assignee.of_actor/1`)."
  def me(actor), do: Rules.assignee_of_actor(actor)

  @doc """
  A document's key: its citation without the pin (`@<commit>`), its last
  segment with `.md` where it names no extension, as every citation
  resolves (sunna#108): `lily:design/x` and `lily:design/x.md` are one
  document, never two on a task.
  """
  def doc_key(citation) when is_binary(citation) do
    bare = citation |> Ref.unpinned() |> String.trim()
    if bare == "" or Path.extname(bare) != "", do: bare, else: bare <> ".md"
  end

  # ---- checks ----

  # The template's drops after this definition: the gate act's, else the
  # ones it holds (sunna/queue#30).
  defp template_drops(_s, %{gate: %{}, drops: drops}), do: List.wrap(drops)
  defp template_drops(s, c), do: Map.get(s.template_drops, c.name) || []

  defp gate_refusal(s, c, layers) do
    old = s.templates[c.name]
    change = Rules.gates_reviews(layers) != Rules.gates_reviews(old || [])

    cond do
      is_nil(old) ->
        nil

      is_nil(c.gate) and change ->
        {:error,
         Error.new(:sunna_queue_gate_act_required, :sunna_queue_template_gates,
           named:
             Rules.gates_gate_act_words(
               "the definition changes the reviews of the template #{c.name}"
             )
         )}

      is_map(c.gate) and get(c.gate, :change) == "drop" and c.actor.kind != :witness ->
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_template_gate_witness_only,
           named:
             "dropping a gate on the template #{c.name} is the witness's alone; ask him with a queue question"
         )}

      true ->
        nil
    end
  end

  # A template's gates change only by the gate act (sunna/queue#29): a
  # redefinition, a reset to its starter included, that changes its
  # reviews is refused (`gate_refusal/3`, first); a new template is no
  # change.
  defp define_template(s, c) do
    drops = template_drops(s, c)

    case Rules.template_layers(c.layers, drops) do
      {:ok, layers} ->
        cond do
          not (Rules.slug?(c.name) and Rules.words?(c.title, 120)) ->
            {:error, Error.new(:sunna_queue_invalid, :sunna_queue_template_invalid)}

          # A template is held to who builds as a task is (sunna#121, after
          # #117): an implement fixed to a member could never open.
          named = Rules.builder_fault(Rules.template_holders(layers), c.builders, nil) ->
            {:error,
             Error.new(:sunna_queue_builder_required, :sunna_queue_template_builder, named: named)}

          # Its steps' plugins, settings and holders (sunna/queue#43 to
          # #36), and no question in it (sunna#157).
          match?({:error, _}, checked = template_steps_ok(s, c, layers)) ->
            checked

          true ->
            %E.TemplateDefined{
              actor: c.actor,
              at: c.at,
              id: c.id,
              name: c.name,
              title: String.trim(c.title),
              layers: layers,
              drops: drops,
              gate: c.gate
            }
        end

      :shape ->
        {:error, Error.new(:sunna_queue_shape, :sunna_queue_template_shape)}

      {:malformed, named} ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_template_layers, named: named)}
    end
  end

  defp sessions_only,
    do:
      {:error,
       Error.new(:sunna_session_reserved, :sunna_session_reserved,
         named:
           "a task opens in the sessions project only by a delegated session's fire, session (action: \"fire\") (sunna#264)"
       )}

  defp task_head_ok(s, c) do
    cond do
      not match?(%{status: "open"}, s.projects[c.project]) ->
        {:error, Error.new(:sunna_queue_no_such_project, :sunna_queue_task_project)}

      not Rules.task_head_valid?(c) ->
        Rules.task_head_invalid(c)

      c.checkin && s.occurrences[occurrence(c.checkin)] ->
        {:error,
         Error.new(:sunna_queue_task_exists, :sunna_occurrence_numbered,
           named: "this occurrence already has task ##{s.occurrences[occurrence(c.checkin)]}"
         )}

      held = ProjectChange.held(s, c) ->
        held

      Enum.any?(s.tasks, fn {_n, t} -> t.project == c.project and t.slug == c.slug end) ->
        {:error, Error.new(:sunna_queue_task_exists, :sunna_queue_task_exists)}

      true ->
        :ok
    end
  end

  # A witness moves anything; a resident on the house queue, never her
  # coder (sunna/backlog#5).
  defp may_move(%{actor: %{kind: :witness}}), do: :ok

  defp may_move(%{actor: %{kind: :resident}, context: %{house: true, coder: false}}), do: :ok

  defp may_move(%{context: %{house: true}} = c),
    do:
      Backlog.board_decisions_refuse(
        :witness,
        "Only a witness such as #{c.witness || "witness:#{c.id}"} or a resident may #{c.action}"
      )

  defp may_move(c), do: Backlog.board_decisions_house_only(c.action)

  def may_arrange(%{kind: :witness}), do: :ok

  def may_arrange(_actor),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_backlog_witness_only)}

  @doc "A sort's Apply, a witness's only (sunna/backlog#10), refused in its own words."
  def may_sort(%{kind: :witness}), do: :ok

  def may_sort(_actor),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_sort_witness_only,
         named: "Only a witness applies a sort; the preview still reads"
       )}

  # An arrangement's entries, read plainly: `%{"batch" => n, "tasks" =>
  # [n], "open" => bool}` or `%{"task" => n, "open" => bool}`.
  defp stale_backlog do
    {:error,
     Error.new(:sunna_queue_invalid, :sunna_queue_stale_backlog,
       named: "The backlog changed. Read the current order before trying again."
     )}
  end

  defp arranged(s, entries) when is_list(entries) do
    read = Enum.map(entries, &entry(s, &1))
    tasks = Enum.flat_map(read, &entry_tasks/1)

    batches = for %{"batch" => b} <- read, do: b

    if batches == Enum.uniq(batches) and Enum.all?(read, &is_map/1) and
         length(tasks) == length(Enum.uniq(tasks)),
       do: {:ok, read},
       else: :error
  end

  defp arranged(_s, _entries), do: :error

  defp entry(s, e) when is_map(e) do
    batch = key(e, "batch")
    task = key(e, "task")
    open = key(e, "open") == true

    cond do
      is_integer(batch) and match?(%{deleted: false}, s.batches[batch]) ->
        batch_entry(s, batch, key(e, "tasks"), open)

      is_integer(task) and rankable?(s, task) ->
        %{"task" => task, "open" => open}

      true ->
        nil
    end
  end

  defp entry(_s, _e), do: nil

  # Only a task with a backlog place is ranked (sunna/checkins#5).
  # A task numbered before the flag (an older event or snapshot) reads as placed.
  defp rankable?(s, n), do: is_map(s.tasks[n]) and Map.get(s.tasks[n], :placed) != false

  defp batch_entry(s, batch, tasks, open) do
    tasks = List.wrap(tasks)

    if Enum.all?(tasks, &rankable?(s, &1)),
      do: %{"batch" => batch, "tasks" => tasks, "open" => open},
      else: nil
  end

  # An entry's field by its string key, or its atom key as a test gives it.
  defp key(e, k), do: Map.get(e, k, Map.get(e, String.to_existing_atom(k)))

  defp entry_tasks(%{"tasks" => tasks}), do: tasks
  defp entry_tasks(%{"task" => task}), do: [task]
  defp entry_tasks(_none), do: []
end
