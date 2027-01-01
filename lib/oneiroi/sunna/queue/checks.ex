defmodule Oneiroi.Sunna.Queue.Checks do
  @moduledoc """
  One check per action on a task's pages (sunna/queue#22): the command
  runs it before it writes anything, and the task's read runs the same
  one, with nothing written, to say what its caller may do now and why
  not.

  The check is the command's own path: the gate before a task's command
  (\`route/4\`: a check-in's own path, a session switched off, a reopen of
  a step blocked out of runs, sunna/work#7) and then the task's aggregate
  deciding the command (\`Oneiroi.Sunna.Queue.Task.execute/2\`), run here on
  the aggregate's state as it stands. An action is enabled exactly when
  that check accepts it; a refused one carries every reason that holds,
  each the refusal itself in the words a press shows (\`words/1\`): the
  questionable mark's first, then an open question's, then the state's,
  found by deciding the same command again on the state with the mark,
  or the questions, set aside. An action the caller could never take
  there is left out (\`present?/4\`); one that is left out is always one
  the check refuses.

  What only the press can know is held still: the document's head, a
  pull request's base, her coder's conversation, a lock another move
  holds. An input the caller gives (a note, a reason, a holder, a task
  to wait on, labels) is given a valid one, and a refusal of only that
  input leaves the action enabled, naming what it needs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Ports
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Sessions
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Queue.Task
  alias Oneiroi.Sunna.Queue.Templates
  alias Oneiroi.Sunna.Queue.Triage
  alias Oneiroi.Sunna.Rules

  @step_actions ~w(take finish fail block skip reopen assign hand_off own_layer attach_pr ask approve changes declined waive unwaive withdraw_close)
  @question_actions ~w(answer route withdraw supersede)
  @task_actions ~w(new_activity wait stop_waiting labels priority mark mark_concern mark_proceed mark_revise mark_drop mark_refer mark_withdraw waive_all unwaive_all note reset reset_documents drop archive)

  # Refusals no state could lift: the move is of another kind of step.
  @never_kinds [
    :sunna_queue_review_decides,
    :sunna_queue_not_a_review,
    :sunna_queue_release_by_platform,
    :sunna_queue_finish_by_platform,
    :sunna_queue_promote_by_promotion,
    :sunna_queue_not_a_merge_review,
    :sunna_queue_merge_pass_refused
  ]
  @never_sites [
    :sunna_checkin_schedule_only,
    :sunna_queue_hand_off_not_claude_code,
    :sunna_work_runs_back_not_a_resident
  ]

  @doc "The actions a step's list may hold, in the order it gives them."
  @spec step_actions() :: [String.t()]
  def step_actions, do: @step_actions ++ ["runs_back"]

  @doc "The actions a question's list may hold."
  @spec question_actions() :: [String.t()]
  def question_actions, do: @question_actions

  @doc "The actions the task's own list may hold."
  @spec task_actions() :: [String.t()]
  def task_actions, do: @task_actions

  # ---- the gate before the task's own check ----

  @doc """
  The gate a task's command passes before the task decides it, the
  command's and the read's alike: \`:checkin_retry\` or \`:checkin_manual\`
  for a scheduled step's own path (a task a schedule opened, or a step
  whose run the scheduled steps keep, sunna/checkins#5, #8), \`:queue\` for the task's own
  check, or the refusal: a session's step reopened while its resident's
  delegated sessions are off (agathos-daimon#75, sunna#267), or a step
  blocked out of runs reopened by anything but the give-back
  (sunna/work#7, \`given_back: true\`). \`page:\` the task as read, when
  the caller holds it.
  """
  @spec route(String.t(), Actor.t(), struct(), keyword()) ::
          :queue | :checkin_retry | :checkin_manual | {:error, Error.t()}
  def route(h, actor, command, opts \\ [])

  def route(h, actor, %type{} = c, opts)
      when type in [C.ReopenActivity, C.BlockActivity, C.DropTask, C.SkipActivity] do
    page = Keyword.get_lazy(opts, :page, fn -> Reads.task(h, c.task) end)

    cond do
      # A task a schedule opened, or a step whose run the scheduled steps
      # keep in any task (sunna/checkins#5, #8): a reopen is its retry,
      # past the out-of-runs gate first; a skip, block or drop its manual
      # move.
      scheduled?(page, c) and type == C.ReopenActivity ->
        with :queue <- spent(page, c, actor, opts), do: :checkin_retry

      scheduled?(page, c) ->
        :checkin_manual

      type == C.ReopenActivity ->
        reopen_route(page, c, actor, opts)

      true ->
        :queue
    end
  end

  # A move to its own layer reopens the step it moves (sunna#131), so it
  # passes the same gate a reopen does (sunna/work#7).
  def route(h, actor, %C.MoveToOwnLayer{} = c, opts),
    do: spent(Keyword.get_lazy(opts, :page, fn -> Reads.task(h, c.task) end), c, actor, opts)

  def route(_h, _actor, _command, _opts), do: :queue

  # A session's step is never reopened while its resident's delegated
  # sessions are off (agathos-daimon#75, sunna#267).
  defp reopen_route(%{task: %{session: %{}, owner: "resident:" <> id}} = page, c, actor, opts) do
    if Sessions.on?(id),
      do: spent(page, c, actor, opts),
      else:
        {:error,
         Error.new(:sunna_session_switched_off, :sunna_session_reopen_switched_off,
           named: Sessions.switched_off_words()
         )}
  end

  defp reopen_route(page, c, actor, opts), do: spent(page, c, actor, opts)

  defp scheduled?(%{task: task} = page, c),
    do: is_map(Map.get(task, :checkin)) or own_run?(page, Map.get(c, :act))

  defp scheduled?(_page, _c), do: false

  defp own_run?(page, act) when is_binary(act) do
    case Enum.find(List.flatten(page.layers), &(&1.act_id == act)) do
      nil -> false
      a -> Ports.impl!(:scheduled_steps).runs_step?(a)
    end
  end

  defp own_run?(_page, _act), do: false

  # The refusals of this gate, which no state of the task's own lifts.
  @spent_sites [
    :sunna_queue_reopen_out_of_runs,
    :sunna_queue_own_layer_out_of_runs
  ]

  # A step blocked for running out of runs reopens only by the
  # give-back's own reopen (sunna/work#7), from anyone, a witness
  # included, by a reopen or a move to its own layer alike. A skip, a
  # return to waiting and a changed outcome start its count over as
  # before, left as they are (198.8/q3).
  defp spent(page, c, _actor, opts) do
    a = page && Enum.find(List.flatten(page.layers), &(&1.act_id == c.act))

    cond do
      opts[:given_back] == true ->
        :queue

      match?(%{status: "blocked"}, a) and Rules.out_of_runs?(a.reason) ->
        {:error, spent_refusal(c, ran_out_words(c.act))}

      true ->
        :queue
    end
  end

  defp ran_out_words(act),
    do: "#{act} ran out of runs: a witness gives the runs back on its task, and that reopens it."

  defp spent_refusal(%C.MoveToOwnLayer{}, named),
    do:
      Error.new(:sunna_queue_runs_not_given_back, :sunna_queue_own_layer_out_of_runs,
        named: named,
        whole: true
      )

  defp spent_refusal(_reopen, named),
    do:
      Error.new(:sunna_queue_runs_not_given_back, :sunna_queue_reopen_out_of_runs,
        named: named,
        whole: true
      )

  # ---- the check, nothing written ----

  @doc """
  The command's check with nothing written: the gate, then the task
  deciding it on its state as it stands (\`state:\` the state, when the
  caller holds it). \`{:ok, events}\` the events it would write, or the
  refusal the command would give.
  """
  @spec check(String.t(), Actor.t(), struct(), keyword()) ::
          {:ok, [struct()]} | {:error, Error.t()}
  def check(h, actor, c, opts \\ []) do
    case route(h, actor, c, opts) do
      {:error, _} = refused ->
        refused

      :checkin_retry ->
        case Ports.impl!(:scheduled_steps).retry_check(h, c.task, c.act, c.note, actor) do
          :ok -> {:ok, []}
          :line -> decide(state(h, c.task, opts), c)
          refused -> refused
        end

      :checkin_manual ->
        with :ok <- Ports.impl!(:scheduled_steps).manual_check(h, c),
             do: decide(state(h, c.task, opts), c)

      :queue ->
        decide(state(h, c.task, opts), c)
    end
  end

  defp state(h, n, opts),
    do:
      Keyword.get_lazy(opts, :state, fn ->
        Commanded.aggregate_state(Oneiroi.Commanded, Task, "task-#{h}-#{n}")
      end)

  # The task's own decision, as its aggregate makes it for the dispatch.
  defp decide(state, c) do
    case Task.execute(state, c) do
      {:error, %{} = e} -> {:error, e}
      {:error, other} -> {:error, unreadable(other)}
      ok when ok in [nil, :ok] -> {:ok, []}
      events -> {:ok, List.wrap(events)}
    end
  end

  defp unreadable(other),
    do: Error.caught(:sunna_queue_invalid, :sunna_queue_check_unreadable, other)

  @doc """
  A refusal in the words a press shows (sunna#121, #131): what it names
  first, then what it means. A named part its check gives as the whole
  reason (`whole: true`) is said alone, never followed by its kind's
  general rule (sunna/queue#45). The list's reasons and a refused move's
  answer both say it so.
  """
  @spec words(Error.t()) :: String.t()
  def words(%{details: details, meaning: meaning}) when is_list(details) do
    case Keyword.get(details, :named) do
      named when is_binary(named) -> if whole?(details), do: named, else: "#{named}: #{meaning}"
      _none -> meaning
    end
  end

  def words(%{meaning: meaning}), do: meaning

  @doc "Whether a refusal's check gave its named part as the whole reason (sunna/queue#45)."
  @spec whole?(keyword()) :: boolean()
  def whole?(details) when is_list(details), do: Keyword.get(details, :whole) == true

  # ---- members by name ----

  @member_id ~r/(^|[^(\w:-])(resident|witness|coder|claude-code):([0-9a-fA-F-]{36})\b/

  @doc """
  A refusal as a reader is told it: each member a refusal's words name
  by her assignee id (`resident:<id>`, `witness:<id>`, her coder's
  `coder:<id>`) said by her name instead, so the list's reasons, a
  refused press and the queue tool all say one thing. An id no member
  of the household holds, and one already beside its name in brackets,
  stays as written. Anything but a refusal passes through.
  """
  @spec named(String.t(), term()) :: term()
  def named(h, {:error, %{details: details} = e}) when is_list(details),
    do: {:error, name_error(names(h), e)}

  def named(_h, result), do: result

  @doc "Each member's name by her assignee id, for `said/2`."
  @spec names(String.t()) :: %{String.t() => String.t()}
  def names(h), do: Map.new(Reads.members(h), &{&1.assignee, &1.name})

  @doc "The text with each member's id said by her name (`named/2`)."
  @spec said(String.t(), %{String.t() => String.t()}) :: String.t()
  def said(text, names) when is_binary(text) do
    Regex.replace(@member_id, text, fn whole, before, kind, id ->
      case name_of(kind, id, names) do
        nil -> whole
        name -> before <> name
      end
    end)
  end

  def said(text, _names), do: text

  defp name_of(kind, id, names) when kind in ["coder", "claude-code"] do
    case names["resident:" <> id] do
      nil -> nil
      hers -> "#{hers}'s coder"
    end
  end

  defp name_of(kind, id, names), do: names["#{kind}:#{id}"]

  defp name_error(names, %{details: details} = e) when is_list(details) do
    case Keyword.get(details, :named) do
      named when is_binary(named) ->
        %{e | details: Keyword.put(details, :named, said(named, names))}

      _none ->
        e
    end
  end

  defp name_error(_names, e), do: e

  # ---- the list ----

  @doc """
  The caller's actions on a task (sunna/queue#22), for the task's read:
  \`task\`, the task's own; \`steps\`, each step's by its id; \`questions\`,
  each question's by its citation. Each action is \`%{action, enabled,
  reasons, needs, returns, ends_listen}\` (\`on\` for stop waiting). nil
  for a caller who is no member, or a task the queue cannot read.
  """
  @spec list(String.t(), map() | pos_integer(), Actor.t()) :: map() | nil
  def list(h, n, actor) when is_integer(n), do: list(h, Reads.task(h, n), actor)

  def list(h, %{task: task} = page, %Actor{} = actor) do
    if Space.member?(h, actor) do
      state = Commanded.aggregate_state(Oneiroi.Commanded, Task, "task-#{h}-#{task.number}")
      ctx = context(h, page, actor, state)

      %{
        task: task_list(ctx),
        steps: Map.new(steps(page), &{&1.act_id, step_list(ctx, &1)}),
        questions: Map.new(page.questions || [], &{&1.citation, question_list(ctx, &1)})
      }
    end
  end

  def list(_h, _page, _actor), do: nil

  @doc """
  One step's actions, as `list/3` gives them under `steps`, for a read
  that wants that step alone (the review read, sunna/queue#3); nil as
  `list/3` is nil.
  """
  @spec step(String.t(), map(), Actor.t(), String.t()) :: [map()] | nil
  def step(h, %{task: task} = page, %Actor{} = actor, act) do
    with true <- Space.member?(h, actor),
         %{} = a <- Enum.find(steps(page), &(&1.act_id == act)) do
      state = Commanded.aggregate_state(Oneiroi.Commanded, Task, "task-#{h}-#{task.number}")
      step_list(context(h, page, actor, state), a)
    else
      _none -> nil
    end
  end

  defp steps(page), do: List.flatten(page.layers)

  defp context(h, page, actor, state) do
    members = Reads.members(h)

    %{
      names: Map.new(members, &{&1.assignee, &1.name}),
      h: h,
      page: page,
      actor: actor,
      state: state,
      me: Rules.assignee_of_actor(actor),
      witness: actor.kind == :witness,
      owner: page.task.owner,
      members: Enum.map(members, & &1.assignee),
      first_witness: Enum.find_value(members, &(to_string(&1.kind) == "witness" && &1.assignee)),
      builders: Reads.builders(h),
      holders: for(a <- steps(page), is_binary(a.assignee), uniq: true, do: a.assignee)
    }
  end

  # ---- one action ----

  # The action's entry: decided on the state, its reasons gathered, or
  # nil when the caller could never take it there and the check refuses.
  defp entry(ctx, name, command, present?, opts \\ []) do
    result = run(ctx, command)

    cond do
      match?({:ok, _}, result) ->
        enabled(name, command, result, opts)

      input_only?(result, opts[:input]) ->
        enabled(name, command, {:ok, []}, opts)

      not present? or never?(result) or not_here?(ctx, command) ->
        nil

      true ->
        disabled(ctx, name, command, result, opts)
    end
  end

  defp run(ctx, command), do: check(ctx.h, ctx.actor, command, page: ctx.page, state: ctx.state)

  defp enabled(name, command, {:ok, events}, opts),
    do: %{
      action: name,
      enabled: true,
      reasons: [],
      needs: opts[:needs] || [],
      returns: returns(events),
      ends_listen: ends_listen?(events, command),
      on: opts[:on]
    }

  defp disabled(ctx, name, command, {:error, e}, opts) do
    %{
      action: name,
      enabled: false,
      reasons: reasons(ctx, command, e),
      needs: opts[:needs] || [],
      returns: [],
      ends_listen: false,
      on: opts[:on]
    }
  end

  # Every reason that holds, the mark first, then an open question, then
  # the state: the refusal, and the same command decided again with the
  # mark, the questions, or both set aside.
  defp reasons(ctx, command, e) do
    variants =
      if Map.get(e, :site) in @spent_sites,
        do: [],
        else:
          for(
            s <- [unasked(ctx.state), unmarked(ctx.state), unmarked(unasked(ctx.state))],
            {:error, other} <- [check(ctx.h, ctx.actor, command, page: ctx.page, state: s)],
            do: other
          )

    [e | variants]
    |> Enum.map(&name_error(ctx.names, &1))
    |> Enum.uniq_by(&words/1)
    |> Enum.sort_by(&order/1)
    |> Enum.map(&%{kind: to_string(&1.kind), site: to_string(&1.site), words: words(&1)})
  end

  defp order(%{site: :sunna_questionable}), do: 0
  defp order(%{kind: :sunna_queue_question_open}), do: 1
  defp order(_e), do: 2

  defp unmarked(%{tasks: tasks} = s),
    do: %{s | tasks: Map.new(tasks, fn {n, t} -> {n, Map.put(t, :mark, nil)} end)}

  defp unmarked(s), do: s

  defp unasked(%{questions: qs} = s) when is_map(qs),
    do: %{s | questions: Map.new(qs, fn {k, q} -> {k, %{q | status: "answered"}} end)}

  defp unasked(s), do: s

  defp never?({:error, %{kind: kind, site: site}}),
    do: kind in @never_kinds or site in @never_sites

  defp never?(_), do: false

  # A move that does not fit where the step or task stands, the holds
  # (the mark, an open question) set aside: it is left out, never shown
  # disabled, since no one's act on this task would let it through here.
  @not_here_sites [
    :sunna_queue_task_absent,
    :sunna_queue_task_complete,
    :sunna_queue_task_dropped,
    :sunna_queue_activity_not_live,
    :sunna_queue_activity_finished,
    :sunna_queue_activity_not_ready,
    :sunna_queue_block_not_live,
    :sunna_queue_own_layer_alone,
    :sunna_queue_own_layer_done,
    :sunna_queue_reopen_not_stuck,
    :sunna_queue_unwaive_not_waived,
    :sunna_queue_unwaive_none,
    :sunna_queue_waive_decided,
    :sunna_queue_waive_all_none,
    :sunna_queue_reset_no_template,
    :sunna_queue_attach_pr_not_yours,
    :sunna_queue_edit_not_yours,
    :sunna_queue_assign_builder,
    :sunna_triage_not_held,
    :sunna_work_runs_back_none
  ]

  # The give-back is an act on this task too: what only the out-of-runs
  # gate refuses is shown disabled, never left out.
  defp not_here?(ctx, command) do
    free = unmarked(unasked(ctx.state))

    case check(ctx.h, ctx.actor, command, page: ctx.page, state: free, given_back: true) do
      {:error, %{site: site}} -> site in @not_here_sites
      _result -> false
    end
  end

  # A refusal of only the input the caller gives: the action stands, and
  # names what it needs.
  defp input_only?({:error, %{} = e}, f) when is_function(f, 1), do: f.(e)
  defp input_only?(_result, _f), do: false

  defp returns(events) do
    for %E.ActivitiesReturned{acts: acts} <- events, a <- List.wrap(acts), uniq: true, do: a
  end

  defp ends_listen?(events, _command),
    do: Enum.any?(events, &match?(%E.ListenEnded{}, &1))

  # ---- a step's actions ----

  defp step_list(ctx, a) do
    (Enum.map(@step_actions, &step_action(ctx, a, &1)) ++ [runs_back(ctx, a)])
    |> Enum.reject(&is_nil/1)
  end

  defp step_action(ctx, a, "take" = name) do
    c = base(ctx, a)
    entry(ctx, name, struct(C.TakeActivity, c), worker?(ctx, a))
  end

  defp step_action(ctx, a, "finish" = name) do
    c = base(ctx, a)

    entry(
      ctx,
      name,
      struct(C.FinishActivity, Map.put(c, :pin, gated_pin(ctx, a))),
      worker?(ctx, a),
      needs: ["note"]
    )
  end

  defp step_action(ctx, a, "fail" = name) do
    c = base(ctx, a)

    entry(ctx, name, struct(C.FailActivity, Map.put(c, :what, "check")), worker?(ctx, a),
      needs: ["reason"]
    )
  end

  defp step_action(ctx, a, "block" = name) do
    c = base(ctx, a)

    entry(
      ctx,
      name,
      struct(C.BlockActivity, Map.put(c, :reason, "check")),
      worker?(ctx, a),
      needs: ["reason"]
    )
  end

  defp step_action(ctx, a, "skip" = name) do
    c = base(ctx, a)

    entry(ctx, name, struct(C.SkipActivity, Map.put(c, :note, "check")), skipper?(ctx, a),
      needs: ["note"]
    )
  end

  defp step_action(ctx, a, "reopen" = name) do
    c = base(ctx, a)

    entry(ctx, name, struct(C.ReopenActivity, Map.put(c, :note, "check")), reopener?(ctx, a),
      needs: ["note"]
    )
  end

  defp step_action(ctx, a, "assign" = name) do
    c = base(ctx, a)

    command =
      struct(
        C.AssignActivity,
        Map.merge(c, %{assignee: other_holder(ctx, a), builders: ctx.builders})
      )

    entry(ctx, name, command, ctx.witness or ctx.me in [ctx.owner, a.assignee],
      needs: ["assignee"]
    )
  end

  defp step_action(ctx, a, "hand_off" = name) do
    c = base(ctx, a)

    entry(
      ctx,
      name,
      struct(C.HandOffActivity, Map.put(c, :note, "check")),
      ctx.witness or (is_binary(ctx.me) and ctx.me == Rules.assignee_coder_of(a.assignee)),
      needs: ["note"]
    )
  end

  defp step_action(ctx, a, "own_layer" = name) do
    c = base(ctx, a)

    entry(ctx, name, struct(C.MoveToOwnLayer, Map.put(c, :note, "check")), editor?(ctx),
      needs: ["note"]
    )
  end

  defp step_action(ctx, a, "attach_pr" = name) do
    c = base(ctx, a)

    entry(
      ctx,
      name,
      struct(C.AttachPr, Map.put(c, :artifact, pr_given(a))),
      pr_attacher?(ctx, a),
      needs: ["artifact"]
    )
  end

  defp step_action(ctx, a, "withdraw_close" = name) do
    c = base(ctx, a)

    entry(
      ctx,
      name,
      struct(C.WithdrawHeldClose, Map.put(c, :note, "check")),
      ctx.witness or ctx.me in [a.assignee, ctx.owner] or
        (is_binary(ctx.me) and ctx.me == Rules.assignee_coder_of(a.assignee)),
      needs: ["note"]
    )
  end

  defp step_action(ctx, a, "unwaive" = name) do
    c = base(ctx, a)
    entry(ctx, name, struct(C.WithdrawWaiver, Map.put(c, :note, "check")), reviewer?(ctx, a))
  end

  defp step_action(ctx, a, "ask" = name) do
    c = base(ctx, a)

    command =
      struct(
        C.AddQuestion,
        Map.merge(c, %{
          asks: a.act_id,
          answerer: answerer(ctx),
          decision: "check",
          lean: "check",
          members: ctx.members
        })
      )

    entry(
      ctx,
      name,
      command,
      ctx.witness or ctx.me in [a.assignee, ctx.owner] or
        (is_binary(ctx.me) and ctx.me == Rules.assignee_coder_of(a.assignee)),
      needs: ["answerer", "decision", "lean"]
    )
  end

  defp step_action(ctx, a, decision) when decision in ~w(approve changes declined waive) do
    c = base(ctx, a)

    entry(ctx, decision, decide_command(ctx, a, c, decision), reviewer?(ctx, a),
      needs: decision_needs(decision)
    )
  end

  defp base(ctx, a),
    do: %{actor: ctx.actor, at: Clock.now(), id: ctx.h, task: ctx.page.task.number, act: a.act_id}

  defp decide_command(ctx, a, c, decision) do
    outcome = %{"approve" => "approved", "waive" => "waived"}[decision] || decision

    command = fn return_to ->
      struct(
        C.DecideReview,
        Map.merge(c, %{
          outcome: outcome,
          pin: pin_of(a.artifact) || "check",
          return_to: return_to,
          withhold: false,
          waive_rest: false,
          note: "check"
        })
      )
    end

    if outcome in ~w(changes declined),
      do: returned(ctx, a, command),
      else: command.(nil)
  end

  # A refusal goes where the screen names first (sunna/queue#32): the
  # throwback when a return there is taken, else the nearest earlier step
  # taken that is no review, else the nearest taken; with none taken, the
  # first of them, so the refusal says why.
  defp returned(ctx, a, command) do
    targets = return_targets(ctx, a)

    Enum.find_value(targets, fn t ->
      c = command.(t)
      match?({:ok, _}, run(ctx, c)) && c
    end) || command.(List.first(targets))
  end

  defp decision_needs("waive"), do: []
  defp decision_needs("approve"), do: ["note"]
  defp decision_needs(_refusal), do: ["note", "return_to"]

  defp return_targets(ctx, a) do
    {plain, reviews} =
      steps(ctx.page)
      |> Enum.filter(&(&1.layer < a.layer))
      |> Enum.reverse()
      |> Enum.split_with(&(&1.type != "review"))

    Enum.uniq(List.wrap(a.throwback) ++ Enum.map(plain ++ reviews, & &1.act_id))
  end

  defp pin_of(artifact) when is_binary(artifact) do
    case String.split(artifact, "@", parts: 2) do
      [_doc, pin] when pin != "" -> pin
      _unpinned -> nil
    end
  end

  defp pin_of(_artifact), do: nil

  # A gated step is finished on its review's approved pin, the input the
  # press gives.
  defp gated_pin(ctx, a) do
    Enum.find_value(steps(ctx.page), fn x ->
      x.type == "review" and x.layer == a.layer - 1 and x.artifact == a.artifact and
        x.approved_pin
    end)
  end

  # Whom a question asks, the input the press gives: a witness, else
  # another member.
  defp answerer(ctx),
    do:
      Enum.find(ctx.members, &(&1 != ctx.me and String.starts_with?(&1, "witness:"))) ||
        Enum.find(ctx.members, &(&1 != ctx.me))

  defp pr_given(a) do
    if is_binary(a.artifact) and Rules.pr_citation?(a.artifact),
      do: a.artifact,
      else: "github/owner/repo:pr/1"
  end

  # Someone other than its holder, for an assign: the first member, or
  # unknown.
  defp other_holder(ctx, %{type: "implement"} = a) do
    Enum.find_value(ctx.builders, fn id ->
      coder = "coder:#{id}"
      coder != a.assignee && coder
    end) || "unknown"
  end

  defp other_holder(ctx, a) do
    Enum.find(ctx.members, &(&1 != a.assignee)) ||
      if(a.assignee == "unknown", do: ctx.me, else: "unknown")
  end

  # ---- who could ever (a presence, never a permission) ----

  defp worker?(ctx, a) do
    ctx.witness or
      (is_binary(ctx.me) and
         (ctx.me in [a.assignee, ctx.owner] or Rules.assignee_unknown?(a.assignee) or
            ctx.me == Rules.assignee_coder_of(a.assignee)))
  end

  defp checkin?(ctx), do: is_map(Map.get(ctx.page.task, :checkin))

  defp skipper?(ctx, a),
    do: editor?(ctx) or (a.optional == true and is_binary(ctx.me) and ctx.me == a.assignee)

  # A scheduled step takes the ordinary moves (sunna/checkins#9); its
  # retry's own check says who may make it.
  defp reopener?(ctx, a), do: worker?(ctx, a) or editor?(ctx)

  defp editor?(ctx), do: ctx.witness or (is_binary(ctx.me) and ctx.me == ctx.owner)

  defp reviewer?(_ctx, %{type: type}) when type != "review", do: false
  defp reviewer?(ctx, a), do: is_binary(ctx.me) and ctx.me == a.assignee

  defp pr_attacher?(ctx, a),
    do:
      a.type == "review" and a.action == "merge" and
        (editor?(ctx) or (is_binary(ctx.me) and ctx.me in ctx.holders))

  # ---- the give-back (sunna/work#7, #8) ----

  defp runs_back(ctx, a) do
    resident? = match?("resident:" <> _, a.assignee || "")

    if ctx.witness and resident? do
      case Ports.impl!(:work_check).runs_back_check(
             ctx.h,
             ctx.page.task.number,
             a.act_id,
             ctx.actor
           ) do
        :ok ->
          %{
            action: "runs_back",
            enabled: true,
            reasons: [],
            needs: ["note"],
            returns: [],
            ends_listen: false,
            on: nil
          }

        {:error, %{site: site}} when site in @not_here_sites ->
          nil

        {:error, e} ->
          %{
            action: "runs_back",
            enabled: false,
            reasons: [%{kind: to_string(e.kind), site: to_string(e.site), words: words(e)}],
            needs: ["note"],
            returns: [],
            ends_listen: false,
            on: nil
          }
      end
    end
  end

  # ---- a question's actions ----

  defp question_list(ctx, q) do
    base = %{actor: ctx.actor, at: Clock.now(), id: ctx.h, task: ctx.page.task.number}

    closer? =
      editor?(ctx) or
        (is_binary(ctx.me) and (ctx.me == q.asker or ctx.me == Rules.assignee_coder_of(q.asker)))

    [
      entry(
        ctx,
        "answer",
        struct(C.AnswerQuestion, Map.merge(base, %{question: q.citation, answer: "check"})),
        ctx.me == q.answerer,
        needs: ["answer"]
      ),
      entry(
        ctx,
        "route",
        struct(
          C.RouteQuestion,
          Map.merge(base, %{
            act: q.citation,
            assignee: ctx.first_witness,
            note: "check",
            members: ctx.members
          })
        ),
        ctx.me == q.answerer and match?("resident:" <> _, q.answerer || ""),
        needs: ["note"]
      ),
      entry(
        ctx,
        "withdraw",
        struct(C.WithdrawQuestion, Map.merge(base, %{question: q.citation, note: "check"})),
        closer?,
        needs: ["note"]
      ),
      entry(
        ctx,
        "supersede",
        struct(
          C.AddQuestion,
          Map.merge(base, %{
            asks: q.asks,
            answerer: q.answerer,
            decision: "check",
            lean: "check",
            supersedes: q.citation,
            members: ctx.members
          })
        ),
        closer?,
        needs: ["decision", "lean", "answerer"]
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  # ---- the task's own actions ----

  defp holds_review?(ctx, page),
    do:
      Enum.any?(
        steps(page),
        &(&1.type == "review" and is_binary(ctx.me) and &1.assignee == ctx.me)
      )

  defp stop_waits(ctx, base, page) do
    for w <- page.waits_on || [] do
      entry(
        ctx,
        "stop_waiting",
        struct(
          C.ClearTaskWait,
          Map.merge(base, %{on: w.number, how: "removed", heads: %{}, note: "check"})
        ),
        editor?(ctx),
        needs: ["note"],
        on: w.number
      )
    end
  end

  defp task_list(ctx) do
    base = %{actor: ctx.actor, at: Clock.now(), id: ctx.h, task: ctx.page.task.number}
    page = ctx.page
    mark = Map.get(page.task, :mark)

    reviewer? = holds_review?(ctx, page)
    waits = stop_waits(ctx, base, page)

    ([
       entry(
         ctx,
         "new_activity",
         struct(
           C.EditLayers,
           Map.merge(base, %{layers: same_layers(page), note: "check", builders: ctx.builders})
         ),
         editor?(ctx) and not checkin?(ctx),
         needs: ["note"]
       ),
       entry(
         ctx,
         "wait",
         struct(
           C.SetTaskWait,
           Map.merge(base, %{on: nil, reason: "check", waits: %{}, spin_off: false})
         ),
         editor?(ctx) and not checkin?(ctx),
         needs: ["task", "reason"],
         input: &(&1.kind == :sunna_queue_wait_refused)
       )
     ] ++
       waits ++
       [
         labels(ctx, page),
         priority(ctx, page),
         mark_entry(
           ctx,
           "mark",
           %{"task" => page.task.number, "question" => "check"},
           not checkin?(ctx),
           ["question", "answerer"]
         ),
         mark_entry(
           ctx,
           "mark_concern",
           %{"task" => page.task.number, "concern" => "check"},
           is_map(mark),
           ["concern"]
         ),
         mark_entry(
           ctx,
           "mark_proceed",
           %{"task" => page.task.number, "answer" => "proceed", "note" => "check"},
           answerer?(ctx, mark),
           ["note"]
         ),
         mark_entry(
           ctx,
           "mark_revise",
           %{
             "task" => page.task.number,
             "answer" => "proceed_revised",
             "outcome" => page.task.outcome,
             "class" => "clarification",
             "note" => "check"
           },
           answerer?(ctx, mark),
           ["outcome", "class", "note"]
         ),
         mark_entry(
           ctx,
           "mark_drop",
           %{"task" => page.task.number, "answer" => "drop", "note" => "check"},
           answerer?(ctx, mark),
           ["note"]
         ),
         mark_entry(
           ctx,
           "mark_refer",
           %{"task" => page.task.number, "recommendation" => "drop", "note" => "check"},
           answerer?(ctx, mark),
           ["recommendation", "note"]
         ),
         mark_entry(
           ctx,
           "mark_withdraw",
           %{"task" => page.task.number, "reason" => "check"},
           is_map(mark) and ctx.me == mark_field(mark, :marker),
           ["reason"]
         ),
         entry(ctx, "waive_all", struct(C.StandWaiver, Map.put(base, :note, "check")), reviewer?),
         entry(
           ctx,
           "unwaive_all",
           struct(C.WithdrawWaiver, Map.merge(base, %{act: nil, note: "check"})),
           reviewer?
         ),
         entry(ctx, "note", struct(C.NoteTask, Map.put(base, :note, "check")), editor?(ctx),
           needs: ["note"]
         ),
         reset(ctx, base),
         entry(
           ctx,
           "reset_documents",
           reset_command(ctx, base, "documents"),
           ctx.witness and not checkin?(ctx)
         ),
         entry(ctx, "drop", struct(C.DropTask, Map.put(base, :note, "check")), editor?(ctx),
           needs: ["note"]
         ),
         entry(
           ctx,
           "archive",
           struct(C.ArchiveTask, Map.put(base, :note, "check")),
           editor?(ctx) and not checkin?(ctx),
           needs: ["note"]
         )
       ])
    |> Enum.reject(&is_nil/1)
  end

  defp same_layers(page),
    do: Enum.map(page.layers, fn l -> Enum.map(l, &%{"id" => &1.act_id}) end)

  defp answerer?(ctx, mark),
    do: is_map(mark) and is_binary(ctx.me) and ctx.me == mark_field(mark, :answerer)

  defp mark_field(mark, key), do: Map.get(mark, key) || Map.get(mark, to_string(key))

  defp mark_entry(ctx, name, args, present?, needs) do
    action = if name in ~w(mark_proceed mark_revise mark_drop), do: "mark_answer", else: name
    page = ctx.page

    command = %C.ChangeMark{
      id: ctx.h,
      at: Clock.now(),
      task: page.task.number,
      actor: ctx.actor,
      action: action,
      args: args,
      members: ctx.members,
      witness: ctx.first_witness,
      previous: page.task.outcome,
      pins: [],
      merged: nil
    }

    entry(ctx, name, command, present?, needs: needs)
  end

  # Labels are the household's (sunna#229): decided by its aggregate on
  # its state, a change with no labels in it refused for want of them alone.
  defp labels(ctx, page),
    do:
      board(ctx, page, "labels", "task_labels", %{
        "task" => page.task.number,
        "add" => [],
        "remove" => []
      })

  # Priority is the household's too, set again at the level it has: a
  # change to nothing, refused only where no level could be set.
  defp priority(ctx, page) do
    if ctx.witness or ctx.actor.kind == :resident,
      do:
        board(ctx, page, "priority", "task_priority", %{
          "task" => page.task.number,
          "priority" => Map.get(page.task, :priority)
        })
  end

  defp board_extra(h, "task_priority", args), do: Triage.priority_context(h, args["task"])
  defp board_extra(h, action, args), do: Triage.extra(h, action, args)

  defp board(ctx, page, name, action, args) do
    if checkin?(ctx) do
      nil
    else
      household = Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{ctx.h}")
      board = Triage.context(ctx.h, [])

      command = %C.ChangeBoard{
        id: ctx.h,
        actor: ctx.actor,
        at: Clock.now(),
        data: args,
        action: action,
        revision: Ecto.UUID.generate(),
        expected_revision: State.get(ctx.h).backlog_revision,
        inputs: nil,
        owner: page.task.owner,
        holders: Enum.map(steps(page), & &1.assignee),
        witness: ctx.first_witness,
        context: Map.merge(board, board_extra(ctx.h, action, args))
      }

      board_entry(ctx, page, name, Household.execute(household, command))
    end
  end

  # A change refused for want of its own input alone stands, naming it; a
  # refusal of anything else shows to those the change is ever open to.
  defp board_entry(ctx, page, name, {:error, %{details: d} = e}) when is_list(d) do
    cond do
      Keyword.get(d, :check) in [:labels, :priority] -> board_on(name)
      ctx.witness or ctx.me in [page.task.owner | ctx.holders] -> board_off(name, e)
      true -> nil
    end
  end

  defp board_entry(_ctx, _page, name, _accepted), do: board_on(name)

  defp board_on(name),
    do: %{
      action: name,
      enabled: true,
      reasons: [],
      needs: [name],
      returns: [],
      ends_listen: false,
      on: nil
    }

  defp board_off(name, e),
    do: %{
      action: name,
      enabled: false,
      reasons: [%{kind: to_string(e.kind), site: to_string(e.site), words: words(e)}],
      needs: [name],
      returns: [],
      ends_listen: false,
      on: nil
    }

  defp reset(ctx, base) do
    if checkin?(ctx),
      do: nil,
      else: entry(ctx, "reset", reset_command(ctx, base, "template"), editor?(ctx), needs: [])
  end

  defp reset_command(ctx, base, kind) do
    {layers, version, documents} =
      case kind do
        "template" ->
          {l, v} = template(ctx)
          {l, v, []}

        "documents" ->
          docs =
            for d <-
                  Map.get(
                    Reads.documents(ctx.h, [ctx.page.task.number]),
                    ctx.page.task.number,
                    []
                  ),
                d.attached,
                do: %{citation: d.citation, role: d.role}

          {nil, nil, docs}
      end

    struct(
      C.ResetTask,
      Map.merge(base, %{
        kind: kind,
        template: nil,
        layers: layers,
        version: version,
        documents: documents,
        reason: nil,
        builders: ctx.builders,
        house: true
      })
    )
  end

  defp template(ctx) do
    with %{template: name, owner: owner} when is_binary(name) <- ctx.page.task,
         %{version: version} <- Reads.template(ctx.h, name),
         {:ok, layers} <- Templates.layers_for(ctx.h, %{template: name}, owner) do
      {layers, version}
    else
      _none -> {nil, nil}
    end
  end
end
