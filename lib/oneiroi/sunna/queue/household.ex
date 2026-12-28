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

  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  defstruct projects: %{},
            checkin_names: [],
            templates: %{},
            next_task: 1,
            tasks: %{},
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
            work_runs: nil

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

  # ---- projects and templates ----

  @checkins ~w(resident-checkin house-checkin)
  def execute(_, %C.DefineTemplate{name: name, actor: a})
      when name in @checkins and (a.kind != :job or a.id != "checkins"), do: reserved()

  def execute(_, %C.CloseProject{slug: "check-ins"}), do: reserved()

  def execute(_, %C.OpenProject{slug: "check-ins", actor: a})
      when a.kind != :job or a.id != "checkins", do: reserved()

  def execute(_, %C.OpenTask{project: p, template: t, checkin: nil})
      when p == "check-ins" or t in @checkins, do: reserved()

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

  def execute(%__MODULE__{}, %C.DefineTemplate{} = c) do
    case Rules.template_layers(c.layers) do
      {:ok, layers} ->
        cond do
          not (Rules.slug?(c.name) and Rules.words?(c.title, 120)) ->
            {:error, Error.new(:sunna_queue_invalid, :sunna_queue_template_invalid)}

          # A template is held to who builds as a task is (sunna#121, after
          # #117): an implement fixed to a member could never open.
          named = Rules.builder_fault(Rules.template_holders(layers), c.builders, nil) ->
            {:error,
             Error.new(:sunna_queue_builder_required, :sunna_queue_template_builder, named: named)}

          # A question is asked beside a step of a task, never written into
          # a template (sunna#157).
          named = Rules.question_fault(Rules.template_holders(layers)) ->
            {:error,
             Error.new(:sunna_queue_question_refused, :sunna_queue_template_question,
               named: named
             )}

          true ->
            %E.TemplateDefined{
              actor: c.actor,
              at: c.at,
              id: c.id,
              name: c.name,
              title: String.trim(c.title),
              layers: layers
            }
        end

      :shape ->
        {:error, Error.new(:sunna_queue_shape, :sunna_queue_template_shape)}

      :error ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_template_layers)}
    end
  end

  # ---- a task's number (sunna#124) ----

  # Checked whole, as its own stream will check it, then numbered: the
  # number is given only to a task that opens.
  def execute(%__MODULE__{} = s, %C.OpenTask{} = c) do
    n = s.next_task

    with :ok <- task_head_ok(s, c),
         {:ok, _layers} <- Rules.opening(c, n) do
      %E.TaskNumbered{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: n,
        project: c.project,
        slug: c.slug
      }
    end
  end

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
    s = if e.slug == "check-ins", do: record_checkin_name(s, e.slug, e.actor), else: s
    %{s | projects: Map.put(s.projects, e.slug, %{status: "open", owner: e.owner})}
  end

  def apply(%__MODULE__{} = s, %E.ProjectClosed{} = e),
    do: %{s | projects: Map.update!(s.projects, e.slug, &%{&1 | status: "closed"})}

  def apply(%__MODULE__{} = s, %E.TemplateDefined{} = e) do
    s = if e.name in @checkins, do: record_checkin_name(s, e.name, e.actor), else: s
    %{s | templates: Map.put(s.templates, e.name, e.layers)}
  end

  # A task numbered here, or opened here before the split: its number,
  # project and slug.
  def apply(%__MODULE__{} = s, %E.TaskNumbered{} = e),
    do: numbered(s, e.number, e.project, e.slug)

  def apply(%__MODULE__{} = s, %E.TaskOpened{} = e),
    do: %{numbered(s, e.number, e.project, e.slug) | opened_here: [e.number | s.opened_here]}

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

  defp numbered(s, n, project, slug),
    do: %{
      s
      | next_task: n + 1,
        tasks: Map.put(s.tasks, n, %{number: n, project: project, slug: slug})
    }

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
    bare = citation |> String.split("@", parts: 2) |> hd() |> String.trim()
    if bare == "" or Path.extname(bare) != "", do: bare, else: bare <> ".md"
  end

  # ---- checks ----

  # Replay establishes provenance even for names taken before cutover.
  defp record_checkin_name(s, name, %{kind: :job, id: "checkins"}),
    do: %{s | checkin_names: [name | List.delete(s.checkin_names, name)]}

  defp record_checkin_name(s, name, _),
    do: %{s | checkin_names: List.delete(s.checkin_names, name)}

  defp reserved,
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_checkin_reserved,
         named: "Check-ins are opened only by the schedule"
       )}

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
        Rules.task_head_invalid()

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

  defp rankable?(s, n), do: match?(%{project: p} when p != "check-ins", s.tasks[n])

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
