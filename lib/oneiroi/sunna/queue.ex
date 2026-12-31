defmodule Oneiroi.Sunna.Queue do
  @moduledoc """
  The house queue (systems/sunna/queue.md): the household and task aggregates, their service and reads, templates, restream and the moves lock.
  """
  use Boundary,
    deps: [
      Oneiroi.Gaia,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Ports,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.Backlog
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :queue

  alias Oneiroi.Sunna.Queue.BatchMigration
  alias Oneiroi.Sunna.Queue.Errors
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.Plugins, as: QueuePlugins
  alias Oneiroi.Sunna.Queue.ProjectMoves
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Records
  alias Oneiroi.Sunna.Queue.Restream
  alias Oneiroi.Sunna.Queue.ReviewHolds
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Sessions, as: QueueSessions
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Queue.Task.Listening
  alias Oneiroi.Sunna.Queue.Templates
  alias Oneiroi.Sunna.Queue.TriageDesk
  alias Oneiroi.Sunna.Queue.TriageSort
  alias Oneiroi.Sunna.Rules

  @doc "Task project moves (sunna/queue#100 to #104)."
  defexport(move_task_project(h, n, project, note, actor),
    do:
      ProjectMoves.move_task_project(
        h,
        n,
        project,
        note,
        actor,
        &ProjectMoveWorker.enqueue/3
      )
  )

  @doc "Task project moves (sunna/queue#100 to #104)."
  defexport(task_move_view(h, t), do: ProjectMoves.task_move_view(h, t))

  @doc "Task project moves (sunna/queue#100 to #104)."
  defexport(task_move_projects(h, t, actor),
    do: ProjectMoves.task_move_projects(h, t, actor)
  )

  @doc "Task project moves (sunna/queue#100 to #104)."
  defexport(unfinished_task_moves(h),
    do: ProjectMoves.unfinished_task_moves(h)
  )

  @doc "Task project moves (sunna/queue#100 to #104)."
  defexport(task_project_house_only(),
    do: ProjectMoves.task_project_house_only()
  )

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:task_move_retries, "SUNNA_TASK_MOVE_RETRIES",
       cast: :integer,
       default: "10",
       tag: :bound,
       usage:
         "attempts to finish a task index move before alerting the owner and witnesses (sunna/queue#104)"},
      {:task_move_wait_ms, "SUNNA_TASK_MOVE_WAIT_MS",
       cast: :integer,
       default: "5000",
       tag: :bound,
       usage:
         "milliseconds a project change waits for its index before returning the unfinished move (sunna/queue#104)"},
      {:work_parallel_runs, "SUNNA_WORK_PARALLEL_RUNS",
       cast: :integer,
       default: "1",
       tag: :bound,
       usage:
         "the platform's default for how many of her activities one resident's work line runs at once (sunna#162, #179): the ceiling on each resident's N while her household's M is unset, and the least a household's witness may set M to. 1 (the witness, house task 27, 27.12, 27.13): no house runs anything in parallel until its witness sets its M"},
      {:work_parallel_runs_house_max, "SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the most a household's M may be, the runs live at once across all its residents (sunna#179): its witness sets M up to this, so the shared work money, which every turn in flight spends (sunna#166), stays a few turns from its edge; 4 is the builder's choice, not measured"}
    ]
  end

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Queue.ProjectMoveHandler,
      Oneiroi.Sunna.Queue.Projector,
      Oneiroi.Sunna.Queue.Release
    ]

  @doc false
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      {:sunna_work, "@reboot", Oneiroi.Sunna.Queue.BatchMigration},
      # The release's one sort into triage (sunna/queue#14); a repeat
      # leaves what it sorted.
      {:sunna_work, "@reboot", Oneiroi.Sunna.Queue.TriageSort}
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.BatchMigration`, the old name of `BatchMigration` (one release)."
  defexport(run_batch_migration(args), do: BatchMigration.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Household.doc_key/1`."
  defexport(doc_key(citation), do: Household.doc_key(citation))

  @doc "See `Household.me/1`."
  defexport(me(actor), do: Household.me(actor))

  @doc """
  The household's activity plugins (sunna/queue#43, #34, brain/queue#3):
  each manifest's `key`, `version`, `plugin` (its enable unit), a
  `manifest` summary, `enabled`, `builtin` and `conditional` (the words
  of each requirement still unmet).
  """
  @spec plugins(String.t()) :: [map()]
  defexport(plugins(household_id), do: QueuePlugins.list(household_id))

  @doc "Enables an activity plugin's unit in the household (sunna/queue#34): a witness's act."
  @spec enable_plugin(String.t(), String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(enable_plugin(household_id, key, asks, note, actor),
    do: QueuePlugins.enable(household_id, key, asks, note, actor)
  )

  @doc "Disables an activity plugin's unit in the household (sunna/queue#34): a witness's act."
  @spec disable_plugin(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(disable_plugin(household_id, key, note, actor),
    do: QueuePlugins.disable(household_id, key, note, actor)
  )

  @doc "See `QueuePlugins.bound/1`."
  defexport(plugins_bound(household_id), do: QueuePlugins.bound(household_id))

  @doc "See `QueuePlugins.units/1`."
  defexport(plugin_units(household_id), do: QueuePlugins.units(household_id))

  @doc "See `QueuePlugins.activity_view/2`."
  defexport(activity_plugin_view(act, viewer),
    span: false,
    do: QueuePlugins.activity_view(act, viewer)
  )

  @doc """
  A step's settings as `viewer` (an assignee string) reads them
  (sunna/queue#36): the values for its holder and the witnesses, `"set"`
  for each to any other member; nil when it has none.
  """
  @spec settings_seen(map(), String.t()) :: map() | nil
  defexport(settings_seen(act, viewer),
    span: false,
    do: Rules.settings_seen(Map.get(act, :settings), Map.get(act, :assignee), viewer)
  )

  @doc """
  Whether a task has a backlog place (sunna/queue#36, sunna/work#9):
  false only for one a schedule opened. A task as any read gives it.
  """
  @spec backlog_place?(map()) :: boolean()
  defexport(backlog_place?(task), span: false, do: Rules.backlog_place?(task))

  @doc "A task's timing (sunna/queue#36), `%{scheduled_for, time_zone, closes_at}`, or nil."
  @spec task_timing(map()) :: map() | nil
  defexport(task_timing(task), span: false, do: Rules.task_timing(task))

  @doc "See `Moves.dispatch_move/1`."
  defexport(dispatch_move(command), do: Moves.dispatch_move(command))

  @doc "See `Moves.locked/2`."
  defexport(locked(id, fun), do: Moves.locked(id, fun))

  @doc "See `Reads.activities/1`."
  defexport(activities(household_id), do: Reads.activities(household_id))

  @doc "See `Reads.activities/2`."
  defexport(activities(household_id, filter), do: Reads.activities(household_id, filter))

  @doc "See `Reads.activity_surface_additions/2`."
  defexport(activity_surface_additions(household_id, act),
    do: Reads.activity_surface_additions(household_id, act)
  )

  @doc "See `Reads.arrived?/2`."
  defexport(arrived?(resident_id, number), do: Reads.arrived?(resident_id, number))

  @doc "See `Reads.artifacts/1`."
  defexport(artifacts(household_id), do: Reads.artifacts(household_id))

  @doc "See `Reads.awaiting_merge/0`."
  defexport(awaiting_merge(), do: Reads.awaiting_merge())

  @doc "See `Reads.awaiting_release/0`."
  defexport(awaiting_release(), do: Reads.awaiting_release())

  @doc "See `Reads.backlog/1`."
  defexport(backlog(household_id), do: Reads.backlog(household_id))

  @doc "See `Reads.scheduled_task/2`."
  defexport(scheduled_task(h, snapshot), do: Reads.scheduled_task(h, snapshot))

  @doc "See `Reads.template/2`."
  defexport(template(household_id, name), do: Reads.template(household_id, name))

  @doc "See `Reads.closed_lines/2`."
  defexport(closed_lines(household_id, tasks), do: Reads.closed_lines(household_id, tasks))

  @doc "See `Reads.waiting_on_input/2`."
  defexport(waiting_on_input(household_id, numbers \\ nil),
    do: Reads.waiting_on_input(household_id, numbers)
  )

  @doc "See `Reads.coder_holdings/1`."
  defexport(coder_holdings(resident_id), do: Reads.coder_holdings(resident_id))

  @doc "See `Reads.documents/2`."
  defexport(documents(household_id, numbers), do: Reads.documents(household_id, numbers))

  @doc "See `Reads.holders/1`."
  defexport(holders(who), do: Reads.holders(who))

  @doc "See `Reads.lineage/1`."
  defexport(lineage(page), do: Reads.lineage(page))

  @doc "See `Reads.listen/2`."
  defexport(reads_listen(household_id, listen_id), do: Reads.listen(household_id, listen_id))

  @doc "See `Reads.listens/1`."
  defexport(listens(opts), do: Reads.listens(opts))

  @doc "See `Reads.members/1`."
  defexport(reads_members(household_id), do: Reads.members(household_id))

  @doc "See `Reads.next_action/2`."
  defexport(next_action(household_id, t), do: Reads.next_action(household_id, t))

  @doc "See `Reads.now?/1`."
  defexport(now?(card), do: Reads.now?(card))

  @doc "See `Reads.open_scheduled/2`."
  defexport(open_scheduled(h, s), do: Reads.open_scheduled(h, s))

  @doc "See `Reads.open_questions/2`."
  defexport(open_questions(household_id, answerer),
    do: Reads.open_questions(household_id, answerer)
  )

  @doc "See `Reads.primary_runtime/1`."
  defexport(primary_runtime(resident_id), do: Reads.primary_runtime(resident_id))

  @doc "See `Reads.projects/1`."
  defexport(projects(household_id), do: Reads.projects(household_id))

  @doc "See `Reads.question/3`."
  defexport(question(household_id, task, ref), do: Reads.question(household_id, task, ref))

  @doc "See `Reads.questions/1`."
  defexport(questions(household_id), do: Reads.questions(household_id))

  @doc "See `Reads.questions/2`."
  defexport(questions(household_id, filter), do: Reads.questions(household_id, filter))

  @doc "See `Service.drop_settled/4`."
  defexport(drop_settled(household_id, task, actor, note),
    do: Service.drop_settled(household_id, task, actor, note)
  )

  @doc "See `Reads.queue_order/1`."
  defexport(queue_order(cards), do: Reads.queue_order(cards))

  @doc "See `Reads.queue_order/2`."
  defexport(queue_order(household_id, filter), do: Reads.queue_order(household_id, filter))

  @doc "See `Reads.release_households/0`."
  defexport(release_households(), do: Reads.release_households())

  @doc "See `Reads.tasks_holding/2`."
  defexport(tasks_holding(pulls, pulls_repo), do: Reads.tasks_holding(pulls, pulls_repo))

  @doc "See `Reads.removed_by_edit/3`."
  defexport(removed_by_edit(household_id, task, act_id),
    do: Reads.removed_by_edit(household_id, task, act_id)
  )

  @doc "See `Reads.resting?/1`."
  defexport(resting?(card), do: Reads.resting?(card))

  @doc "See `Reads.routed/1`."
  defexport(routed(a), do: Reads.routed(a))

  @doc "See `Reads.state/1`."
  defexport(state(household_id), do: Reads.state(household_id))

  @doc "See `Reads.task/2`, with `Reads.with_folders/2`'s folder listings."
  defexport(task(household_id, number),
    do: household_id |> Reads.task(number) |> Reads.with_folders(household_id)
  )

  @doc "See `ReviewHolds.read/5`."
  defexport(review_read(household_id, task, act, me, key),
    do: ReviewHolds.read(household_id, task, act, me, key)
  )

  @doc "See `ReviewHolds.entries/2`."
  defexport(review_entries(household_id, me), do: ReviewHolds.entries(household_id, me))

  @doc "See `ReviewHolds.controls/2`."
  defexport(review_controls(read, revision),
    span: false,
    do: ReviewHolds.controls(read, revision)
  )

  @doc "See `ReviewHolds.authorizes/1`."
  defexport(review_authorizes(read), span: false, do: ReviewHolds.authorizes(read))

  @doc "See `ReviewHolds.returns/1`."
  defexport(review_returns(read), span: false, do: ReviewHolds.returns(read))

  @doc "See `Reads.tasks/1`."
  defexport(tasks(household_id), do: Reads.tasks(household_id))

  @doc "See `Reads.tasks/2`."
  defexport(tasks(household_id, opts), do: Reads.tasks(household_id, opts))

  @doc "See `Reads.tasks_for_document/2`."
  defexport(tasks_for_document(household_id, citation),
    do: Reads.tasks_for_document(household_id, citation)
  )

  @doc "See `Reads.templates/1`."
  defexport(templates(household_id), do: Reads.templates(household_id))

  @doc "See `Reads.waiting_now/2`."
  defexport(waiting_now(household_id, who), do: Reads.waiting_now(household_id, who))

  @doc "See `Reads.waiting_on/2`."
  defexport(waiting_on(household_id, who), do: Reads.waiting_on(household_id, who))

  @doc "See `Records.records/3`."
  defexport(records(household_id, filter, viewer),
    do: Records.records(household_id, filter, viewer)
  )

  @doc "See `Records.working_on/2`."
  defexport(working_on(household_id, document), do: Records.working_on(household_id, document))

  @doc "See `Restream.ensure/1`."
  defexport(restream_ensure(household_id), do: Restream.ensure(household_id))

  @doc "See `Service.priority_offer/4`."
  defexport(priority_offer(h, n, actor, opts), do: Service.priority_offer(h, n, actor, opts))

  @doc "See `Service.restore_offer/3`."
  defexport(restore_offer(h, n, actor), do: Service.restore_offer(h, n, actor))

  @doc "See `Service.action/5`."
  defexport(action(h, action, args, actor, opts),
    do: Service.action(h, action, args, actor, opts)
  )

  @doc "See `Service.add_question/4`."
  defexport(add_question(household_id, task, attrs, actor),
    do: Service.add_question(household_id, task, attrs, actor)
  )

  @doc "See `Service.answer_question/5`."
  defexport(answer_question(household_id, task, question, answer, actor),
    do: Service.answer_question(household_id, task, question, answer, actor)
  )

  @doc "See `Service.apply_sort/4`."
  defexport(apply_sort(id, batch, inputs, actor),
    do: Service.apply_sort(id, batch, inputs, actor)
  )

  @doc "See `Service.archive/4`."
  defexport(archive(household_id, task, note, actor),
    do: Service.archive(household_id, task, note, actor)
  )

  @doc "See `Service.arrange/3`."
  defexport(arrange(household_id, entries, actor),
    do: Service.arrange(household_id, entries, actor)
  )

  @doc "See `Service.arrange/4`."
  defexport(arrange(household_id, entries, actor, expected_revision),
    do: Service.arrange(household_id, entries, actor, expected_revision)
  )

  @doc "See `Service.arrange_answered/4`."
  defexport(arrange_answered(household_id, entries, actor, expected_revision),
    do: Service.arrange_answered(household_id, entries, actor, expected_revision)
  )

  @doc "See `Service.apply_sort_answered/4`."
  defexport(apply_sort_answered(id, batch, inputs, actor),
    do: Service.apply_sort_answered(id, batch, inputs, actor)
  )

  @doc "See `Service.assign/6`."
  defexport(assign(household_id, task, act, assignee, note, actor),
    do: Service.assign(household_id, task, act, assignee, note, actor)
  )

  @doc "See `Service.attach_document/5`."
  defexport(attach_document(household_id, task, citation, role, actor),
    do: Service.attach_document(household_id, task, citation, role, actor)
  )

  @doc "See `Service.attach_pr/6`."
  defexport(attach_pr(household_id, task, act, artifact, head, actor),
    do: Service.attach_pr(household_id, task, act, artifact, head, actor)
  )

  @doc "See `Service.attach_pr/7`."
  defexport(attach_pr(household_id, task, act, artifact, head, actor, opts),
    do: Service.attach_pr(household_id, task, act, artifact, head, actor, opts)
  )

  @doc "See `Service.block/6`."
  defexport(block(household_id, task, act, reason, waits_on, actor),
    do: Service.block(household_id, task, act, reason, waits_on, actor)
  )

  @doc "See `Service.block_for_limit/5`."
  defexport(block_for_limit(household_id, task, act, reason, source),
    do: Service.block_for_limit(household_id, task, act, reason, source)
  )

  @doc "See `Service.clear_task_wait/5`."
  defexport(clear_task_wait(household_id, task, on, note, actor),
    do: Service.clear_task_wait(household_id, task, on, note, actor)
  )

  @doc "See `Service.close_project/4`."
  defexport(close_project(household_id, slug, note, actor),
    do: Service.close_project(household_id, slug, note, actor)
  )

  @doc "See `Service.decide/5`."
  defexport(decide(household_id, task, act, attrs, actor),
    do: Service.decide(household_id, task, act, attrs, actor)
  )

  @doc "See `Service.define_template/4`."
  defexport(define_template(household_id, name, attrs, actor),
    do: Service.define_template(household_id, name, attrs, actor)
  )

  @doc "See `Service.detach_document/4`."
  defexport(detach_document(household_id, task, citation, actor),
    do: Service.detach_document(household_id, task, citation, actor)
  )

  @doc "See `Service.drop/4`."
  defexport(drop(household_id, task, note, actor),
    do: Service.drop(household_id, task, note, actor)
  )

  @doc "See `Service.edit_layers/5`."
  defexport(edit_layers(household_id, task, layers, note, actor),
    do: Service.edit_layers(household_id, task, layers, note, actor)
  )

  @doc "See `Service.change_gate/4`."
  defexport(change_gate(household_id, task, attrs, actor),
    do: Service.change_gate(household_id, task, attrs, actor)
  )

  @doc "See `Service.template_gate/4`."
  defexport(template_gate(household_id, name, attrs, actor),
    do: Service.template_gate(household_id, name, attrs, actor)
  )

  @doc "See `Service.template_gate_sheet/3`."
  defexport(template_gate_sheet(household_id, name, viewer),
    do: Service.template_gate_sheet(household_id, name, viewer)
  )

  @doc "See `Service.gate_sheet/3`."
  defexport(gate_sheet(household_id, task, viewer),
    do: Service.gate_sheet(household_id, task, viewer)
  )

  @doc "See `Service.fail/5`."
  defexport(fail(household_id, task, act, what, actor),
    do: Service.fail(household_id, task, act, what, actor)
  )

  @doc "See `Service.fill_slot/5`."
  defexport(fill_slot(household_id, task, slot, artifact, actor),
    do: Service.fill_slot(household_id, task, slot, artifact, actor)
  )

  @doc "See `Service.fill_slot/6`."
  defexport(fill_slot(household_id, task, slot, artifact, actor, opts),
    do: Service.fill_slot(household_id, task, slot, artifact, actor, opts)
  )

  @doc "See `Service.finish/5`."
  defexport(finish(household_id, task, act, attrs, actor),
    do: Service.finish(household_id, task, act, attrs, actor)
  )

  @doc "See `Service.hand_off/5`."
  defexport(hand_off(household_id, task, act, note, actor),
    do: Service.hand_off(household_id, task, act, note, actor)
  )

  @doc "See `Service.hand_off/6`."
  defexport(hand_off(household_id, task, act, note, actor, opts),
    do: Service.hand_off(household_id, task, act, note, actor, opts)
  )

  @doc "See `Service.hold_auto_merge/6`."
  defexport(hold_auto_merge(household_id, task, act, kind, line, actor),
    do: Service.hold_auto_merge(household_id, task, act, kind, line, actor)
  )

  @doc "See `Service.hold_merge_pass/5`."
  defexport(hold_merge_pass(household_id, task, act, attrs, actor),
    do: Service.hold_merge_pass(household_id, task, act, attrs, actor)
  )

  @doc "See `Service.household_residents/1`."
  defexport(household_residents(household_id), do: Service.household_residents(household_id))

  @doc "See `Service.lapse_approvals/5`."
  defexport(lapse_approvals(household_id, task, act, head, actor),
    do: Service.lapse_approvals(household_id, task, act, head, actor)
  )

  @doc "See `Service.lift_rest/4`."
  defexport(lift_rest(household_id, task, acts, cause),
    do: Service.lift_rest(household_id, task, acts, cause)
  )

  @doc "See `Service.listen/5`."
  defexport(service_listen(household_id, task, act, attrs, actor),
    do: Service.listen(household_id, task, act, attrs, actor)
  )

  @doc "See `Service.make_batch/3`."
  defexport(make_batch(household_id, name, actor),
    do: Service.make_batch(household_id, name, actor)
  )

  @doc "See `Service.note_task/4`."
  defexport(note_task(household_id, task, note, actor),
    do: Service.note_task(household_id, task, note, actor)
  )

  @doc "See `Service.open_project/3`."
  defexport(open_project(household_id, attrs, actor),
    do: Service.open_project(household_id, attrs, actor)
  )

  @doc "See `TriageDesk.list/2`."
  defexport(triage_list(household_id, opts), do: TriageDesk.list(household_id, opts))

  @doc "See `TriageDesk.count/1`."
  defexport(triage_count(household_id), do: TriageDesk.count(household_id))

  @doc "See `TriageDesk.accept/5`."
  defexport(triage_accept(household_id, n, attrs, actor, ctx),
    do: TriageDesk.accept(household_id, n, attrs, actor, ctx)
  )

  @doc "See `TriageDesk.accept_many/5`."
  defexport(triage_accept_many(household_id, numbers, attrs, actor, ctx),
    do: TriageDesk.accept_many(household_id, numbers, attrs, actor, ctx)
  )

  @doc "See `TriageDesk.fold/5`."
  defexport(triage_fold(household_id, n, attrs, actor, ctx),
    do: TriageDesk.fold(household_id, n, attrs, actor, ctx)
  )

  @doc "See `TriageDesk.drop/5`."
  defexport(triage_drop(household_id, n, note, actor, ctx),
    do: TriageDesk.drop(household_id, n, note, actor, ctx)
  )

  @doc "See `TriageDesk.accept_standing/3`."
  defexport(triage_accept_standing(household_id, n, why),
    do: TriageDesk.accept_standing(household_id, n, why)
  )

  @doc "See `TriageDesk.reconcile/1`."
  defexport(triage_reconcile(household_id), do: TriageDesk.reconcile(household_id))

  @doc "See `TriageSort.preview/0`."
  defexport(triage_sort_preview(), do: TriageSort.preview())

  @doc "See `TriageSort.sort/1`."
  defexport(triage_sort(household_id), do: TriageSort.sort(household_id))

  @doc "See `Service.open_task/3`."
  defexport(open_task(household_id, attrs, actor),
    do: Service.open_task(household_id, attrs, actor)
  )

  @doc "See `Service.withdraw_held_close/5`."
  defexport(withdraw_held_close(household_id, task, act, note, actor),
    do: Service.withdraw_held_close(household_id, task, act, note, actor)
  )

  @doc "See `Service.own_layer/5`."
  defexport(own_layer(household_id, task, act, note, actor),
    do: Service.own_layer(household_id, task, act, note, actor)
  )

  @doc "See `Service.pause/3`."
  defexport(pause(household_id, note, actor), do: Service.pause(household_id, note, actor))

  @doc "See `Service.record_rerun/6`."
  defexport(record_rerun(household_id, task, act, head, runs, actor),
    do: Service.record_rerun(household_id, task, act, head, runs, actor)
  )

  @doc "See `Service.reopen/5`."
  defexport(reopen(household_id, task, act, note, actor),
    do: Service.reopen(household_id, task, act, note, actor)
  )

  @doc "See `Service.reset_documents/4`."
  defexport(reset_documents(household_id, task, reason, actor),
    do: Service.reset_documents(household_id, task, reason, actor)
  )

  @doc "See `Service.reset_template/5`."
  defexport(reset_template(household_id, task, reason, template, actor),
    do: Service.reset_template(household_id, task, reason, template, actor)
  )

  @doc "See `Service.respell_artifacts/4`."
  defexport(respell_artifacts(household_id, task, changes, actor),
    do: Service.respell_artifacts(household_id, task, changes, actor)
  )

  @doc "See `Service.rest_step/4`."
  defexport(rest_step(household_id, task, act, run),
    do: Service.rest_step(household_id, task, act, run)
  )

  @doc "See `Service.resume/3`."
  defexport(resume(household_id, note, actor), do: Service.resume(household_id, note, actor))

  @doc "See `Service.resume/4`."
  defexport(resume(household_id, note, actor, expected_revision),
    do: Service.resume(household_id, note, actor, expected_revision)
  )

  @doc "See `Service.return_pr/5`."
  defexport(return_pr(household_id, task, act, attrs, actor),
    do: Service.return_pr(household_id, task, act, attrs, actor)
  )

  @doc "See `Service.route_question/6`."
  defexport(route_question(household_id, task, act, assignee, note, actor),
    do: Service.route_question(household_id, task, act, assignee, note, actor)
  )

  @doc "See `Service.set_household_runs/4`."
  defexport(set_household_runs(household_id, runs, note, actor),
    do: Service.set_household_runs(household_id, runs, note, actor)
  )

  @doc "See `Service.set_task_wait/5`."
  defexport(set_task_wait(household_id, task, on, reason, actor),
    do: Service.set_task_wait(household_id, task, on, reason, actor)
  )

  @doc "See `Service.settle_auto_merge/6`."
  defexport(settle_auto_merge(household_id, task, act, sha, gate, actor),
    do: Service.settle_auto_merge(household_id, task, act, sha, gate, actor)
  )

  @doc "See `Service.settle_merge/5`."
  defexport(settle_merge(household_id, task, act, sha, actor),
    do: Service.settle_merge(household_id, task, act, sha, actor)
  )

  @doc "See `Service.settle_merge/6`."
  defexport(settle_merge(household_id, task, act, sha, actor, base),
    do: Service.settle_merge(household_id, task, act, sha, actor, base)
  )

  @doc "See `Service.settle_release/5`."
  defexport(settle_release(household_id, task, act, sha, actor),
    do: Service.settle_release(household_id, task, act, sha, actor)
  )

  @doc "See `Service.skip/5`."
  defexport(skip(household_id, task, act, note, actor),
    do: Service.skip(household_id, task, act, note, actor)
  )

  @doc "See `Service.sort_preview/2`."
  defexport(sort_preview(id, batch), do: Service.sort_preview(id, batch))

  @doc "See `Service.stand_waiver/4`."
  defexport(stand_waiver(household_id, task, note, actor),
    do: Service.stand_waiver(household_id, task, note, actor)
  )

  @doc "See `Service.take/4`."
  defexport(take(household_id, task, act, actor),
    do: Service.take(household_id, task, act, actor)
  )

  @doc "See `Service.take/5`."
  defexport(take(household_id, task, act, actor, opts),
    do: Service.take(household_id, task, act, actor, opts)
  )

  @doc "See `Service.withdraw_question/5`."
  defexport(withdraw_question(household_id, task, question, note, actor),
    do: Service.withdraw_question(household_id, task, question, note, actor)
  )

  @doc "See `Service.withdraw_waiver/5`."
  defexport(withdraw_waiver(household_id, task, act, note, actor),
    do: Service.withdraw_waiver(household_id, task, act, note, actor)
  )

  @doc "See `Space.members/1`."
  defexport(space_members(key), do: Space.members(key))

  @doc "See `Space.workspace?/1`."
  defexport(space_workspace?(key), do: Space.workspace?(key))

  @doc "See `State.running?/1`."
  defexport(state_running?(household_id), span: false, do: State.running?(household_id))

  @doc "See `State.work_runs/1`."
  defexport(state_work_runs(household_id), span: false, do: State.work_runs(household_id))

  @doc "See `Task.Listening.bounds/0`."
  defexport(listening_bounds(), do: Listening.bounds())

  @doc "See `Templates.layers_for/3`."
  defexport(templates_layers_for(household_id, attrs, owner),
    do: Templates.layers_for(household_id, attrs, owner)
  )

  @doc "See `Service.schedule_settings_fault/4`."
  @spec schedule_settings_fault(String.t(), String.t() | nil, map() | nil, boolean()) ::
          String.t() | nil
  defexport(schedule_settings_fault(household_id, template, settings, witness?),
    do: Service.schedule_settings_fault(household_id, template, settings, witness?)
  )

  @doc "See `Templates.resolve/4`."
  defexport(templates_resolve(household_id, layers, owner, attrs),
    do: Templates.resolve(household_id, layers, owner, attrs)
  )

  @doc "See `Templates.starters/0`."
  defexport(templates_starters(), do: Templates.starters())

  @doc "See `Sessions.on?/1`: whether her agreement lets her fire, claim and reopen delegated sessions."
  defexport(sessions_on?(resident_id), do: QueueSessions.on?(resident_id))

  @doc "See `Sessions.switched_off_words/0`."
  defexport(sessions_switched_off_words(),
    span: false,
    do: QueueSessions.switched_off_words()
  )
end
