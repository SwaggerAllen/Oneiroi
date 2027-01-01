defmodule Oneiroi.Sunna.Queue.Triage do
  @moduledoc """
  Residents' triage of the house's backlog (sunna/queue#16 to #20,
  sunna/backlog#5 to #10): a task's priority, a resident's moves that
  name only what moves, the flat list, the bulk call and restore. One
  set of checks serves the single acts, the bulk call and the Work
  screen: every change is decided by the aggregate it belongs to, and a
  resident's change is first held to never unscheduling, by its result
  (`Oneiroi.Sunna.Backlog.Schedule`): the live tasks open before and
  after it, worked out over the board as it stands under the household
  lock.

  The widened authority is the house queue's alone: on a succession
  workspace's queue the new acts are refused whole, and the old ones
  keep their old rules (sunna/queue#20).
  """
  import Ecto.Query

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.Plugins
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue, as: S

  # The bulk call's limit (sunna/queue#20: at least 50) and the flat
  # list's page (sunna/backlog#9): the build's.
  @limit 50
  @page 25

  @doc "The new acts, the house queue's alone (sunna/queue#20)."
  def house_acts,
    do: ~w(task_priority task_list batch_place batch_unplace backlog_move bulk restore task_reset)

  @doc "Whose queue it is and who is calling: the house's or a succession's, a coder or not."
  def context(h, opts), do: %{house: not Space.workspace?(h), coder: opts[:coder] == true}

  @doc "The board as the work line reads it, its live tasks and entries."
  def live(h), do: Scope.platform(fn -> Backlog.board_load(Repo, h, :live) end)

  # ---- one task's priority (sunna/queue#16) ----

  @doc "Sets or clears one task's priority: a witness's or a resident's, on a live task."
  def priority(h, a, actor, ctx) do
    Moves.locked(h, fn ->
      board = live(h)
      n = a["task"]
      t = Enum.find(board.live, &(&1.number == n))
      value = level(a["priority"])
      context = priority_context(h, n, board, ctx)

      checked =
        if t && value != :invalid && value != context.previous,
          do: unscheduled(h, actor, board, Backlog.schedule_task(board, n, %{priority: value})),
          else: :ok

      with :ok <- checked,
           {:ok, events} <- dispatch(h, "task_priority", a, actor, board, context) do
        {:ok, %{ok: true, task: n, priority: value, changed: events != []}}
      end
    end)
  end

  @doc """
  What a priority change on task `n` is decided with: whether it is live
  (a task in triage takes a priority as a live one does, sunna/queue#20)
  and the priority it has. The task page's one check reads it too
  (sunna/queue#22).
  """
  def priority_context(h, n), do: priority_context(h, n, live(h), %{})

  # What the household's decision is told beside a priority: whether the
  # task is live, a task in triage taking one as a live one does
  # (sunna/queue#20), and its priority before.
  defp priority_context(h, n, board, ctx) do
    t = Enum.find(board.live, &(&1.number == n))
    previous = if t, do: t.priority, else: priority_of(h, n)
    Map.merge(ctx, %{live: not is_nil(t) or triage?(h, n), previous: previous})
  end

  @doc """
  Whether `actor` may set task `n`'s priority to `value` now
  (sunna/queue#46): the household's own decision on it, asked without
  dispatching, `:ok` or its refusal. An accept asks it before it
  writes anything (sunna/backlog#12).
  """
  def priority_check(h, n, value, actor, ctx) do
    state = household(h)
    ask_priority(h, state, live(h), n, value, actor, ctx)
  end

  @doc """
  Whether the task page offers the priority control to `actor`
  (sunna/queue#46, client#59): nil on a succession's queue; otherwise
  the household's own decision on leaving the priority as it is, asked
  without dispatching, offered or refused with its words.
  """
  def priority_offer(h, n, actor, opts \\ []) do
    case priority_offers(h, [n], actor, opts) do
      nil -> nil
      offers -> Map.fetch!(offers, n)
    end
  end

  @doc "`priority_offer/4` for several tasks, the household read once: each number to its offer."
  def priority_offers(h, numbers, actor, opts \\ []) do
    ctx = context(h, opts)

    if ctx.house do
      state = household(h)
      board = live(h)
      Map.new(numbers, &{&1, offer(ask_priority(h, state, board, &1, :keep, actor, ctx))})
    end
  end

  defp offer(:ok), do: %{offered: true, reason: nil}
  defp offer({:error, e}), do: %{offered: false, reason: reason(e)}

  defp household(h),
    do: Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{h}")

  defp ask_priority(h, state, board, n, value, actor, ctx) do
    context = priority_context(h, n, board, ctx)

    command = %C.ChangeBoard{
      id: h,
      actor: actor,
      at: Clock.now(),
      data: %{"task" => n, "priority" => if(value == :keep, do: context.previous, else: value)},
      action: "task_priority",
      revision: Ecto.UUID.generate(),
      expected_revision: state.backlog_revision,
      witness: nil,
      context: context
    }

    case Household.execute(state, command) do
      {:error, _} = refused -> refused
      _events -> :ok
    end
  end

  defp level(n) when n in 1..5, do: n
  defp level(none) when none in [nil, "none"], do: nil
  defp level(_), do: :invalid

  defp priority_of(h, n) do
    Scope.platform(fn ->
      Repo.one(
        from(t in S.Task, where: t.household_id == ^h and t.number == ^n, select: t.priority)
      )
    end)
  end

  # ---- a resident's board changes, held to never unscheduling ----

  @doc """
  A resident's label change, or a rule she saves, refused when it would
  close a task in an open entry (sunna/backlog#5, #6); nothing else is
  checked here, and a witness's change is never held.
  """
  def guard(h, action, a, %{kind: :resident} = actor, %{house: true}) do
    case action do
      "task_labels" ->
        labels_guard(h, a, actor)

      "batch_make" when is_binary(:erlang.map_get("rule", a)) ->
        rule_guard(h, nil, a, actor)

      "batch_edit" when is_binary(:erlang.map_get("rule", a)) ->
        rule_guard(h, a["batch"], a, actor)

      _ ->
        :ok
    end
  end

  def guard(_h, _action, _a, _actor, _ctx), do: :ok

  defp labels_guard(h, a, actor) do
    board = live(h)

    case Enum.find(board.live, &(&1.number == a["task"])) do
      nil ->
        :ok

      t ->
        labels = Enum.uniq(t.labels ++ List.wrap(a["add"])) -- List.wrap(a["remove"])
        unscheduled(h, actor, board, Backlog.schedule_task(board, t.number, %{labels: labels}))
    end
  end

  defp rule_guard(h, n, a, actor) do
    board = live(h)

    with {:ok, _} <- Backlog.batch_rule_parse(a["rule"]),
         true <- is_nil(n) or Enum.any?(board.rows, &match?(%{kind: "batch", number: ^n}, &1)) do
      later = Backlog.schedule_rule(board, n, a["rule"], a["position"], a["open"])
      unscheduled(h, actor, board, later)
    else
      _ -> :ok
    end
  end

  @doc "What the aggregate is told beside a board change: the task's liveness, a batch's live tasks."
  def extra(h, action, a) when action in ~w(task_labels batch_delete) do
    board = live(h)

    case action do
      "task_labels" ->
        %{live: Enum.any?(board.live, &(&1.number == a["task"])) or triage?(h, a["task"])}

      "batch_delete" ->
        row = batch_row(board, a["batch"])
        %{members: if(row, do: row.tasks, else: [])}
    end
  end

  def extra(_h, _action, _a), do: %{}

  # ---- moves that name only what moves (sunna/backlog#5) ----

  @doc """
  A move: `batch_place` (live tasks into a hand batch, at its top, its
  bottom or after a task in it), `batch_unplace` (out of their hand
  batch, each loose and closed just after it), `backlog_move` (a batch
  or a loose task to the top, the bottom, or before or after another
  entry), and a resident's `batch_open` and `batch_close`. Worked out
  against the order as it stands, under the household lock.
  """
  def move(h, action, a, actor, ctx) do
    Moves.locked(h, fn ->
      board = live(h)

      with :ok <- not_triage(h, placed(action, a)),
           {:ok, raw, moves, exception} <- moved(board, action, a),
           later = Backlog.schedule_settle(raw),
           :ok <- unscheduled(h, actor, board, later, exception),
           opened = Backlog.schedule_opening(board, later),
           context = move_context(ctx, board, raw, moves, opened, actor),
           {:ok, _} <- dispatch(h, action, a, actor, board, context) do
        {:ok,
         %{ok: true, moved: moves, opened: opened, closed: Backlog.schedule_closing(board, later)}}
      end
    end)
  end

  # What the household's decision is told beside a move: the order it
  # writes, the explicit moves, what she scheduled, and the rule batches'
  # members as they stand (sunna/backlog#5, #6).
  defp move_context(ctx, board, raw, moves, opened, actor) do
    rule_members =
      for %{kind: "batch", batch_kind: "rule"} = r <- board.rows,
          into: %{},
          do: {r.number, r.tasks}

    Map.merge(ctx, %{
      entries: Backlog.schedule_entries(raw),
      moves: moves,
      scheduled: if(actor.kind == :resident, do: opened, else: []),
      rule_members: rule_members
    })
  end

  defp moved(board, "batch_open", a), do: open_close(board, a["batch"], true)
  defp moved(board, "batch_close", a), do: open_close(board, a["batch"], false)

  defp moved(board, "batch_place", a) do
    n = a["batch"]
    tasks = a["tasks"]
    at = if a["after"], do: {:after, a["after"]}, else: a["at"] || "bottom"

    with :ok <- placeable(board, batch_row(board, n), n, tasks, at) do
      moves =
        for t <- tasks,
            do: %{
              "kind" => "task",
              "number" => t,
              "from" => place_of(board, t),
              "to" => "batch #{n}"
            }

      {:ok, Backlog.schedule_place(board, tasks, n, at), moves, nil}
    end
  end

  defp moved(board, "batch_unplace", a) do
    tasks = a["tasks"]

    with :ok <- unplaceable(board, tasks) do
      from = Map.new(tasks, &{&1, task(board, &1).batch})

      moves =
        for t <- tasks,
            do: %{"kind" => "task", "number" => t, "from" => "batch #{from[t]}", "to" => "loose"}

      {:ok, Backlog.schedule_place(board, tasks, nil, nil), moves, from}
    end
  end

  defp moved(board, "backlog_move", a) do
    entry = if a["batch"], do: {"batch", a["batch"]}, else: {"task", a["task"]}

    with {:ok, to} <- destination(board, a, entry),
         :ok <- movable(board, entry) do
      {kind, n} = entry
      from = position(board, entry)
      raw = Backlog.schedule_move(board, entry, to)
      move = %{"kind" => kind, "number" => n, "from" => from, "to" => position(raw, entry)}
      {:ok, raw, [move], nil}
    end
  end

  defp placeable(_board, nil, n, _tasks, _at), do: refuse(:batch, "Unknown or deleted batch #{n}")

  defp placeable(_board, %{batch_kind: "rule"}, n, _tasks, _at),
    do: refuse(:computed_in, "Batch #{n} membership is computed")

  defp placeable(board, row, n, tasks, at) do
    with :ok <- live_tasks(board, tasks) do
      if bad_after?(at, tasks, row.tasks),
        do: refuse(:after, "T#{elem(at, 1)} is not a task of batch #{n} to place after"),
        else: :ok
    end
  end

  defp unplaceable(board, tasks) do
    with :ok <- live_tasks(board, tasks) do
      case Enum.filter(tasks, &is_nil(task(board, &1).batch)) do
        [] -> :ok
        [t | _] -> refuse(:loose, "T#{t} is in no batch, so there is nothing to take it out of")
      end
    end
  end

  # Live tasks of the backlog, none in a rule batch, whose membership is
  # computed (sunna/backlog#6).
  defp live_tasks(board, tasks) do
    cond do
      (missing = unknown(board, tasks)) != [] ->
        refuse(:task, "Task #{hd(missing)} is not a live task of the backlog")

      (ruled = in_rule(board, tasks)) != [] ->
        refuse(
          :computed_out,
          "T#{hd(ruled)} is in a rule batch, and rule batch membership is computed"
        )

      true ->
        :ok
    end
  end

  defp open_close(board, n, open) do
    case batch_row(board, n) do
      nil ->
        refuse(:batch, "Unknown or deleted batch #{n}")

      row ->
        move = %{
          "kind" => "batch",
          "number" => n,
          "from" => open_words(row.open),
          "to" => open_words(open)
        }

        exception = if open, do: nil, else: {:close, n}
        {:ok, Backlog.schedule_open_batch(board, n, open), [move], exception}
    end
  end

  defp open_words(true), do: "open"
  defp open_words(_closed), do: "closed"

  defp destination(_board, %{"to" => to}, _entry) when to in ["top", "bottom"], do: {:ok, to}

  defp destination(board, %{"before" => ref}, entry) when is_map(ref),
    do: beside(board, :before, ref, entry)

  defp destination(board, %{"after" => ref}, entry) when is_map(ref),
    do: beside(board, :after, ref, entry)

  defp destination(_board, _a, _entry),
    do: refuse(:to, "Supply to (top or bottom), before or after")

  defp beside(board, side, ref, entry) do
    target = if ref["batch"], do: {"batch", ref["batch"]}, else: {"task", ref["task"]}

    cond do
      target == entry ->
        refuse(:to, "An entry is not moved before or after itself")

      not Enum.any?(board.rows, &({&1.kind, &1.number} == target)) ->
        refuse(:to, "#{words(target)} is not an entry of the backlog")

      true ->
        {:ok, {side, target}}
    end
  end

  defp movable(board, {kind, n} = entry) do
    cond do
      Enum.any?(board.rows, &({&1.kind, &1.number} == entry)) ->
        :ok

      kind == "task" and task(board, n) ->
        refuse(
          :in_batch,
          "T#{n} is in batch #{task(board, n).batch}: place it with batch_place or take it out with batch_unplace"
        )

      true ->
        refuse(:entry, "#{words(entry)} is not an entry of the backlog")
    end
  end

  defp position(board, entry) do
    i = Enum.find_index(board.rows, &({&1.kind, &1.number} == entry))
    "place #{i + 1} of #{length(board.rows)}"
  end

  defp bad_after?({:after, m}, tasks, members), do: m in tasks or m not in members
  defp bad_after?(_, _, _), do: false

  defp words({"batch", n}), do: "Batch #{n}"
  defp words({"task", n}), do: "T#{n}"

  defp batch_row(board, n), do: Enum.find(board.rows, &match?(%{kind: "batch", number: ^n}, &1))
  defp task(board, n), do: Enum.find(board.live, &(&1.number == n))
  defp unknown(board, tasks), do: Enum.reject(tasks, &task(board, &1))

  defp in_rule(board, tasks) do
    rules = for %{kind: "batch", batch_kind: "rule", number: n} <- board.rows, do: n
    Enum.filter(tasks, &(task(board, &1).batch in rules))
  end

  defp place_of(board, n) do
    case task(board, n).batch do
      nil -> "loose"
      b -> "batch #{b}"
    end
  end

  # ---- a task in triage (sunna/queue#20) ----

  @doc """
  Whether task `n` is in triage: open, unarchived, not yet accepted,
  folded or dropped (sunna/queue#6). It is no entry of the backlog, so
  it is in neither set never unscheduling compares (sunna/backlog#5).
  """
  def triage?(h, n) when is_integer(n) do
    match?(
      %{triage: "open", status: "open", archived_at: nil},
      Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end)
    )
  end

  def triage?(_h, _n), do: false

  @doc """
  A placement, a move or (in the bulk call) a reset or a drop naming a
  task in triage, refused, pointing to triage's own acts: it leaves
  triage only by its one decision, so nothing else is a way round the
  accept (sunna/queue#20, sunna/backlog#11).
  """
  def not_triage(h, tasks) do
    case Enum.find(List.wrap(tasks), &triage?(h, &1)) do
      nil ->
        :ok

      n ->
        refuse(
          :triage,
          "T#{n} is in triage, outside the backlog: it leaves triage only by its decision, accept, fold or drop (queue (action: \"triage_accept\"), queue (action: \"triage_fold\"), queue (action: \"triage_drop\"))"
        )
    end
  end

  defp placed(action, a) when action in ~w(batch_place batch_unplace),
    do: if(is_list(a["tasks"]), do: a["tasks"], else: [])

  defp placed("backlog_move", a), do: if(a["batch"], do: [], else: List.wrap(a["task"]))
  defp placed(_action, _a), do: []

  # ---- never unschedule (sunna/backlog#5) ----

  @doc """
  A resident's change, refused when it would leave a task closed that
  was in an open entry, naming the task; a witness's never. The one
  exception is her own scheduling: closing a batch she opened, or
  taking out of an open batch a task she placed there, when every task
  it would close is recorded hers from that batch, nobody else having
  moved it, or opened or closed that batch, since.
  """
  def unscheduled(h, actor, before, later, exception \\ nil)

  def unscheduled(_h, %{kind: kind}, _before, _later, _exception) when kind != :resident, do: :ok

  def unscheduled(h, actor, before, later, exception) do
    case Backlog.schedule_closing(before, later) do
      [] ->
        :ok

      closing ->
        case Enum.reject(closing, &hers?(h, actor, &1, exception)) do
          [] -> :ok
          others -> unschedule_refused(others, later)
        end
    end
  end

  # A task this change closes that is her own scheduling, untouched since.
  defp hers?(_h, _actor, _n, nil), do: false

  defp hers?(h, actor, n, exception) do
    records = State.get(h).scheduled || %{}
    me = "resident:#{actor.id}"

    batch =
      case exception do
        {:close, b} -> b
        from when is_map(from) -> from[n]
        _ -> :none
      end

    match?(%{"by" => ^me, "batch" => ^batch}, records[to_string(n)])
  end

  defp unschedule_refused(closing, later) do
    named =
      Enum.map_join(closing, "; ", fn n ->
        "T#{n} is open and would be closed (#{landing(later, n)})"
      end)

    refuse(
      :unschedule,
      named <>
        ". A resident schedules work but never unschedules it, unless she is taking back her own scheduling that nobody else has touched since; nothing changed"
    )
  end

  defp landing(board, n) do
    case Enum.find(board.rows, &(&1.kind == "batch" and n in &1.tasks)) do
      nil -> "loose and closed"
      %{number: :new} -> "in the new closed rule batch"
      %{number: b} -> "in closed batch #{b}"
    end
  end

  # ---- the flat list (sunna/backlog#9) ----

  @doc """
  Every live task in the backlog, in backlog order, each once, a page at
  a time, filtered by project, owner, template, labels, priority,
  batch, open or closed, and started or not.
  """
  def list(h, a) do
    board = live(h)
    entries = Backlog.board_entries(board)
    tasks = Map.new(board.live, &{&1.number, &1})

    ordered =
      Enum.flat_map(entries, fn
        %{kind: "batch"} = e ->
          for {n, i} <- Enum.with_index(e.tasks, 1), do: {n, e.number, i, e.open}

        e ->
          [{e.number, nil, nil, e.open}]
      end)

    numbers = Enum.map(ordered, &elem(&1, 0))
    started = started(h, numbers)
    waits = Reads.task_waits(h, numbers)

    rows =
      for {n, batch, place, open} <- ordered, t = tasks[n] do
        %{
          number: n,
          title: t.title,
          project: t.project,
          owner: t.owner,
          template: t.template,
          edited: t.forked == true,
          priority: t.priority,
          labels: t.labels,
          batch: batch,
          place: place,
          open: open,
          waits_on: Enum.map(Map.get(waits, n, []), & &1.number),
          started: not is_nil(started[n]),
          questionable: not is_nil(t.mark),
          source_task: t.source_task,
          outcome: opening(t.outcome)
        }
      end

    matching = Enum.filter(rows, &matches?(&1, a))
    page = a["page"] || 1
    shown = Enum.slice(matching, (page - 1) * @page, @page)
    last = page * @page >= length(matching)

    {:ok,
     %{
       page: page,
       count: length(matching),
       total: length(rows),
       tasks: shown,
       last: last,
       next: if(last, do: nil, else: %{action: "task_list", page: page + 1})
     }}
  end

  defp opening(nil), do: nil

  defp opening(text) do
    if String.length(text) > 240, do: String.slice(text, 0, 239) <> "…", else: text
  end

  defp matches?(row, a) do
    Enum.all?(
      [
        is_nil(a["project"]) or row.project == a["project"],
        is_nil(a["owner"]) or row.owner == a["owner"],
        is_nil(a["template"]) or row.template == a["template"],
        Enum.all?(List.wrap(a["label"]), &(&1 in row.labels)),
        not Map.has_key?(a, "priority") or row.priority == level(a["priority"]),
        not Map.has_key?(a, "batch") or row.batch == none(a["batch"]),
        is_nil(a["open"]) or row.open == a["open"],
        is_nil(a["started"]) or row.started == a["started"]
      ],
      & &1
    )
  end

  defp none("none"), do: nil
  defp none(n), do: n

  @doc """
  Whether each task has started, by the template reset's check
  (sunna/queue#18), read off the projection: the first fact, or nil.
  """
  def started(h, numbers) do
    Scope.platform(fn ->
      acts =
        Repo.all(
          from(a in S.Activity,
            where: a.household_id == ^h and a.task in ^numbers,
            select:
              map(a, [:task, :act_id, :type, :approved_pin, :waived_by, :status, :slot, :artifact])
          )
        )

      questions =
        Repo.all(
          from(q in S.Question,
            where:
              q.household_id == ^h and q.task in ^numbers and q.status in ["open", "answered"] and
                not q.removed,
            select: {q.task, q.citation, q.status}
          )
        )

      facts =
        for a <- acts,
            fact = act_fact(a),
            reduce: %{} do
          acc -> Map.put_new(acc, a.task, fact)
        end

      Enum.reduce(questions, facts, fn {n, c, status}, acc ->
        Map.put_new(acc, n, "question #{c} #{status}")
      end)
    end)
  end

  defp act_fact(a) do
    cond do
      a.type == "review" and is_binary(a.approved_pin) ->
        "#{a.act_id} approved"

      is_binary(a.waived_by) ->
        "#{a.act_id} waived"

      is_binary(a.slot) and is_binary(a.artifact) and not String.starts_with?(a.artifact, "slot:") ->
        "slot #{a.slot} filled (#{a.act_id})"

      a.status in ~w(done skipped active blocked failed) ->
        "#{a.act_id} #{a.status}"

      true ->
        nil
    end
  end

  # ---- restore (sunna/queue#19) ----

  @doc """
  The inputs a restore is decided on, read off the projection at its
  click: each own wait's target (stands, or cleared and why), the
  questions its drop withdrew, and the tasks its drop released.
  """
  def restore_inputs(h, n) do
    Scope.platform(fn -> inputs(h, n, Repo.get_by(S.Task, household_id: h, number: n)) end)
  end

  defp inputs(_h, _n, task) when is_nil(task) or is_nil(task.completed_at),
    do: %{waits: %{}, withdrawn: [], released: []}

  defp inputs(h, n, %{completed_at: at}) do
    reasons = own_waits(h, n)

    %{
      waits: Map.new(Map.keys(reasons), &{&1, target(h, &1, at, reasons[&1], n)}),
      withdrawn: withdrawn(h, n, at),
      released: released(h, n, at)
    }
  end

  # Its own waits as recorded, each with its reason: those its drop
  # cleared, on its history, and any still stored.
  defp own_waits(h, n) do
    history =
      Repo.all(
        from(l in S.History,
          where: l.household_id == ^h and l.task == ^n and l.what == "waits on",
          select: {l.outcome, l.note}
        )
      )

    current =
      Repo.all(
        from(w in S.TaskWait,
          where: w.household_id == ^h and w.task == ^n,
          select: {w.waits_on, w.reason}
        )
      )

    for({on, note} <- history, {m, ""} <- [Integer.parse(on || "")], into: %{}, do: {m, note})
    |> Map.merge(Map.new(current))
  end

  # The questions its drop withdrew, as the platform (sunna#197).
  defp withdrawn(h, n, at) do
    Repo.all(
      from(q in S.Question,
        where:
          q.household_id == ^h and q.task == ^n and q.status == "withdrawn" and
            q.closed_by == "platform" and q.closed_at >= ^at,
        select: q.citation
      )
    )
  end

  # The tasks its drop released: each one's wait on it cleared since.
  defp released(h, n, at) do
    named = to_string(n)

    Repo.all(
      from(l in S.History,
        where:
          l.household_id == ^h and l.what == "no longer waits" and
            l.outcome == ^named and l.at >= ^at and l.task != ^n,
        order_by: l.task,
        distinct: true,
        select: l.task
      )
    )
  end

  # A wait's target read at the restore (sunna/queue#19): cleared when
  # it has completed, reached its release, or been dropped or archived,
  # or closed at any time while this task was dropped; folded into
  # another task, it moves to that fold's source, read the same way
  # (sunna/queue#8), and clears there when the source has closed or is
  # this task; otherwise it stands, with its reason.
  defp target(h, on, dropped_at, reason, n) do
    case folded_into(h, Repo.get_by(S.Task, household_id: h, number: on), MapSet.new([on])) do
      nil ->
        case cleared(h, on, Repo.get_by(S.Task, household_id: h, number: on), dropped_at) do
          nil -> {"stands", reason}
          why -> {"cleared", why}
        end

      ^n ->
        {"cleared", "T#{on} was folded into this task"}

      source ->
        moved(h, on, source, dropped_at, reason)
    end
  end

  defp moved(h, on, source, dropped_at, reason) do
    case cleared(h, source, Repo.get_by(S.Task, household_id: h, number: source), dropped_at) do
      nil -> {"moved", source, reason}
      why -> {"cleared", "T#{on} was folded into T#{source}, and #{why}"}
    end
  end

  # The fold's source a folded task's work now is in, followed through a
  # source folded in turn; nil for a task not folded.
  defp folded_into(h, %{status: "folded"} = t, seen) do
    source = (t.triage_decision || %{})["source"] || t.source_task

    if is_integer(source) and not MapSet.member?(seen, source) do
      next = Repo.get_by(S.Task, household_id: h, number: source)
      folded_into(h, next, MapSet.put(seen, source)) || source
    end
  end

  defp folded_into(_h, _t, _seen), do: nil

  defp cleared(_h, on, nil, _at), do: "T#{on} no longer exists"
  defp cleared(_h, on, %{archived_at: a}, _at) when not is_nil(a), do: "T#{on} was archived"
  defp cleared(_h, on, %{status: "complete"}, _at), do: "T#{on} completed"
  defp cleared(_h, on, %{status: "dropped"}, _at), do: "T#{on} was dropped"

  defp cleared(h, on, _t, dropped_at) do
    cond do
      Repo.exists?(
        from(a in S.Activity,
          where: a.household_id == ^h and a.task == ^on and a.awaiting_release == true
        )
      ) ->
        "T#{on} reached its release"

      closed = closed_since(h, on, dropped_at) ->
        "T#{on} #{closed_words(closed)} while this task was dropped, and a cleared wait stays cleared"

      true ->
        nil
    end
  end

  defp closed_since(h, on, dropped_at) do
    Repo.one(
      from(l in S.History,
        where:
          l.household_id == ^h and l.task == ^on and l.what in ["completed", "dropped"] and
            l.at >= ^dropped_at,
        order_by: l.at,
        limit: 1,
        select: l.what
      )
    )
  end

  defp closed_words("completed"), do: "completed"
  defp closed_words("dropped"), do: "was dropped"

  @doc """
  Whether the task page offers Restore (client#59, sunna/queue#19): nil
  for a task not dropped or a succession's; otherwise its task's own
  decision, asked without dispatching, offered or refused with its words.
  """
  def restore_offer(h, n, actor) do
    with false <- Space.workspace?(h),
         %{status: "dropped"} <-
           Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end) do
      state =
        Commanded.aggregate_state(Oneiroi.Commanded, Oneiroi.Sunna.Queue.Task, "task-#{h}-#{n}")

      command = %C.RestoreTask{
        actor: actor,
        at: Clock.now(),
        id: h,
        task: n,
        house: true,
        waits: %{},
        withdrawn: restore_inputs(h, n).withdrawn,
        released: [],
        enabled: Plugins.enabled_units(h)
      }

      case Oneiroi.Sunna.Queue.Task.execute(state, command) do
        {:error, e} -> %{offered: false, reason: reason(e)}
        _events -> %{offered: true, reason: nil}
      end
    else
      _ -> nil
    end
  end

  @doc """
  A resident's restore held to never unscheduling (sunna/backlog#5): the
  task back loose at the bottom, where a closed rule batch may claim it
  and so take the top from the entry open only because it was first. A
  task dropped from triage goes back to triage, outside the backlog
  (sunna/queue#19), so its restore schedules nothing.
  """
  def restore_guard(_h, _n, %{kind: kind}) when kind != :resident, do: :ok

  def restore_guard(h, n, actor) do
    board = live(h)

    case Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end) do
      %{status: "dropped", triage: triage} = t when triage not in ["dropped", "withdrawn"] ->
        back = Map.take(t, [:number, :labels, :project, :priority, :title, :owner])
        unscheduled(h, actor, board, Backlog.schedule_add(board, back))

      _other ->
        :ok
    end
  end

  @doc """
  A resident's accept held to never unscheduling (sunna/backlog#5,
  sunna/backlog#11): the task in triage is in neither set, but once accepted it is an
  entry's member, and joining an empty closed batch ranked above the
  entry open only because it is first would close that entry. `batch`
  the hand batch it joins, or nil for the rule batch its labels match.
  A witness's accept is never held.
  """
  def accept_guard(h, n, batch, labels, actor, priority \\ :keep)

  def accept_guard(_h, _n, _batch, _labels, %{kind: kind}, _priority) when kind != :resident,
    do: :ok

  def accept_guard(h, n, batch, labels, actor, priority) do
    board = live(h)
    t = Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end)
    back = Map.take(t, [:number, :project, :priority, :title, :owner])
    back = if priority == :keep, do: back, else: %{back | priority: priority}
    later = Backlog.schedule_add(board, Map.merge(back, %{labels: labels, batch: batch}))
    unscheduled(h, actor, board, later)
  end

  @doc """
  A restore's loop check (sunna/queue#19): the waits that stand and those
  moved to a fold's source, together, against the house's waits; every
  loop they could close passes through the restored task.
  """
  def restore_loop(h, n, waits) do
    stood = for {on, w} <- waits, to <- List.wrap(standing(on, w)), do: to
    %{known: known, waits: graph} = Reads.waits(h)

    Enum.find_value(stood, :ok, fn on ->
      case Rules.graph_block_verdict(known, Map.delete(graph, n), n, on) do
        :cycle -> refuse(:loop, "Restoring T#{n} would make a loop of waits through T#{on}")
        _ -> nil
      end
    end)
  end

  defp standing(on, {"stands", _reason}), do: on
  defp standing(_on, {"moved", to, _reason}), do: to
  defp standing(_on, _cleared), do: nil

  # ---- the bulk call (sunna/queue#20) ----

  @doc """
  One call, many tasks: groups, each naming tasks and its changes, every
  task and change checked by its single act's rule and landing or
  refused on its own, answered one line per task and per change.
  `acts` the single acts as the service runs them.
  """
  def bulk(h, a, actor, ctx, acts) do
    groups = a["groups"]

    with :ok <- groups_ok(groups),
         :ok <- within_limit(groups) do
      lines = Enum.flat_map(groups, &group_lines(h, &1, actor, ctx, acts))
      {:ok, %{ok: true, lines: lines}}
    end
  end

  # One group's lines, task by task. A placement that names a place
  # lands the group's tasks in the order given: the first at the place
  # named, each later one directly after the group's last task now in
  # the batch, so a refused one is skipped and the rest keep their order
  # (sunna/queue#20).
  defp group_lines(h, g, actor, ctx, acts) do
    tasks = g["tasks"]

    {lines, _anchor} =
      tasks
      |> Enum.with_index(1)
      |> Enum.flat_map_reduce(nil, fn {n, i}, last ->
        later = Enum.drop(tasks, i)

        task_lines =
          for change <- changes(g),
              do: line(h, n, anchored(change, last, later), actor, ctx, acts)

        {task_lines, if(in_batch?(task_lines), do: n, else: last)}
      end)

    lines
  end

  defp anchored({"batch", {b, nil}}, _last, _later), do: {"batch", {b, nil, []}}
  defp anchored({"batch", {b, at}}, nil, later), do: {"batch", {b, at, later}}
  defp anchored({"batch", {b, _at}}, last, later), do: {"batch", {b, {:after, last}, later}}
  defp anchored(change, _last, _later), do: change

  defp in_batch?(lines),
    do: Enum.any?(lines, &(&1.change =~ "place in batch" and &1.result in ["done", "unchanged"]))

  @changes ~w(template add remove priority batch out drop)
  @values ~w(at after batch add remove priority template out)

  defp within_limit(groups) do
    count = groups |> Enum.flat_map(& &1["tasks"]) |> Enum.uniq() |> length()

    if count > @limit,
      do:
        refuse(
          :limit,
          "A bulk call takes at most #{@limit} tasks, and this one names #{count}; nothing changed"
        ),
      else: :ok
  end

  defp groups_ok(groups) when is_list(groups) and groups != [] do
    groups
    |> Enum.with_index(1)
    |> Enum.find_value(:ok, fn {g, i} -> group_error(g, i) end)
  end

  defp groups_ok(_), do: refuse(:groups, "Supply groups, a list of {tasks, changes}")

  # Every value of every group is checked before anything changes: a
  # malformed one refuses the whole call, naming the group by its place
  # and the field (sunna/queue#20).
  defp group_error(g, i) when is_map(g) do
    cond do
      not numbered?(g) ->
        refuse(:groups, "Group #{i}: each group names its tasks, as a list of task numbers")

      (extra = Map.keys(g) -- ["tasks", "at", "after" | @changes]) != [] ->
        refuse(:groups, "Group #{i}: unexpected change #{hd(extra)} in a group")

      (bad = Enum.find(@values, &malformed?(g, &1))) != nil ->
        refuse(:groups, "Group #{i}: #{value_words(bad)}; nothing changed")

      changes(g) == [] ->
        refuse(:groups, "Group #{i}: a group names at least one change")

      true ->
        drop_error(g, i)
    end
  end

  defp group_error(_g, i),
    do: refuse(:groups, "Group #{i}: each group names its tasks, as a list of task numbers")

  defp malformed?(g, k), do: Map.has_key?(g, k) and not value_ok?(k, g[k])

  defp value_ok?(k, v) when k in ["at", "after", "batch", "template"] and is_nil(v), do: true
  defp value_ok?("at", v), do: v in ["top", "bottom"]
  defp value_ok?(k, v) when k in ["after", "batch"], do: is_integer(v) and v > 0
  defp value_ok?(k, v) when k in ["add", "remove"], do: is_list(v) and Enum.all?(v, &is_binary/1)
  defp value_ok?("priority", v), do: is_nil(v) or v in 1..5 or v == "none"
  defp value_ok?("template", v), do: Rules.words?(v, Rules.words())
  defp value_ok?("out", v), do: v == true

  defp value_words("at"), do: "at is top or bottom"
  defp value_words("after"), do: "after is the number of a task in the batch"
  defp value_words("batch"), do: "batch is a batch's number"
  defp value_words("add"), do: "add is a list of labels"
  defp value_words("remove"), do: "remove is a list of labels"

  defp value_words("priority"),
    do:
      "priority is 1 (Now), 2 (Next), 3 (Soon), 4 (Later) or 5 (Maybe never), or none to clear it"

  defp value_words("template"), do: "template is the name of a template"
  defp value_words("out"), do: "out is true, to take the tasks out of their batch"

  defp numbered?(%{"tasks" => [_ | _] = tasks}),
    do: Enum.all?(tasks, &(is_integer(&1) and &1 > 0))

  defp numbered?(_), do: false

  defp drop_error(%{"drop" => note} = g, i) do
    cond do
      changes(g) != [{"drop", note}] ->
        refuse(:drop, "Group #{i}: a drop shares its group with no other change")

      not (is_binary(note) and String.trim(note) != "") ->
        refuse(:drop, "Group #{i}: a drop needs a note, given as drop; nothing changed")

      true ->
        nil
    end
  end

  defp drop_error(_g, _i), do: nil

  defp changes(g) do
    for k <- @changes,
        Map.has_key?(g, k),
        v = Map.get(g, k),
        v not in [nil, []] or k == "priority" do
      case k do
        "batch" ->
          {"batch", {v, named_place(g)}}

        _ ->
          {k, v}
      end
    end
  end

  defp line(h, n, {kind, value} = change, actor, ctx, acts) do
    before = place(h, n)

    result = run(h, n, change, actor, ctx, acts)

    base = %{task: n, change: change_words(kind, value)}

    case result do
      :unchanged ->
        Map.put(base, :result, "unchanged")

      :ok ->
        base |> Map.put(:result, "done") |> Map.merge(moved(before, place(h, n)))

      {:ok, extra} when is_map(extra) ->
        base
        |> Map.put(:result, "done")
        |> Map.merge(extra)
        |> Map.merge(moved(before, place(h, n)))

      {:error, e} ->
        base |> Map.put(:result, "refused") |> Map.put(:reason, reason(e))
    end
  end

  defp reason(%{details: details, meaning: meaning}) when is_list(details),
    do: Keyword.get(details, :named) || meaning

  defp reason(%{meaning: meaning}), do: meaning
  defp reason(other), do: inspect(other)

  defp change_words("priority", v), do: "priority #{v || "none"}"
  defp change_words("add", v), do: "add #{Enum.join(v, ", ")}"
  defp change_words("remove", v), do: "remove #{Enum.join(v, ", ")}"
  defp change_words("template", v), do: "reset onto #{v}"
  defp change_words("batch", {b, _, _}), do: "place in batch #{b}"
  defp change_words("batch", {b, _}), do: "place in batch #{b}"
  defp change_words("out", _), do: "take out of its batch"
  defp change_words("drop", _), do: "drop"

  # Where the task is and whether it is open, to say on a done line.
  defp place(h, n) do
    board = live(h)
    t = task(board, n)
    {t && t.batch, MapSet.member?(Backlog.schedule_open(board), n), not is_nil(t)}
  end

  defp moved({b1, o1, _}, {b2, o2, _}) do
    %{}
    |> then(&if(b1 != b2, do: Map.put(&1, :batch, b2), else: &1))
    |> then(&if(not o1 and o2, do: Map.put(&1, :opened, true), else: &1))
  end

  defp run(h, n, {"priority", v}, actor, ctx, _acts) do
    if level(v) != :invalid and level(v) == priority_of(h, n) and
         (task(live(h), n) || triage?(h, n)),
       do: :unchanged,
       else: plain(priority(h, %{"task" => n, "priority" => v}, actor, ctx))
  end

  defp run(h, n, {kind, labels}, _actor, _ctx, acts) when kind in ["add", "remove"] do
    current = Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end)

    effective =
      cond do
        is_nil(current) -> labels
        kind == "add" -> labels -- current.labels
        true -> Enum.filter(labels, &(&1 in current.labels))
      end

    if effective == [] and current,
      do: :unchanged,
      else: plain(acts.labels.(%{"task" => n, kind => effective}))
  end

  defp run(h, n, {kind, _} = change, actor, ctx, acts) when kind in ["template", "drop"] do
    # A reset or a drop of a task in triage is triage's to decide, never
    # the bulk call's (sunna/queue#20); the single acts stay as they are.
    with :ok <- not_triage(h, [n]), do: run_landing(h, n, change, actor, ctx, acts)
  end

  # A placement: unchanged when the task is already where it would land
  # (with no place named, anywhere in the batch; with one, at its anchor
  # among the batch's members, the group's later tasks set aside),
  # otherwise placed there, a task of the batch moved within it.
  defp run(h, n, {"batch", {b, at, later}}, actor, ctx, _acts) do
    board = live(h)

    if there?(board, n, b, at, later) do
      :unchanged
    else
      at = at || "bottom"

      plain(
        move(
          h,
          "batch_place",
          %{"batch" => b, "tasks" => [n], "at" => at_arg(at), "after" => after_arg(at)},
          actor,
          ctx
        )
      )
    end
  end

  defp run(h, n, {"out", _}, actor, ctx, _acts) do
    case task(live(h), n) do
      %{batch: nil} -> :unchanged
      _ -> plain(move(h, "batch_unplace", %{"tasks" => [n]}, actor, ctx))
    end
  end

  defp run_landing(h, n, {"template", onto}, actor, ctx, acts) do
    t = Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end)

    if t && t.template == onto && not t.forked && t.template_version == acts.version.(onto) do
      :unchanged
    else
      with :ok <- plain(acts.reset.(n, onto, ctx, actor)), do: {:ok, edited_words(t && t.forked)}
    end
  end

  defp run_landing(h, n, {"drop", note}, _actor, _ctx, acts) do
    case Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: n) end) do
      %{status: "dropped"} ->
        :unchanged

      _ ->
        with :ok <- plain(acts.drop.(n, note)),
             do: {:ok, %{released: restore_inputs(h, n).released}}
    end
  end

  @doc "What a reset says of layers edited by hand: that it replaced them (sunna/queue#18)."
  def edited_words(true),
    do: %{edited: "its layers were edited by hand, and the reset replaced them"}

  def edited_words(_), do: %{}

  defp named_place(%{"after" => m}) when not is_nil(m), do: {:after, m}
  defp named_place(g), do: g["at"]

  defp there?(board, n, b, at, later) do
    with %{batch: ^b} <- task(board, n),
         %{tasks: members} <- batch_row(board, b) do
      here(members -- later, n, at)
    else
      _ -> false
    end
  end

  defp here(_members, _n, nil), do: true
  defp here(members, n, "top"), do: List.first(members) == n
  defp here(members, n, "bottom"), do: List.last(members) == n

  defp here(members, n, {:after, m}),
    do: Enum.any?(Enum.chunk_every(members, 2, 1, :discard), &(&1 == [m, n]))

  defp at_arg({:after, _}), do: nil
  defp at_arg(at), do: at
  defp after_arg({:after, m}), do: m
  defp after_arg(_), do: nil

  defp plain({:ok, _}), do: :ok
  defp plain(:ok), do: :ok
  defp plain(other), do: other

  # ---- shared ----

  @doc "A board change dispatched on the household's stream, its revision the board's as read."
  def dispatch(h, action, data, actor, board, context) do
    witness = Enum.find(Space.members(h), &(to_string(&1.kind) == "witness"))

    Commands.queue_dispatch(%C.ChangeBoard{
      id: h,
      actor: actor,
      at: Clock.now(),
      data: data,
      action: action,
      revision: Ecto.UUID.generate(),
      expected_revision: board.revision,
      witness: witness && "#{witness.name} (witness:#{witness.id})",
      context: context
    })
  end

  defp refuse(check, msg), do: Backlog.board_decisions_refuse(check, msg)
end
