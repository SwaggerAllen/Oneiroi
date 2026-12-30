defmodule Oneiroi.Sunna.Queue.Service do
  @moduledoc """
  The house queue's commands (sunna#80): membership checked before any
  dispatch, each command built with its instant and dispatched once
  through `QueueRouter`, and an approval that lapsed on the way refused
  by name. Templates are resolved into a task's layers by
  `QueueTemplates`; the reads are `Reads`.

  Every call names the household; the caller is a member of it or is
  refused (`sunna_queue_not_a_member`).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Ports
  alias Oneiroi.Sunna.Queue.Actions, as: QueueActions
  alias Oneiroi.Sunna.Queue.BatchSort
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Moves, as: TaskMoves
  alias Oneiroi.Sunna.Queue.Plugins, as: QueuePlugins
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Restream
  alias Oneiroi.Sunna.Queue.Sessions
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  alias Oneiroi.Sunna.Queue.Templates, as: QueueTemplates
  alias Oneiroi.Sunna.Queue.Triage
  alias Oneiroi.Sunna.Queue.TriageDesk
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee

  # ---- membership ----

  defp member(_household_id, %Actor{kind: :platform}), do: :ok
  # Her work line's job (sunna#109), failing the activity a stop ended in
  # the household whose activity it was running.
  defp member(_household_id, %Actor{kind: :job, id: "sunna_work"}), do: :ok
  # The platform's merge watch (sunna#118), settling a review by what
  # GitHub says, and a release by what main contains (sunna#161).
  defp member(_household_id, %Actor{kind: :job, id: "brain_merge_watch"}), do: :ok
  # The platform's merge of a task's pull request into staging (sunna#182).
  defp member(_household_id, %Actor{kind: :job, id: "brain_auto_merge"}), do: :ok
  # The platform's merge pass (sunna#199), merging, returning and holding
  # a new-version task's pull request.
  defp member(_household_id, %Actor{kind: :job, id: "brain_merge_pass"}), do: :ok

  # The queue's workspace's membership (sunna#135): the household's for
  # the house, a succession workspace's roster for its own.
  defp member(household_id, %Actor{} = actor) do
    if is_binary(household_id) and Space.member?(household_id, actor),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_a_member, :sunna_queue_not_a_member)}
  end

  # A board change asks only the lines whose order it moved, read off
  # the backlog before and after it (sunna/backlog#14); the rest change
  # what may be offered without moving the order, and ask every line.
  @board_changes ~w(batch_make batch_edit batch_delete batch_open batch_close task_labels task_priority batch_place batch_unplace backlog_move)
  @every_line ~w(mark_answer mark_withdraw bulk restore task_reset)

  def action(h, action, args, actor, opts) do
    acts = acts(h, actor)
    before = if action in @board_changes, do: QueueActions.arrangement_read(h)

    result =
      QueueActions.run(
        h,
        action,
        args,
        actor,
        &mark(&1, &2, &3, &4, opts),
        Keyword.put(opts, :acts, acts)
      )

    cond do
      not match?({:ok, %{ok: true}}, result) ->
        :ok

      action in @board_changes ->
        check_moved(h, before, QueueActions.arrangement_read(h))

      action in @every_line ->
        for %{kind: "resident", id: id} <- Reads.members(h),
            do: Ports.impl!(:work_check).enqueue_check(id)

      true ->
        :ok
    end

    result
  end

  # The single acts the bulk call, restore and a resident's reset run
  # through, each as its own act runs it (sunna/queue#18 to #20).
  defp acts(h, actor) do
    %{
      # As a drop of its own does it, settlement, folds and filings
      # included (sunna/queue#37, #42), refusing a started task before any.
      drop: fn n, note -> drop(h, n, note, actor, unstarted: true) end,
      reset: fn n, onto, ctx, actor ->
        reset_template(h, n, nil, onto, actor, house: ctx.house)
      end,
      edited: fn n -> match?(%{task: %{forked: true}}, Reads.task(h, n)) end,
      version: fn name ->
        case Reads.template(h, name) do
          %{version: v} -> v
          _none -> nil
        end
      end,
      restore: fn command ->
        with :ok <- member(h, actor),
             :ok <- Restream.ensure(h),
             {:ok, events} <- TaskMoves.dispatch_move(command) do
          lifted_check(h, events)
          {:ok, events}
        end
      end
    }
  end

  @doc "See `Triage.priority_offer/4`."
  def priority_offer(h, n, actor, opts), do: Triage.priority_offer(h, n, actor, opts)

  @doc "See `Triage.restore_offer/3`."
  def restore_offer(h, n, actor), do: Triage.restore_offer(h, n, actor)

  defp mark(h, action, args, actor, opts) do
    members = Reads.members(h)
    witness = Enum.find_value(members, &(&1.kind == "witness" && &1.assignee))

    case Reads.task(h, args["task"]) do
      nil ->
        {:error,
         Error.new(:sunna_queue_no_such_task, :sunna_mark_unknown,
           named: "Unknown task #{args["task"]}"
         )}

      page ->
        pins = prior_pins(h, page, args, actor, opts[:head])

        command = %C.ChangeMark{
          id: h,
          at: Clock.now(),
          task: args["task"],
          actor: actor,
          action: action,
          args: args,
          members: Enum.map(members, & &1.assignee),
          witness: witness,
          previous: page.task.outcome,
          pins: pins,
          merged: merged(page)
        }

        filing = if args["answer"] == "drop", do: filing_page(h, args["task"])

        with :ok <- mark_not_folding(h, action, args),
             :ok <- mark_finish_folds(h, action, args),
             :ok <- moved(h, command) do
          TriageDesk.closed_in_triage(h, filing, actor, args["note"])
          mark_dropped(h, action, args)
          {:ok, %{ok: true}}
        end
    end
  end

  # A mark answered with drop on a filing mid-fold is refused (sunna/queue#9).
  defp mark_not_folding(h, "mark_answer", %{"answer" => "drop", "task" => task}),
    do: TriageDesk.not_folding(h, task)

  defp mark_not_folding(_h, _action, _args), do: :ok

  # A mark answered with drop closes its task as a drop does: a fold into
  # it stopped partway is finished first (sunna/queue#9), and its filings
  # in triage stay there, unattached (sunna/queue#7).
  defp mark_finish_folds(h, "mark_answer", %{"answer" => "drop", "task" => task}),
    do: TriageDesk.finish_folds_into(h, task)

  defp mark_finish_folds(_h, _action, _args), do: :ok

  defp mark_dropped(h, "mark_answer", %{"answer" => "drop", "task" => task}) do
    if match?(%{task: %{status: "dropped"}}, Reads.task(h, task)),
      do: TriageDesk.source_closed(h, task, "dropped"),
      else: :ok
  end

  defp mark_dropped(_h, _action, _args), do: :ok

  # Capture unapproved heads as well as earlier decisions. A review must
  # see a new revision even when the old head was never approved.
  defp prior_pins(h, page, %{"class" => "change"}, actor, head) do
    recorded = for line <- page.history, line.pin, do: line.pin
    me = Rules.assignee_of_actor(actor)

    if page.task.mark["answerer"] == me and (actor.kind == :witness or page.task.owner == me) do
      citations =
        for a <- List.flatten(page.layers), is_binary(a.artifact), uniq: true, do: a.artifact

      pins = Enum.flat_map(citations, &List.wrap(current_pin(h, &1, head)))
      Enum.uniq(pins ++ recorded)
    else
      []
    end
  end

  defp prior_pins(_, _, _, _, _), do: []

  defp current_pin(h, citation, head) do
    case String.split(citation, "@", parts: 2) do
      [_, pin] when pin != "" -> pin
      [_] when is_function(head, 2) -> head.(h, citation)
      _ -> nil
    end
  end

  defp merged(page) do
    acts = List.flatten(page.layers)

    Enum.find_value(page.history, fn line ->
      if line.what in [
           "merged",
           "merged by the platform",
           "merged while questionable",
           "released"
         ] do
        act = Enum.find(acts, &(&1.act_id == line.act_id))
        %{pr: (act && act.artifact) || line.note}
      end
    end)
  end

  # ---- commands ----

  @doc "Opens a project: slug, name, and its owner (the caller unless named)."
  def open_project(household_id, attrs, %Actor{} = actor) do
    dispatch(household_id, actor, %C.OpenProject{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      slug: attrs[:slug],
      name: attrs[:name],
      owner: attrs[:owner] || Household.me(actor)
    })
  end

  @doc "Closes a project, with a note."
  def close_project(household_id, slug, note, %Actor{} = actor),
    do:
      dispatch(household_id, actor, %C.CloseProject{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        slug: slug,
        note: note
      })

  @doc """
  Defines a template in the household's queue (§7): `name`, `title` and
  `layers`, or `from:` a starter's name to copy it, its title and layers
  overridable. A later definition of the same name replaces it.
  """
  def define_template(household_id, name, attrs, %Actor{} = actor) do
    base = if attrs[:from], do: QueueTemplates.starters()[attrs[:from]], else: %{}

    if attrs[:from] && is_nil(base) do
      {:error, Error.new(:sunna_queue_no_such_template, :sunna_queue_define_no_starter)}
    else
      dispatch(household_id, actor, %C.DefineTemplate{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        name: name,
        title: attrs[:title] || base[:title],
        layers: QueueTemplates.holders(attrs[:layers] || base[:layers], attrs[:roles]),
        builders: Reads.builders(household_id)
      })
    end
  end

  @doc """
  Opens a task, returning its number. `attrs`:

  - `project`, `slug`, `title`, `outcome`; `owner` (the caller unless named);
  - `template`: a template's name in this household, or `layers` given
    whole (a template modified, or none);
  - `roles`: overrides, role → assignee; `slots`: artifact slot → citation;
  - `start_layer` (1-based, as the screens count) and `links`, for work
    moved in part-way (§6.2): every earlier layer imported done;
  - `source`: `%{task, act}`, the task and activity an adjacent discovery
    was found in (sunna#156); it moves nothing there.
  """
  def open_task(household_id, attrs, %Actor{} = actor) do
    owner = attrs[:owner] || Household.me(actor)

    with :ok <- member(household_id, actor),
         :ok <- Restream.ensure(household_id),
         {:ok, source} <- source(household_id, attrs[:source]),
         {:ok, layers} <- QueueTemplates.layers_for(household_id, attrs, owner),
         {:ok, drops} <- template_gates(household_id, attrs, layers),
         {:ok, timing} <- opening_timing(attrs[:timing]),
         {:ok, opened_by} <- opened_by(attrs[:opened_by], actor),
         :ok <- given_settings_ok(household_id, attrs, layers, opened_by, actor) do
      # Every task an agent files opens in triage (sunna/queue#6), its
      # filing recorded with its opening.
      filing = TriageDesk.filing(household_id, attrs, actor, source)

      command = %C.OpenTask{
        filing: filing,
        actor: actor,
        at: Clock.now(),
        id: household_id,
        project: attrs[:project],
        slug: attrs[:slug],
        title: attrs[:title],
        outcome: attrs[:outcome],
        owner: owner,
        index: nil,
        template: attrs[:template],
        layers: stamp_surface_layers(layers, actor),
        start_layer: start(attrs[:start_layer], layers),
        links: List.wrap(attrs[:links]),
        builders: Reads.builders(household_id),
        source: source,
        template_version: template_version(household_id, attrs),
        drops: drops,
        timing: timing,
        opened_by: opened_by
      }

      # Numbered by the household, then opened on its own stream
      # (sunna#124): the household checked it as the task will, so a
      # number is given only to a task that opens.
      TaskMoves.locked(household_id, fn -> filed_and_open(command, filing, actor) end)
    end
  end

  # Its hold and its spin-off wait land with it (sunna/queue#7, #11).
  defp filed_and_open(command, filing, actor) do
    with {:ok, n} <- number_and_open(command),
         :ok <- TriageDesk.after_open(command.id, n, filing, actor),
         do: {:ok, n}
  end

  defp number_and_open(command) do
    with {:ok, events} <- Commands.queue_dispatch(command),
         n when is_integer(n) <-
           Enum.find_value(events, &(match?(%E.TaskNumbered{}, &1) && &1.number)),
         {:ok, _opened} <- TaskMoves.dispatch_move(%{command | task: n}) do
      {:ok, n}
    end
  end

  # A template's drops, carried with its layers (sunna/queue#30); layers
  # given whole beside a template keep its reviews, or the opening is
  # refused, naming the gate act (sunna/queue#29).
  defp template_gates(household_id, %{template: name} = attrs, layers) when is_binary(name) do
    case Reads.template(household_id, name) do
      nil ->
        {:ok, []}

      t ->
        changed =
          is_list(attrs[:layers]) &&
            Rules.gates_given_review_change(t.layers["layers"], layers, attrs[:slots])

        if changed,
          do:
            {:error,
             Error.new(:sunna_queue_gate_act_required, :sunna_queue_open_gates,
               named:
                 Rules.gates_gate_act_words(
                   "the layers given change the reviews of the template #{name}: #{changed}"
                 )
             )},
          else: {:ok, t.layers["drops"] || []}
    end
  end

  defp template_gates(_household_id, _attrs, _layers), do: {:ok, []}

  # The settings the opener gives, or the schedule (sunna/queue#36): each
  # one its step's plugin lets that giver set, a witness's only from a
  # witness. A template's own were checked as it was defined.
  defp given_settings_ok(household_id, attrs, layers, opened_by, actor) do
    source = if is_map(opened_by), do: :schedule, else: :opener
    witness? = actor.kind == :witness

    specs =
      case {attrs[:layers], attrs[:template] && Reads.template(household_id, attrs[:template])} do
        {given, _} when is_list(given) -> List.flatten(layers)
        {nil, %{layers: %{"layers" => t}}} -> given_steps(t, attrs[:settings] || %{})
        _none -> []
      end

    Rules.fault_ok(
      Rules.settings_fault(specs, source, witness?),
      &Error.new(:sunna_queue_setting_refused, :sunna_queue_task_setting, named: &1)
    )
  end

  @doc """
  The first setting a schedule gives a template's steps that their
  plugins do not let it give (sunna/queue#36, sunna/checkins#3), named,
  or nil: `settings` is position (`"2.1"`, or `"2.1/<assignee>"`) to
  name to value, read as the opening reads the opener's; `witness?`
  whether a witness sets the schedule, who alone gives a witness's
  setting. A position the template has no step at is named too.
  """
  def schedule_settings_fault(household_id, template, settings, witness?) do
    case is_map(settings) && Reads.template(household_id, template) do
      %{layers: %{"layers" => layers}} ->
        unplaced =
          Enum.find(Map.keys(settings), fn position ->
            not placed?(layers, position)
          end)

        if unplaced,
          do: "#{template} has no step #{unplaced}",
          else: Rules.settings_fault(given_steps(layers, settings), :schedule, witness?)

      _none ->
        nil
    end
  end

  defp placed?(layers, position) do
    [at | _] = String.split(to_string(position), "/", parts: 2)

    with [i, j] <- String.split(at, "."),
         {i, ""} when i > 0 <- Integer.parse(i),
         {j, ""} when j > 0 <- Integer.parse(j),
         %{} <- layers |> Enum.at(i - 1, []) |> Enum.at(j - 1) do
      true
    else
      _ -> false
    end
  end

  # Each setting given at opening on the template step it names by
  # position (`"2.1"`, or `"2.1/<assignee>"` for one resident's step).
  defp given_steps(template, given) do
    for {position, values} <- given do
      [at | _] = String.split(to_string(position), "/", parts: 2)

      spec =
        with [i, j] <- String.split(at, "."),
             {i, ""} <- Integer.parse(i),
             {j, ""} <- Integer.parse(j),
             %{} = spec <- template |> Enum.at(i - 1, []) |> Enum.at(j - 1) do
          spec
        else
          _ -> %{}
        end

      %{
        id: "step #{at}",
        name: Rules.get(spec, :name),
        type: Rules.get(spec, :type),
        plugin: Rules.get(spec, :plugin),
        settings: values
      }
    end
  end

  # A task's timing (sunna/queue#36): plain values, each optional.
  defp opening_timing(given) do
    Rules.timing(given)
  end

  # What opened a task when no person did (sunna/queue#36): given by the
  # platform's own jobs alone (a schedule's opening), never by a member.
  defp opened_by(nil, _actor), do: {:ok, nil}

  defp opened_by(%{} = given, %Actor{kind: kind}) when kind in [:job, :platform],
    do: {:ok, Map.new(given, fn {k, v} -> {to_string(k), v} end)}

  defp opened_by(_given, _actor),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_task_opened_by,
         named: "only the platform says what opened a task; a member's opening is her own"
       )}

  # The version of its template a task copies (sunna#90, #205), held on
  # its own record; none for layers given whole.
  defp template_version(household_id, %{template: name} = attrs) when is_binary(name) do
    case {attrs[:layers], Reads.template(household_id, name)} do
      {nil, %{version: version}} -> version
      _given_or_none -> nil
    end
  end

  defp template_version(_household_id, _attrs), do: nil

  # An adjacent discovery's source (sunna#156): an activity of a task of
  # this house, `%{task, act}`, the act optional; nil for none.
  defp source(_household_id, nil), do: {:ok, nil}

  defp source(household_id, given) when is_map(given) do
    task = given[:task] || given["task"]
    act = given[:act] || given["act"]

    with %{layers: layers} <- is_integer(task) && Reads.task(household_id, task),
         true <- is_nil(act) or Enum.any?(List.flatten(layers), &(&1.act_id == act)) do
      {:ok, %{task: task, act: act}}
    else
      _absent ->
        {:error,
         Error.new(:sunna_queue_source_absent, :sunna_queue_task_source_absent,
           named:
             "the source names task ##{inspect(task)}#{if act, do: ", activity #{act}", else: ""}, which this house has no record of"
         )}
    end
  end

  defp source(_household_id, _other),
    do:
      {:error,
       Error.new(:sunna_queue_source_absent, :sunna_queue_task_source_invalid,
         named: "a source is the task's number and the activity's id"
       )}

  # The start layer as the screens count it, 1-based, moved past the
  # deliver layers this module inserted in front of claude-code's.
  defp start(nil, _layers), do: 0

  defp start(n, layers) when is_integer(n) and n >= 1 do
    originals = for {layer, i} <- Enum.with_index(layers), not inserted?(layer), do: i

    # A start that names a claude-code layer starts at its deliver.
    case Enum.at(originals, n - 1) do
      nil -> -1
      i -> if i > 0 and inserted?(Enum.at(layers, i - 1)), do: i - 1, else: i
    end
  end

  defp start(_other, _layers), do: -1

  defp inserted?(layer), do: Enum.all?(layer, &(&1[:inserted] == true))

  @doc """
  Takes an activity (§2.3): it goes active, an `unknown` one becoming the
  taker's. `head:` the artifact's head read now. `from_session:` the
  session key of her primary coder's conversation the take came from:
  a step of her coder's that is unbound or whose binding has ended is
  bound there, live, as a handoff binds it (sunna#219).
  """
  def take(household_id, task, act, %Actor{} = actor, opts \\ []) do
    case opts[:from_session] do
      key when is_binary(key) ->
        binder().with_handoff_slot(household_id, task, act, fn ->
          take_bound(household_id, task, act, actor, opts, key)
        end)

      _none ->
        take_bound(household_id, task, act, actor, opts, nil)
    end
  end

  # `line: true`: the work line's claim, which the task refuses while it
  # waits (sunna/queue#56).
  defp take_bound(household_id, task, act, actor, opts, key) do
    head = opts[:head]

    bind =
      case key && binder().binding_for_take(household_id, task, act, key, actor) do
        {:ok, bind} -> bind
        _none -> %{}
      end

    letters =
      if is_binary(bind[:session_key]),
        do:
          binder().route_binding(
            bind.resident_id,
            household_id,
            task,
            act,
            bind.session_key,
            actor
          ),
        else: nil

    on_task(household_id, actor, %C.TakeActivity{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      task: task,
      act: act,
      head: head,
      resident_id: bind[:resident_id],
      runtime: bind[:runtime],
      session_key: bind[:session_key],
      title: bind[:title],
      letters: letters,
      line: opts[:line] == true
    })
  end

  @doc "Finishes an activity: `pin` the revision acted on, `head` the artifact's head now, `result` a citation of what it made, `note`."
  def finish(household_id, task, act, attrs, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.FinishActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        pin: attrs[:pin],
        head: attrs[:head],
        result: attrs[:result],
        note: attrs[:note],
        promoted: attrs[:promoted],
        cited: attrs[:cited],
        base: attrs[:base]
      })

  @doc "Skips an activity explicitly, with a note (§7)."
  def skip(household_id, task, act, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.SkipActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        note: note
      })

  @doc """
  Blocks an activity with a reason (sunna#145): a stuck step, cleared by
  a reopen. A `waits_on` given is carried to be refused by name: a task
  waits on whole tasks (`set_task_wait/6`).
  """
  def block(household_id, task, act, reason, waits_on, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.BlockActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        reason: reason,
        waits_on: waits_on
      })

  @doc """
  Sets her own active step listening for named arrivals (sunna#216):
  `attrs` the events, each with the request's state as the caller read
  it, and the hours to its deadline (nil for the setting). Her run ends
  with the move, as at a block. `{:ok, listen}` with its id and deadline.
  """
  def listen(household_id, task, act, attrs, %Actor{} = actor),
    do:
      Ports.impl!(:listens).listen(household_id, task, act, attrs, actor, fn command ->
        on_task(household_id, actor, command)
      end)

  @doc """
  Sets a task waiting on another task's completion (sunna#144), its
  owner's or a witness's, with a reason. The house's waits are read and
  the wait written as one step, one household's at a time across the
  cluster (sunna#127): two waits set at once that would close a loop are
  checked one after the other, and the second is refused. The read sees
  the first: a dispatch returns once the projection has folded it.
  """
  def set_task_wait(household_id, task, on, reason, %Actor{} = actor) do
    TaskMoves.locked(household_id, fn ->
      on_task(household_id, actor, %C.SetTaskWait{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        on: on,
        reason: reason,
        # Its kind read from the relation, never the caller (sunna/queue#11).
        spin_off: TriageDesk.spin_kind?(household_id, task, on),
        waits: Reads.waits(household_id)
      })
    end)
  end

  @doc """
  Removes a task's wait on another task (sunna#144), its owner's or a
  witness's, with a note. A held approval it frees is checked against
  its head read now (sunna/queue#7).
  """
  def clear_task_wait(household_id, task, on, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.ClearTaskWait{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        on: on,
        how: "removed",
        heads: TriageDesk.held_heads(household_id, task),
        note: note
      })

  @doc "Reopens a blocked or failed activity, or a finished one nothing after has moved past (sunna#116), with a note."
  def reopen(household_id, task, act, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.ReopenActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        note: note
      })

  @doc """
  Moves an activity out of its layer into a new layer of its own,
  directly after it, the later layers shifting down (sunna#131): the
  task's owner's or a witness's, with a note, while nothing after it has
  finished or been decided. What was taken after it goes back to waiting,
  its runs starting over (sunna#135); the activity itself, unless pending, opens again.
  """
  def own_layer(household_id, task, act, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.MoveToOwnLayer{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        note: note
      })

  @doc """
  Withdraws a step's waiting close (sunna/queue#7): the close held while
  a filing from the step is in triage is ended, the step's holder's, her
  coder's or a witness's, with a note; the step stays as it was.
  """
  def withdraw_held_close(household_id, task, act, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.WithdrawHeldClose{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        note: note
      })

  @doc "Marks an activity failed, saying what failed; it keeps its place and assignee."
  def fail(household_id, task, act, what, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.FailActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        what: what
      })

  @doc "Assigns an activity to a member, a resident's Claude Code or unknown, with an optional note."
  def assign(household_id, task, act, assignee, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.AssignActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        assignee: assignee,
        note: note,
        builders: Reads.builders(household_id),
        bound: QueuePlugins.bound(household_id)
      })

  @doc """
  Hands a resident's Claude Code activity to it (sunna#117): hers, at the
  end of her handoff turn, once she has written it what it needs; or a
  witness's. A note says what was handed.
  """
  def hand_off(household_id, task, act, note, %Actor{} = actor, opts \\ []) do
    # The handoff binds the step to one of her primary's conversations
    # (sunna#219): the one named, else the one open, else pending until
    # the daemon starts one. Its letters for the step go there.
    with :ok <- member(household_id, actor) do
      binder().with_handoff_slot(household_id, task, act, fn ->
        hand_off_bound(household_id, task, act, note, actor, opts[:session_key])
      end)
    end
  end

  defp hand_off_bound(household_id, task, act, note, actor, key) do
    with {:ok, bind} <- binding_for(household_id, task, act, key) do
      letters =
        if is_binary(bind[:session_key]),
          do:
            binder().route_binding(
              bind.resident_id,
              household_id,
              task,
              act,
              bind.session_key,
              actor
            ),
          else: []

      on_task(household_id, actor, %C.HandOffActivity{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        note: note,
        resident_id: bind[:resident_id],
        runtime: bind[:runtime],
        session_key: bind[:session_key],
        title: bind[:title],
        letters: letters
      })
    end
  end

  defp binding_for(household_id, task, act, key) do
    case binder().binding_for_hand_off(household_id, task, act, key) do
      :none -> {:ok, %{}}
      other -> other
    end
  end

  @doc """
  A run of a step ended (sunna#225): the platform rests it if one of its
  own questions is open, so no line offers or wakes it again until they
  close or something else arrives for it; nothing otherwise. `run` names
  the run (a work run's id, or her coder's `<session key>/<turn ref>`).
  `{:ok, :rested}` or `{:ok, :nothing}`.
  """
  def rest_step(household_id, task, act, run) do
    command = %C.RestStep{
      actor: Actor.platform(),
      at: Clock.now(),
      id: household_id,
      task: task,
      act: act,
      run: run
    }

    with :ok <- Restream.ensure(household_id),
         {:ok, events} <- TaskMoves.dispatch_move(command) do
      {:ok, if(events == [], do: :nothing, else: :rested)}
    end
  end

  @doc """
  Something arrived for these steps from outside the task's stream
  (sunna#225): `cause` `post`, `line`, `arrival`, `answer` or `letter`.
  Each resting step is lifted, and the line of each resident whose step
  it was checks at once; any other is nothing. `{:ok, lifted}`.
  """
  def lift_rest(household_id, task, acts, cause) do
    command = %C.LiftRest{
      actor: Actor.platform(),
      at: Clock.now(),
      id: household_id,
      task: task,
      acts: acts,
      cause: cause
    }

    with :ok <- Restream.ensure(household_id),
         {:ok, events} <- TaskMoves.dispatch_move(command) do
      lifted_check(household_id, events)
      {:ok, for(%E.RestLifted{act: act} <- events, do: act)}
    end
  end

  # A rest lifted (sunna#225): the line of each resident whose step it was
  # checks at once, so the step is offered again without waiting for the
  # tick; her coder's steps are told by their own letters.
  defp lifted_check(household_id, events) do
    lifted = for %E.RestLifted{task: task, act: act} <- events, do: {task, act}

    if lifted != [] do
      for {task, _act} <- Enum.uniq_by(lifted, &elem(&1, 0)),
          %{layers: layers} <- [Reads.task(household_id, task)],
          a <- List.flatten(layers),
          Enum.member?(lifted, {task, a.act_id}),
          {:ok, %Assignee{kind: :resident, id: id}} <- [Rules.assignee_parse(a.assignee)],
          uniq: true,
          do: Ports.impl!(:work_check).enqueue_check(id)
    end

    :ok
  end

  @doc """
  Blocks a step bound to a conversation whose turn settled on her
  primary's usage limit (sunna#219): the platform's move, idempotent on
  the step and the turn; a step no longer live is recorded as refused.
  """
  def block_for_limit(household_id, task, act, reason, source) do
    command = %C.BlockForLimit{
      actor: Actor.platform(),
      at: Clock.now(),
      id: household_id,
      task: task,
      act: act,
      reason: reason,
      source: source
    }

    with :ok <- Restream.ensure(household_id),
         {:ok, events} <- TaskMoves.dispatch_move(command) do
      holders = holders(household_id, events)
      renew_runs(household_id, events, holders)
      end_decided_runs(events, holders)

      case events do
        [] -> {:ok, :already}
        [%E.LimitBlockRefused{reason: why}] -> {:ok, {:refused, why}}
        _blocked -> {:ok, :blocked}
      end
    end
  end

  @doc """
  Asks a question on the step that asks it (sunna#197): `asks` the
  asking step, `answerer` a member, `decision` the exact decision needed,
  `lean` what the decision will be if it goes unanswered (required);
  `subject`, `discussion` and `supersedes` optional. Its holder's, the
  task's owner's or a witness's. Answers the question's citation.
  """
  def add_question(household_id, task, attrs, %Actor{} = actor) do
    command = %C.AddQuestion{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      task: task,
      asks: attrs[:asks],
      answerer: attrs[:answerer],
      decision: attrs[:decision],
      lean: attrs[:lean],
      subject: attrs[:subject],
      discussion: attrs[:discussion],
      supersedes: attrs[:supersedes],
      members: Enum.map(Reads.members(household_id), & &1.assignee)
    }

    with :ok <- member(household_id, actor),
         :ok <- Restream.ensure(household_id),
         {:ok, events} <- TaskMoves.dispatch_move(command) do
      case Enum.find(events, &match?(%E.QuestionAsked{}, &1)) do
        %E.QuestionAsked{question: citation} -> {:ok, citation}
        _none -> {:error, Error.new(:sunna_queue_invalid, :sunna_queue_question_not_added)}
      end
    end
  end

  @doc """
  Answers a question (sunna#197): its answerer's alone, `question` its
  citation or an old alias, `answer` the decision and the maintained
  documents it changes, or that it changes none.
  """
  def answer_question(household_id, task, question, answer, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.AnswerQuestion{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        question: question,
        answer: answer
      })

  @doc """
  Withdraws a question (sunna#197): its asker's, the task's owner's or a
  witness's, with a note; its lean stands as the decision.
  """
  def withdraw_question(household_id, task, question, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.WithdrawQuestion{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        question: question,
        note: note
      })

  @doc """
  Passes a question to a witness of the house (sunna#178): its resident
  answerer's alone, while it is open, `assignee` the witness and `note`
  why it is his decision and what she recommends. He is woken as a
  question asked of him is (`QuestionWakes`).
  """
  def route_question(household_id, task, act, assignee, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.RouteQuestion{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        assignee: assignee,
        note: note,
        members: Enum.map(Reads.members(household_id), & &1.assignee)
      })

  @doc """
  Waive all my reviews on a task (sunna#184): the caller's standing
  waiver set from the task, every review of hers live now waived and each
  later one as it becomes ready; `note` optional.
  """
  def stand_waiver(household_id, task, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.StandWaiver{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        note: waiver_note(note, "Waived all of their reviews on this task, without a note.")
      })

  @doc """
  Unwaive (sunna#184): the caller's standing waiver on a task withdrawn;
  `act` naming a review she waived, that review open again for her to
  decide; nil, the standing waiver alone. `note` optional.
  """
  def withdraw_waiver(household_id, task, act, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.WithdrawWaiver{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        note: waiver_note(note, "Unwaived without a note.")
      })

  # A waiver's note, and an unwaive's, may be left out (sunna#180, #184);
  # every decision carries its note (the command layer refuses one
  # without), so a blank one is said for her (report on 2026-12-09:
  # "Waive all my reviews" was refused as not recorded).
  defp waiver_note(note, said) do
    case is_binary(note) and String.trim(note) do
      text when is_binary(text) and text != "" -> text
      _blank -> said
    end
  end

  @doc "A note-only move on a task (sunna#159): the owner's or a witness's note, in its history; no layer changes."
  def note_task(household_id, task, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.NoteTask{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        note: note
      })

  @doc "Settles a release step (sunna#161): main contains `sha`, the commit that merged its pull request into staging. The platform's alone."
  def settle_release(household_id, task, act, sha, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.SettleRelease{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        sha: sha
      })

  @doc """
  Settles a review awaiting its pull request's merge (sunna#118): `sha`
  the head it merged at, `base` the branch it merged into (sunna#161),
  nil when unread.
  """
  def settle_merge(household_id, task, act, sha, %Actor{} = actor, base \\ nil),
    do:
      on_task(household_id, actor, %C.SettleMerge{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        sha: sha,
        base: base,
        witness: first_witness(household_id)
      })

  # The household's first witness, asked beside a review by the platform
  # (sunna#200, #203); nil when it has none.
  defp first_witness(household_id) do
    Enum.find_value(Reads.members(household_id), fn m ->
      to_string(m.kind) == "witness" && m.assignee
    end)
  end

  # ---- the merge pass's moves (sunna#199 to #204), the platform's ----

  @doc """
  Returns a task's pull request to its resolve-conflicts step (sunna#202):
  `attrs` its `reason` (conflict, failing_checks, behind_staging), `head`,
  `failed_base` and `ahead`; the third counted return escalates to the
  household's first witness instead (sunna#203).
  """
  def return_pr(household_id, task, act, attrs, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.ReturnPr{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        reason: attrs[:reason],
        head: attrs[:head],
        failed_base: attrs[:failed_base],
        ahead: attrs[:ahead],
        witness: first_witness(household_id)
      })

  @doc "Records a refusal that is not a return (sunna#201, #204), when its reason or head changed."
  def hold_merge_pass(household_id, task, act, attrs, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.HoldMergePass{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        reason: attrs[:reason],
        head: attrs[:head],
        failed_base: attrs[:failed_base],
        words: attrs[:words]
      })

  @doc "Records a head's one re-run of its failed Actions jobs (sunna#201): `runs` the runs re-run."
  def record_rerun(household_id, task, act, head, runs, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.RecordRerun{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        head: head,
        runs: runs
      })

  @doc "Lapses the approvals of a head moved by more than a clean merge of staging (sunna#200)."
  def lapse_approvals(household_id, task, act, head, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.LapseApprovals{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        head: head
      })

  # ---- the reset buttons (sunna#205, #206), a witness's ----

  @doc """
  Resets a task onto its template's current version (sunna#205), a
  witness's, refused once it has started; `reason` optional; `template`
  a template of the house's to reset it onto in place of its own, which
  becomes its template, or nil for its own.
  """
  def reset_template(household_id, task, reason, template, %Actor{} = actor, opts \\ []) do
    with :ok <- member(household_id, actor) do
      {layers, version} = current_template(household_id, task, template)

      on_task(household_id, actor, %C.ResetTask{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        kind: "template",
        template: template,
        layers: layers,
        version: version,
        documents: [],
        reason: reason,
        builders: Reads.builders(household_id),
        bound: QueuePlugins.bound(household_id),
        house: opts[:house] == true
      })
    end
  end

  @doc """
  Resets a task's documents (sunna#206), a witness's: what it generated
  detached, a taken step cancelled, an open question withdrawn by the
  platform (sunna#197), and the task rebuilt as not started; `reason`
  optional.
  """
  def reset_documents(household_id, task, reason, %Actor{} = actor) do
    with :ok <- member(household_id, actor) do
      documents =
        for d <- Map.get(Reads.documents(household_id, [task]), task, []),
            d.attached,
            do: %{citation: d.citation, role: d.role}

      on_task(household_id, actor, %C.ResetTask{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        kind: "documents",
        template: nil,
        layers: nil,
        version: nil,
        documents: documents,
        reason: reason,
        builders: Reads.builders(household_id)
      })
    end
  end

  # The current layers of the template named, or else of the task's own,
  # resolved for the task as a task opening from it would be, from its
  # owner, and its version; nil when there is none.
  defp current_template(household_id, task, named) do
    with %{task: %{template: own, owner: owner}} <- Reads.task(household_id, task),
         name when is_binary(name) <- named || own,
         %{version: version} <- Reads.template(household_id, name),
         {:ok, layers} <- QueueTemplates.layers_for(household_id, %{template: name}, owner) do
      {layers, version}
    else
      _none -> {nil, nil}
    end
  end

  @doc """
  Decides a review (§7): `outcome` approved, changes or declined; `pin`
  the revision read and `head` its head now; `return_to` for a refusal
  (the template's default when left out); `withhold` an approval that
  keeps the artifact where it is; `note`, required.
  """
  def decide(household_id, task, act, attrs, %Actor{} = actor) do
    with :ok <- plugin_review_check(household_id, task, act, attrs[:outcome], actor) do
      decide_review(household_id, task, act, attrs, actor)
    end
  end

  # A review whose plugin closes it on a record of its own (xenia#28,
  # influencer.review) is approved by the platform on that record; a
  # hand approval while the plugin says its record is open is refused
  # with the plugin's own words.
  defp plugin_review_check(_h, _task, _act, _outcome, %Actor{kind: :platform}), do: :ok

  defp plugin_review_check(h, task, act_id, outcome, _actor) do
    with %{task: t, layers: layers} <- Reads.task(h, task),
         acts = List.flatten(layers),
         %{} = act <- Enum.find(acts, &(&1.act_id == act_id)),
         %{close: :ledger_record, impl: impl} when is_atom(impl) and not is_nil(impl) <-
           Rules.plugins_resolve(act),
         true <- Code.ensure_loaded?(impl) and function_exported?(impl, :review_check, 2) do
      ctx = %{
        household_id: h,
        task: %{number: task, title: t.title, owner: t.owner, acts: Enum.map(acts, &plugin_act/1)},
        act: plugin_act(act),
        resident_id: bound_resident(h, acts),
        state: %{}
      }

      case impl.review_check(ctx, outcome) do
        :ok ->
          :ok

        {:error, words} ->
          {:error,
           Error.new(:sunna_queue_plugin_check_refused, :sunna_queue_review_plugin, why: words)}
      end
    else
      _not_a_plugin_review -> :ok
    end
  end

  defp plugin_act(a) do
    plugin =
      case Rules.plugins_resolve(a) do
        nil -> nil
        m -> Rules.plugins_ref(m)
      end

    %{id: a.act_id, plugin: plugin, status: a.status, assignee: a.assignee, type: a.type}
  end

  # An influencer task's bound resident is the one its enable names
  # (xenia#26), its pass's holder for a household enabled before.
  defp bound_resident(h, acts) do
    case QueuePlugins.bound(h)["influencer"] do
      "resident:" <> id -> id
      _none -> pass_holder(acts)
    end
  end

  defp pass_holder(acts) do
    Enum.find_value(acts, fn a ->
      case {Rules.plugins_key(a), a.assignee} do
        {"influencer.pass", "resident:" <> id} -> id
        _other -> nil
      end
    end)
  end

  defp decide_review(household_id, task, act, attrs, actor),
    do:
      on_task(household_id, actor, %C.DecideReview{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        outcome: attrs[:outcome],
        pin: attrs[:pin],
        head: attrs[:head],
        return_to: attrs[:return_to],
        withhold: attrs[:withhold] == true,
        waive_rest: attrs[:waive_rest] == true,
        base: attrs[:base],
        note: decision_note(attrs[:outcome], attrs[:note])
      })

  # A waiver's note may be left out (sunna#180); the record carries one
  # saying so, as every decision carries its note.
  defp decision_note("waived", note) do
    case is_binary(note) and String.trim(note) do
      text when is_binary(text) and text != "" -> text
      _blank -> "Waived without a note."
    end
  end

  defp decision_note(_outcome, note), do: note

  @doc """
  Settles a merge's review into staging the platform merged (sunna#182):
  `sha` the head merged, `gate` the words naming what let it.
  """
  def settle_auto_merge(household_id, task, act, sha, gate, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.SettleAutoMerge{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        sha: sha,
        gate: gate
      })

  @doc "Records why the platform has not merged a task's pull request into staging yet (sunna#182)."
  def hold_auto_merge(household_id, task, act, kind, line, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.HoldAutoMerge{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        kind: kind,
        line: line
      })

  @doc """
  Fills an artifact slot a template left open (`slot:<name>`) with its
  citation, on every activity holding it; `base:` a pull request's base
  branch read now, checked against the merge's reviews on the slot
  (sunna#161).
  """
  def fill_slot(household_id, task, slot, artifact, %Actor{} = actor, opts \\ []),
    do:
      on_task(household_id, actor, %C.FillSlot{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        slot: slot,
        artifact: artifact,
        base: opts[:base]
      })

  @doc """
  The citation migration's respelling of a task's legacy pull request
  citations (sunna#212, seshat#150): `changes`, each
  `%{"act", "field", "from", "to"}`; the platform's alone.
  """
  def respell_artifacts(household_id, task, changes, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.RespellArtifacts{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        changes: changes
      })

  @doc """
  Attaches a pull request to a merge's review (sunna#139), in place of
  what it named; `head` the pull request's head read now, which an
  approval already given then stands for.
  """
  def attach_pr(household_id, task, act, artifact, head, %Actor{} = actor, opts \\ []),
    do:
      on_task(household_id, actor, %C.AttachPr{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        act: act,
        artifact: artifact,
        head: head,
        base: opts[:base]
      })

  @doc """
  Edits an open task's layers (sunna#85): `layers` the whole new
  arrangement, each entry an existing activity by `id` (with fields to
  change while it is pending) or a new activity's spec; the owner's or a
  witness's, with a note.
  """
  def edit_layers(household_id, task, layers, note, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.EditLayers{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        layers: stamp_surface_layers(layers, actor),
        note: note,
        builders: Reads.builders(household_id),
        enabled: QueuePlugins.enabled_units(household_id),
        bound: QueuePlugins.bound(household_id)
      })

  @doc """
  The gate act on a task (sunna/queue#29): `attrs` its `change` ("add" or
  "drop") and `note`; for a drop `review`, the review's id; for an add
  `guards`, the activity it goes in front of, or `position` (1-based, the
  layer it makes) with `spec` (its name, holder and, at a position, its
  artifact, destination and action).
  """
  def change_gate(household_id, task, attrs, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.ChangeGate{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        change: attrs[:change],
        review: attrs[:review],
        guards: attrs[:guards],
        position: attrs[:position],
        spec: attrs[:spec],
        note: attrs[:note],
        builders: Reads.builders(household_id)
      })

  @doc """
  The gate act on a template (sunna/queue#29): as `change_gate/4`, steps
  named by position (`"2.1"`). A change applies to tasks opened after;
  an open task keeps the gates it was opened with.
  """
  def template_gate(household_id, name, attrs, %Actor{} = actor) do
    with :ok <- member(household_id, actor),
         %{} = t <- Reads.template(household_id, name) || no_template() do
      at = DateTime.to_iso8601(Clock.now())

      case Rules.gates_template_change(
             t.layers["layers"],
             t.layers["drops"] || [],
             attrs,
             Household.me(actor),
             at
           ) do
        {:ok, layers, drops, gate} ->
          dispatch(household_id, actor, %C.DefineTemplate{
            actor: actor,
            at: Clock.now(),
            id: household_id,
            name: name,
            title: t.title,
            layers: layers,
            builders: Reads.builders(household_id),
            gate: gate,
            drops: drops
          })

        {:refused, words} ->
          {:error, Error.new(:sunna_queue_invalid, :sunna_queue_template_gate, named: words)}
      end
    end
  end

  @doc """
  A template's gate sheet (sunna/queue#29), as `viewer` may act on it:
  each review by position with the action valid now, decided by the check
  `template_gate/4` refuses by, and the Dropped list. Nil for a template
  the house has not.
  """
  def template_gate_sheet(household_id, name, %Actor{} = viewer) do
    with :ok <- member(household_id, viewer) do
      case Reads.template(household_id, name) do
        nil ->
          nil

        t ->
          t.layers["layers"]
          |> Rules.gates_template_sheet(t.layers["drops"] || [], viewer.kind)
          |> Map.put(:template, name)
      end
    end
  end

  defp no_template,
    do: {:error, Error.new(:sunna_queue_no_such_template, :sunna_queue_template_gate_absent)}

  @doc """
  A task's gate sheet (sunna/queue#29), as `viewer` may act on it: each
  review's state, holder and layer, the person and note behind its state,
  the one action valid now (decided by the checks the gate act refuses
  by), the words a plugin asks shown before a drop saves; and the
  Dropped list. Nil for a task the house has not.
  """
  def gate_sheet(household_id, task, %Actor{} = viewer) do
    with :ok <- member(household_id, viewer) do
      state =
        Commanded.aggregate_state(
          Oneiroi.Commanded,
          QueueTask,
          "task-#{household_id}-#{task}"
        )

      case QueueTask.Gates.sheet(state, task, viewer) do
        nil -> nil
        sheet -> with_history(sheet, Reads.task(household_id, task))
      end
    end
  end

  # The person and note behind each review's state, read off its history
  # (sunna/queue#29): its decision, waiver or skip; a review decided with
  # changes and open again reads reopened, its decision kept.
  defp with_history(sheet, %{history: history}) do
    reviews =
      Enum.map(sheet.reviews, fn r ->
        rows =
          Enum.filter(history, &(&1.act_id == r.id and &1.what in ~w(decided waived skipped)))

        case {r.state, List.last(rows)} do
          {_state, nil} ->
            Map.merge(r, %{by: nil, note: nil, at: nil})

          {"pending", %{what: "decided"} = row} ->
            Map.merge(r, %{
              state: "reopened",
              earlier: row.outcome,
              by: who(row),
              note: row.note,
              at: row.at
            })

          {_state, row} ->
            Map.merge(r, %{by: who(row), note: row.note, at: row.at, outcome: row.outcome})
        end
      end)

    %{sheet | reviews: reviews}
  end

  defp with_history(sheet, _none), do: sheet

  defp who(row), do: "#{row.actor_kind}:#{row.actor_id}"

  @doc "Attaches a document to a task (sunna#91): `role` a slot name or `source` (the default)."
  def attach_document(household_id, task, citation, role, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.AttachDocument{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        citation: citation,
        role: role
      })

  @doc "Detaches a document attached to a task (sunna#91)."
  def detach_document(household_id, task, citation, %Actor{} = actor),
    do:
      on_task(household_id, actor, %C.DetachDocument{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        task: task,
        citation: citation
      })

  @doc """
  Archives a task made by mistake (sunna#120), the owner's or a
  witness's, with a note: an open one is dropped first, releasing what
  waits on it; then it leaves the backlog, what finished and the task
  lists, its page still read by its number.
  """
  def archive(household_id, task, note, %Actor{} = actor) do
    # A fold into it stopped partway is finished first (sunna/queue#9),
    # once the archive is known to be allowed.
    with :ok <- TriageDesk.not_folding(household_id, task),
         :ok <- unrefused(household_id, actor, C.ArchiveTask, task, note),
         :ok <- TriageDesk.finish_folds_into(household_id, task),
         note = TriageDesk.closing_words(household_id, task, note),
         filing = filing_page(household_id, task),
         :ok <- settled(household_id, task),
         :ok <-
           on_task(household_id, actor, closing(C.ArchiveTask, household_id, task, note, actor)) do
      TriageDesk.closed_in_triage(household_id, filing, actor, note)
      TriageDesk.source_closed(household_id, task, "archived")
    end
  end

  @doc """
  Drops a task, with a note: it counts as complete, releasing what waits
  on it (§1). Each activity whose plugin declares a settlement is settled
  first, and the drop waits for all of them (sunna/queue#37). Owing folded
  work, the note first names that work and the tasks waiting on it
  (sunna/queue#10); its filings in triage stay there, unattached
  (sunna/queue#7).
  """
  def drop(household_id, task, note, %Actor{} = actor, opts \\ []) do
    # A fold into it stopped partway is finished first (sunna/queue#9),
    # once the drop is known to be allowed.
    extra = Keyword.take(opts, [:unstarted])

    with :ok <- TriageDesk.not_folding(household_id, task),
         :ok <- unrefused(household_id, actor, C.DropTask, task, note, extra),
         :ok <- TriageDesk.finish_folds_into(household_id, task),
         note = TriageDesk.closing_words(household_id, task, note),
         filing = filing_page(household_id, task),
         :ok <- settled(household_id, task),
         :ok <-
           on_task(
             household_id,
             actor,
             closing(C.DropTask, household_id, task, note, actor, extra)
           ) do
      TriageDesk.closed_in_triage(household_id, filing, actor, note)
      TriageDesk.source_closed(household_id, task, "dropped")
    end
  end

  @doc """
  Settlement, then the drop (sunna/queue#37): whatever drops the task (a
  person's drop, an expiry), each activity whose plugin declares a
  settlement settled first with its own reasons, the drop only once all
  have finished. As `drop/4` does, a fold into it stopped partway is
  finished first (sunna/queue#9), the note names folded work it owes
  (sunna/queue#10), and its filings in triage are left there, unattached
  (sunna/queue#7). Safe to run again: a crash before the drop is
  finished by the next attempt, a task already dropped only has its
  filings unattached again, and a closed task drops nothing.
  """
  def drop_settled(household_id, task, %Actor{} = actor, note) do
    case Reads.task(household_id, task) do
      %{task: %{status: "open"}} ->
        port = Ports.impl!(:settlement)

        with :ok <- TriageDesk.not_folding(household_id, task),
             :ok <- refusal(household_id, actor, C.DropTask, task, note),
             :ok <- TriageDesk.finish_folds_into(household_id, task),
             note = TriageDesk.closing_words(household_id, task, note),
             filing = filing_page(household_id, task),
             :ok <- port.settle_task(household_id, task),
             {:ok, _} <-
               TaskMoves.dispatch_move(%C.DropTask{
                 actor: actor,
                 at: Clock.now(),
                 id: household_id,
                 task: task,
                 note: with_never_ran(note, port.never_ran(household_id, task))
               }) do
          TriageDesk.closed_in_triage(household_id, filing, actor, note)
          TriageDesk.source_closed(household_id, task, "dropped")
        end

      # A crash after the drop and before its filings were unattached.
      %{task: %{status: "dropped"}} ->
        TriageDesk.source_closed(household_id, task, "dropped")

      _closed_or_none ->
        :ok
    end
  end

  # A step that never ran because its holder could not be woken is named
  # on the drop, so its history says why (A50).
  defp with_never_ran(note, nil), do: note
  defp with_never_ran(note, words), do: "#{note}. #{words}"

  # The settlement a drop waits for (sunna/queue#37), once the drop is
  # known to be allowed.
  defp settled(household_id, task) do
    case Reads.task(household_id, task) do
      %{task: %{status: "open"}} -> Ports.impl!(:settlement).settle_task(household_id, task)
      _closed -> :ok
    end
  end

  # A drop or an archive, as given.
  defp closing(type, household_id, task, note, actor, extra \\ []),
    do:
      struct!(
        type,
        [actor: actor, at: Clock.now(), id: household_id, task: task, note: note] ++ extra
      )

  # Every refusal a close can give, decided before anything is settled,
  # any run ended or any fold finished (sunna/queue#42): the member check,
  # then the close's own, as its dispatch would decide it, writing
  # nothing.
  defp unrefused(household_id, actor, type, task, note, extra \\ []) do
    with :ok <- member(household_id, actor),
         :ok <- Restream.ensure(household_id),
         do: refusal(household_id, actor, type, task, note, extra)
  end

  # The close's own refusal, its note the closing words as they read now.
  defp refusal(household_id, actor, type, task, note, extra \\ []) do
    words = TriageDesk.closing_words(household_id, task, note)
    Commands.task_refusal(closing(type, household_id, task, words, actor, extra))
  end

  # A task in triage read before it closes, so its hold on its source is
  # released after (sunna/queue#6, #7); nil for any other task.
  defp filing_page(h, task) when is_integer(task) do
    case Reads.task(h, task) do
      %{task: %{triage: "open"}} = page -> page
      _ -> nil
    end
  end

  defp filing_page(_h, _task), do: nil

  @doc "Makes a numbered batch of the backlog (sunna#264), a witness's; answers its number."
  def make_batch(household_id, name, %Actor{} = actor) do
    command = %C.MakeBatch{actor: actor, at: Clock.now(), id: household_id, name: name}

    with :ok <- member(household_id, actor),
         {:ok, events} <- Commands.queue_dispatch(command) do
      case Enum.find_value(events, &(match?(%E.BatchMade{}, &1) && &1.number)) do
        n when is_integer(n) -> {:ok, n}
        _none -> {:error, Error.new(:sunna_queue_invalid, :sunna_queue_batch_not_made)}
      end
    end
  end

  @doc """
  Arranges the backlog (sunna#264), a witness's: the entries in order,
  each `%{"batch" => n, "tasks" => [n], "open" => bool}` or `%{"task" =>
  n, "open" => bool}`. The lines whose order it changed check at once
  (sunna/backlog#14).
  """
  def arrange(household_id, entries, %Actor{} = actor, expected_revision \\ nil) do
    with {:ok, _backlog} <- arrange_answered(household_id, entries, actor, expected_revision),
         do: :ok
  end

  @doc """
  `arrange/4`, answering the backlog it wrote (sunna/backlog#14): its
  entries and revision, as `Reads.backlog/1` gives them, read under the
  lock the arrangement held.
  """
  def arrange_answered(household_id, entries, %Actor{} = actor, expected_revision \\ nil) do
    with :ok <- member(household_id, actor),
         {:ok, before, later} <-
           TaskMoves.locked(household_id, fn ->
             arrange_locked(household_id, entries, actor, expected_revision)
           end) do
      check_moved(household_id, before, later)
      {:ok, answer(later)}
    end
  end

  # The stored members, read once under the lock (sunna/backlog#14):
  # an arrangement re-derives nothing, it only checks the entries keep
  # each rule batch's members as they stand.
  defp arrange_locked(household_id, entries, actor, expected_revision) do
    before = QueueActions.arrangement_read(household_id)

    command = %C.ArrangeBacklog{
      actor: actor,
      at: Clock.now(),
      id: household_id,
      entries: entries,
      rule_members: before.members,
      expected_revision: expected_revision || before.revision,
      revision: Ecto.UUID.generate()
    }

    with :ok <- dispatch(household_id, actor, command),
         do: {:ok, before, QueueActions.arrangement_read(household_id)}
  end

  defp answer(read), do: %{entries: read.entries, revision: read.revision}

  # Only the lines whose order the change moved check (sunna/backlog#14).
  defp check_moved(household_id, before, later) do
    case Reads.lines_moved(household_id, before.entries, later.entries) do
      [] ->
        :ok

      moved ->
        for %{kind: "resident", id: id} <- Reads.members(household_id),
            id in moved,
            do: Ports.impl!(:work_check).enqueue_check(id)

        :ok
    end
  end

  def sort_preview(id, batch), do: BatchSort.preview(id, batch)

  def apply_sort(id, batch, inputs, actor) do
    with {:ok, _backlog} <- apply_sort_answered(id, batch, inputs, actor), do: :ok
  end

  @doc "`apply_sort/4`, answering the backlog it wrote, as `arrange_answered/4` does."
  def apply_sort_answered(id, batch, inputs, actor) do
    with :ok <- member(id, actor),
         :ok <- Household.may_sort(actor),
         {:ok, read} <- BatchSort.prepare(id, batch, inputs),
         {:ok, events, before, later} <-
           TaskMoves.locked(id, fn -> sort_locked(id, read, actor) end) do
      if events != [], do: check_moved(id, before, later)
      {:ok, answer(later)}
    end
  end

  defp sort_locked(id, read, actor) do
    before = QueueActions.arrangement_read(id)

    with {:ok, events} <- BatchSort.commit(read, actor),
         do: {:ok, events, before, QueueActions.arrangement_read(id)}
  end

  @doc "Pauses the house queue for every resident (sunna#94): a witness's, with a note."
  def pause(household_id, note, %Actor{} = actor),
    do:
      dispatch(household_id, actor, %C.PauseQueue{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        note: note
      })

  @doc """
  Sets the household's M (sunna#265, #179): the most work runs live at
  once across its residents, and the ceiling on each one's N while set.
  A witness of the household, with a note, a whole number from the
  larger of the platform's default (`SUNNA_WORK_PARALLEL_RUNS`) and its
  resident count up to `SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX`, or nil to
  clear it. Lowering it ends no run; each resident's line checks at once.
  """
  def set_household_runs(household_id, runs, note, %Actor{} = actor) do
    with :ok <- household_member(household_id, actor),
         {:ok, events} <-
           Commands.queue_dispatch(%C.SetHouseholdRuns{
             actor: actor,
             at: Clock.now(),
             id: household_id,
             runs: runs,
             floor: Config.fetch!(:sunna, :work_parallel_runs),
             residents: length(household_residents(household_id)),
             max: Config.fetch!(:sunna, :work_parallel_runs_house_max),
             note: note
           }),
         :ok <- outcome(events) do
      for id <- household_residents(household_id), do: Ports.impl!(:work_check).enqueue_check(id)
      :ok
    end
  end

  @doc "A household's residents, by id: who its M is shared by (sunna#179)."
  def household_residents(household_id),
    do: for(%{kind: "resident", id: id} <- Oneiroi.Gaia.household_members(household_id), do: id)

  # A household's own member, never a succession workspace's roster: a
  # household's M is its household's alone (sunna#179).
  defp household_member(household_id, actor) do
    with {:ok, h} <- Ecto.UUID.cast(household_id),
         true <- Oneiroi.Gaia.household_member?(h, actor) do
      :ok
    else
      _no ->
        {:error, Error.new(:sunna_queue_not_a_member, :sunna_work_household_runs_not_a_member)}
    end
  end

  @doc "Lets the house queue run again (sunna#94); each resident's line checks at once."
  def resume(household_id, note, %Actor{} = actor, expected_revision \\ nil) do
    with :ok <-
           dispatch(household_id, actor, %C.ResumeQueue{
             expected_revision: expected_revision,
             actor: actor,
             at: Clock.now(),
             id: household_id,
             note: note
           }) do
      for %{kind: "resident", id: id} <- Reads.members(household_id),
          do: Ports.impl!(:work_check).enqueue_check(id)

      :ok
    end
  end

  # The household's own commands, on its stream.
  defp dispatch(household_id, actor, command) do
    with :ok <- member(household_id, actor),
         {:ok, events} <- Commands.queue_dispatch(command),
         do: outcome(events)
  end

  # A task's, on its own stream (sunna#124); what it releases in other
  # tasks, `QueueRelease` releases (sunna#125). The household's queue is
  # moved to its task streams first, the first time (sunna#126).
  defp on_task(h, actor, %type{} = c)
       when type in [C.ReopenActivity, C.BlockActivity, C.DropTask, C.SkipActivity] do
    with :ok <- member(h, actor), do: on_page(h, actor, c, Reads.task(h, c.task))
  end

  defp on_task(household_id, actor, command) do
    with :ok <- member(household_id, actor), do: moved(household_id, command)
  end

  # A task a schedule opened has its steps started by the schedule
  # (sunna/checkins#5): a reopen is its retry, and its skip, block and drop
  # end the step's live run first. So does a step whose run is the
  # scheduled steps' in any task (a platform step delivering its own run,
  # sunna/checkins#8).
  defp on_page(h, actor, %C.ReopenActivity{} = c, %{task: task} = page) do
    if is_map(task.checkin) or own_run?(page, c.act),
      do: scheduled_steps().retry_step(h, c.task, c.act, c.note, actor),
      else: reopen(h, c, page)
  end

  defp on_page(h, _actor, c, %{task: task} = page) do
    if is_map(task.checkin) or own_run?(page, Map.get(c, :act)),
      do: scheduled_steps().manual_step(h, c),
      else: moved(h, c)
  end

  defp on_page(h, _actor, c, _none), do: moved(h, c)

  # A session's step is never reopened while its resident's delegated
  # sessions are off (agathos-daimon#75, sunna#267).
  defp reopen(h, c, %{task: %{session: %{}, owner: "resident:" <> id}}),
    do: reopen_session(h, c, id)

  defp reopen(h, c, _page), do: moved(h, c)

  # The step named is one whose run the scheduled steps keep.
  defp own_run?(page, act) when is_binary(act) do
    case Enum.find(List.flatten(page.layers), &(&1.act_id == act)) do
      nil -> false
      a -> scheduled_steps().runs_step?(a)
    end
  end

  defp own_run?(_page, _act), do: false

  defp reopen_session(h, c, resident_id) do
    if Sessions.on?(resident_id),
      do: moved(h, c),
      else:
        {:error,
         Error.new(:sunna_session_switched_off, :sunna_session_reopen_switched_off,
           named: Sessions.switched_off_words()
         )}
  end

  # A task's command and what follows every move on it, whoever moved it.
  defp moved(household_id, command) do
    with :ok <- Restream.ensure(household_id),
         {:ok, events} <- TaskMoves.dispatch_move(command) do
      holders = holders(household_id, events)
      renew_runs(household_id, events, holders)
      end_decided_runs(events, holders)
      lifted_check(household_id, events)
      freed_closes(household_id, events)
      outcome(events)
    end
  end

  # A completion, a drop or a release reached clears the waits on it in
  # the release manager, which reads no heads; a held approval that freed
  # is taken up here with its head read now (sunna/queue#7, #11).
  defp freed_closes(household_id, events) do
    if Enum.any?(events, &freeing?/1), do: TriageDesk.take_all_free(household_id), else: :ok
  end

  defp freeing?(%type{}) when type in [E.TaskCompleted, E.TaskDropped, E.ReleaseAwaited],
    do: true

  defp freeing?(_event), do: false

  # A new round of an activity starts its holder's count over (sunna#135;
  # task #21, 2026-12-01: 21.1, thrown back by a review, blocked out of
  # runs a minute after it was taken, its old count carried into the
  # rework). Reopened (a throwback, a release, a move to its own layer
  # included), returned to waiting behind one, blocked, failed or
  # skipped, in a run or out of one: each is a move, and the count is of
  # runs with nothing moving. The block the line itself sets for spent
  # runs is not a new round: the count is what it reports, until the
  # witness gives it back.
  defp renew_runs(household_id, events, holders) do
    renewed = Enum.flat_map(events, &renewed/1) |> Enum.uniq_by(&elem(&1, 1))

    for {task, act, moved} <- renewed, resident_id = holders[act], is_binary(resident_id) do
      Commands.work_dispatch(%Commands.RenewActivityRuns{
        actor: Actor.platform(),
        at: Clock.now(),
        id: resident_id,
        act: act,
        household: household_id,
        task: task,
        moved: moved
      })
    end

    :ok
  end

  # A review decided ends its holder's run on it at once (sunna#170), of
  # any outcome and wherever the decision is made: the decision is the
  # whole move. Before, the run went on to the end of the turn that
  # decided it, the line said it still ran the review, and its reviewer,
  # refused a finish, blocked it to close the run (task #29, 2026-12-06:
  # 29.3 left blocked once its layer opened again). A line running
  # something else is left as it is.
  defp end_decided_runs(events, holders) do
    # A waiver is a decision too (sunna#180).
    for %{__struct__: kind, act: act} <- events,
        kind in [E.ReviewDecided, E.ReviewWaived, E.StepCancelled],
        resident_id = holders[act],
        is_binary(resident_id) do
      Commands.work_dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: resident_id,
        act: act,
        moved: true
      })
    end

    :ok
  end

  defp renewed(%E.ActivityReopened{task: t, act: a}), do: [{t, a, "reopened"}]

  defp renewed(%E.ActivityBlocked{reason: "out of runs" <> _}), do: []
  defp renewed(%E.ActivityBlocked{task: t, act: a}), do: [{t, a, "blocked"}]
  defp renewed(%E.ActivityFailed{task: t, act: a}), do: [{t, a, "failed"}]
  defp renewed(%E.ActivitySkipped{task: t, act: a}), do: [{t, a, "skipped"}]

  # Later work a reopen or a move sent back to waiting (sunna#131, #132):
  # its next round is a new one.
  defp renewed(%E.ActivitiesReturned{task: t} = e),
    do: Enum.map(List.wrap(e.acts), &{t, &1, "returned to waiting"})

  # The review itself too (sunna#170): a decision of any outcome moves it,
  # in a run or out of one, and one sent back runs its next round afresh.
  defp renewed(%E.ReviewDecided{task: t} = e),
    do:
      [{t, e.act, "decided #{e.outcome}"}] ++
        Enum.map(List.wrap(e.returned), &{t, &1, "thrown back"}) ++
        Enum.map(List.wrap(e.skipped), &{t, &1, "skipped"})

  # A waived review is moved as a decided one is (sunna#180).
  defp renewed(%E.ReviewWaived{task: t, act: a}), do: [{t, a, "waived"}]

  defp renewed(%E.OutcomeChanged{task: t, activities: activities}),
    do: Enum.map(activities, &{t, Household.get(&1, :id), "outcome changed"})

  defp renewed(_event), do: []

  # Each activity's resident whose line runs it: hers, or her Claude
  # Code's handoff, which her line runs.
  defp holders(household_id, events) do
    tasks =
      events |> Enum.filter(&moves_a_holder?/1) |> Enum.map(&Map.get(&1, :task)) |> Enum.uniq()

    for n <- tasks,
        %{layers: layers} <- [Reads.task(household_id, n)],
        a <- List.flatten(layers),
        into: %{},
        do: {a.act_id, resident_of(a.assignee)}
  end

  # Only a move that renews a count or ends a run needs the task read.
  defp moves_a_holder?(%E.ReviewDecided{}), do: true
  defp moves_a_holder?(%E.ReviewWaived{}), do: true
  defp moves_a_holder?(event), do: renewed(event) != []

  defp resident_of(assignee) do
    case Rules.assignee_parse(assignee) do
      {:ok, %Assignee{kind: kind, id: id}} when kind in [:resident, :coder] -> id
      _other -> nil
    end
  end

  # An approval that lapsed is recorded, and the move it stopped is
  # refused, saying why (Scarlett's first guard).
  defp outcome(events) do
    case Enum.find(events, &match?(%E.ApprovalLapsed{}, &1)) do
      nil ->
        :ok

      lapse ->
        {:error,
         Error.new(:sunna_queue_review_required, :sunna_queue_approval_lapsed,
           detail:
             "the artifact moved from #{lapse.approved_pin} to #{lapse.head} after its review approved it; review #{lapse.act} is open again"
         )}
    end
  end

  # Up through the ports (systems/sunna/ports.md): her coder's bindings,
  # a scheduled task's steps, the work line's check and a listen's arrival
  # are the subsystems above this one's, which read it.
  defp binder, do: Ports.impl!(:queue_binder)
  defp scheduled_steps, do: Ports.impl!(:scheduled_steps)

  defp stamp_surface_layers(layers, actor) when is_list(layers) do
    Enum.map(layers, fn
      layer when is_list(layer) -> Enum.map(layer, &stamp_surface_spec(&1, actor))
      other -> other
    end)
  end

  defp stamp_surface_layers(layers, _actor), do: layers

  defp stamp_surface_spec(spec, actor) when is_map(spec) do
    spec = Map.drop(spec, ["surface_additions_by", :surface_additions_by])

    if Map.has_key?(spec, "surface_additions") or Map.has_key?(spec, :surface_additions),
      do: Map.put(spec, :surface_additions_by, Atom.to_string(actor.kind)),
      else: spec
  end

  defp stamp_surface_spec(spec, _actor), do: spec
end
