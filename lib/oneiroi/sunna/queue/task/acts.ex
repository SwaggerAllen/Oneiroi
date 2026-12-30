defmodule Oneiroi.Sunna.Queue.Task.Acts do
  @moduledoc """
  What every part of a task's aggregate (`Oneiroi.Sunna.Queue.Task`,
  sunna#136) reads: the task and an activity found and checked, an
  activity built from its spec and changed in place, the activity
  numbers, who may work or edit, what has moved past an activity and
  what goes back to waiting behind it, and a move's events followed by
  the task's completion.

  A leaf: it reads the state's fields as a map and names no part, so the
  parts can share it without an edge back to the aggregate. Where it
  needs the events folded (`completing/4`), the part passes its own fold.
  """

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Task.Guards
  alias Oneiroi.Sunna.Rules

  @spec_fields [
    :name,
    :slot,
    :type,
    :plugin,
    :assignee,
    :artifact,
    :destination,
    :action,
    :optional,
    :throwback,
    :surface_additions,
    :surface_additions_by
  ]

  @doc "The fields of an activity its spec sets, the rest being its state."
  @spec spec_fields() :: [atom()]
  def spec_fields, do: @spec_fields

  # ---- completion ----

  @doc """
  The events, then the task's completion when the events complete it;
  what that releases in other tasks is `QueueRelease`'s (sunna#125).
  Short of completion, a release step whose layer the events opened
  starts waiting on its release (sunna#161): it is active from then, and
  the platform alone settles it. `fold` is the calling part's own
  `apply/2`: every event a part completes on is its own.
  """
  @spec completing(map(), [struct()], map(), (map(), struct() -> map())) :: [struct()]
  def completing(s, events, c, fold) do
    after_s = Enum.reduce(events, s, &fold.(&2, &1))
    task = after_s.tasks[c.task]

    cond do
      # Questionable, or owing folded work: the task neither completes nor
      # reaches its release until the mark ends or the owing step's next
      # finish (sunna/queue#10).
      held_open?(task) ->
        events

      task.status == "open" and not completed?(task) and Rules.graph_complete?(task, after_s.acts) ->
        events ++ [%E.TaskCompleted{actor: c.actor, at: c.at, id: c.id, task: c.task}]

      task.status == "open" ->
        case standing_waived(after_s, task, c) do
          [] -> events ++ releases_opened(after_s, task, c)
          waived -> events ++ completing(after_s, waived, c, &fold_waived/2)
        end

      true ->
        events
    end
  end

  @doc """
  Whether a mark or owed folded work holds the task's follow-ons
  (sunna#230, sunna/queue#10), apart from its waits.
  """
  @spec held_back?(map()) :: boolean()
  def held_back?(task),
    do: is_map(Map.get(task, :mark)) or map_size(Map.get(task, :owes) || %{}) > 0

  # A wait standing holds them too, whatever its kind and whenever it was
  # set (sunna/queue#55, #57): the move's own events are recorded, and
  # the reconciliation adds what follows once the last wait clears
  # (sunna/queue#59).
  defp held_open?(task), do: held_back?(task) or waiting?(task)

  # Her later reviews waived as they become ready, under her standing
  # waiver on the task (sunna#181): a waiver may open the next layer, so
  # completion is read again after them.
  defp fold_waived(s, %E.ReviewWaived{} = e), do: waived(s, e)

  @doc """
  The reviews ready in the task's open layer that a standing waiver
  waives (sunna#181): pending, assigned to a reviewer holding one, and
  waivable (sunna#180). One event each, naming the decision it came from.
  """
  @spec standing_waived(map(), map(), map()) :: [struct()]
  def standing_waived(s, task, c) do
    waivers = Map.get(task, :waivers) || %{}

    case {map_size(waivers), Rules.graph_open_layer(task, s.acts)} do
      {0, _} ->
        []

      {_, nil} ->
        []

      {_, i} ->
        for id <- Enum.at(task.layers, i),
            %{type: "review", status: "pending"} = act <- [s.acts[id]],
            from = Map.get(waivers, act.assignee),
            is_binary(from),
            Guards.waivable(s, task, act) == :ok,
            do: standing_waiver(s, task, act, from, c)
    end
  end

  @doc "One review waived by its assignee under her standing waiver from `from` (sunna#181)."
  @spec standing_waiver(map(), map(), map(), String.t(), map()) :: struct()
  def standing_waiver(s, task, act, from, c),
    do: %E.ReviewWaived{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: task.number,
      act: act.id,
      by: act.assignee,
      from: from,
      awaiting: Guards.merge_awaited?(s, task, act),
      note: standing_words(from)
    }

  # "task" when she set it from the task itself (sunna#184).
  defp standing_words("task"), do: "Waived under her standing waiver on the task."
  defp standing_words(from), do: "Waived under the standing waiver from #{from}."

  @doc """
  A review waived (sunna#180): done with no revision pinned, or, a
  merge's review, active and waiting on its merge (sunna#118).
  """
  @spec waived(map(), struct()) :: map()
  def waived(s, %E.ReviewWaived{} = e) do
    fields = [approved_pin: nil, waived_by: e.by, waived_from: e.from]

    if e.awaiting == true,
      do: put_act(s, e.act, [status: "active", awaiting_merge: true] ++ fields),
      else: put_act(s, e.act, [status: "done"] ++ fields)
  end

  @doc "Whether the task's open layer holds a release step still pending (sunna#161, sunna/queue#57)."
  @spec release_pending?(map(), map()) :: boolean()
  def release_pending?(s, task) do
    case Rules.graph_open_layer(task, s.acts) do
      nil ->
        false

      i ->
        Enum.any?(
          Enum.at(task.layers, i),
          &match?(%{type: "release", status: "pending"}, s.acts[&1])
        )
    end
  end

  # The release steps pending in the open layer (sunna#161).
  defp releases_opened(s, task, c) do
    case Rules.graph_open_layer(task, s.acts) do
      nil ->
        []

      i ->
        for id <- Enum.at(task.layers, i),
            %{type: "release", status: "pending"} <- [s.acts[id]],
            do: %E.ReleaseAwaited{actor: c.actor, at: c.at, id: c.id, task: c.task, act: id}
    end
  end

  # ---- the task and its activities ----

  @doc "An activity as a task's layers give it, done already when imported."
  @spec activity_from(map(), pos_integer(), boolean()) :: map()
  def activity_from(spec, task, imported?) do
    %{
      id: get(spec, :id),
      task: task,
      name: get(spec, :name),
      slot: get(spec, :slot),
      type: get(spec, :type),
      # Its plugin, `key@version` (sunna/queue#27); nil on one recorded
      # before, which resolves by its type.
      plugin: get(spec, :plugin),
      assignee: get(spec, :assignee),
      artifact: get(spec, :artifact),
      destination: get(spec, :destination),
      surface_additions: get(spec, :surface_additions) || [],
      surface_additions_by: get(spec, :surface_additions_by),
      action: get(spec, :action),
      optional: get(spec, :optional) == true,
      throwback: get(spec, :throwback),
      status: if(imported?, do: "done", else: "pending"),
      imported: imported?,
      waits_on: nil,
      approved_pin: nil,
      handed_off: false,
      awaiting_merge: false,
      awaiting_release: false,
      waived_by: nil,
      waived_from: nil,
      merge_gate: nil,
      asks: get(spec, :asks),
      decision: get(spec, :decision)
    }
  end

  @doc "The state with one activity's fields set."
  @spec put_act(map(), String.t(), keyword()) :: map()
  # A handoff cleared (a reassignment, a reopen, a send-back) clears its
  # binding with it (sunna#219): the next handoff binds afresh.
  def put_act(s, id, kv) do
    kv = if kv[:handed_off] == false, do: Keyword.put(kv, :binding, nil), else: kv
    %{s | acts: Map.update!(s.acts, id, &Enum.into(kv, &1))}
  end

  @doc """
  One past the highest activity number in these layers: an id is never
  given twice in a task, a removed one's included (the task keeps the
  highest it has given, `next_k`).
  """
  @spec next_k([[String.t()]]) :: pos_integer()
  def next_k(layers) do
    layers
    |> List.flatten()
    |> Enum.map(fn id -> id |> String.split(".") |> List.last() |> String.to_integer() end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  # ---- the waits (sunna/queue#55) ----

  @doc "The tasks a task waits on now, of either kind (sunna/queue#55)."
  @spec waits(map() | nil) :: [pos_integer()]
  def waits(nil), do: []
  def waits(task), do: List.wrap(Map.get(task, :waits_on))

  @doc "Whether any wait stands on the task (sunna/queue#55)."
  @spec waiting?(map() | nil) :: boolean()
  def waiting?(task), do: waits(task) != []

  @doc """
  The words a hold for the task's waits says (sunna/queue#55): `#n`,
  several together, a spin-off named as one (`its spin-off #n`).
  """
  @spec waits_words(map()) :: String.t()
  def waits_words(task) do
    spun = List.wrap(Map.get(task, :spin_waits))

    Enum.map_join(waits(task), ", ", fn on ->
      if on in spun, do: "its spin-off ##{on}", else: "##{on}"
    end)
  end

  # ---- the completion (sunna/queue#58) ----

  @doc """
  Whether the task's completion is recorded (sunna/queue#58): folded from
  its `TaskCompleted`, cleared by a reopen.
  """
  @spec completed?(map()) :: boolean()
  def completed?(task), do: Map.get(task, :completed) == true

  @doc """
  Whether a task is over (sunna/queue#58): its completion recorded, or its
  graph complete with no wait holding the completion (a task imported
  whole, which no pass completed). A graph complete while a wait stands
  is finished with its completion held: an open task.
  """
  @spec over?(map(), map()) :: boolean()
  def over?(s, task),
    do: completed?(task) or (Rules.graph_complete?(task, s.acts) and not waiting?(task))

  @doc "The task, open and not yet complete, or the refusal."
  @spec open_task(map(), term()) :: {:ok, map()} | {:error, Error.t()}
  def open_task(s, n) do
    case s.tasks[n] do
      %{status: "open"} = task ->
        if over?(s, task),
          do: {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_task_complete)},
          else: {:ok, task}

      _none ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_task_absent)}
    end
  end

  @doc "An activity of the open task, with the task, or the refusal."
  @spec activity(map(), term(), term()) :: {:ok, map(), map()} | {:error, Error.t()}
  def activity(s, n, id) do
    with {:ok, task} <- open_task(s, n) do
      case s.acts[id] do
        %{task: ^n} = act -> {:ok, task, act}
        _none -> {:error, absent(task, id)}
      end
    end
  end

  @doc """
  The refusal of a move on an activity the task does not hold: one a
  reset removed is refused naming the reset (sunna#206), any other as
  absent.
  """
  @spec absent(map() | nil, term()) :: Error.t()
  def absent(task, id) do
    case Map.get(Map.get(task || %{}, :removed) || %{}, id) do
      words when is_binary(words) ->
        Error.new(:sunna_queue_step_cancelled, :sunna_queue_step_cancelled, named: words)

      _none ->
        Error.new(:sunna_queue_no_such_activity, :sunna_queue_activity_absent)
    end
  end

  @doc """
  Whether a task's copy of its template holds resolve-conflicts
  (sunna#198, #199 (b)): opened from, or reset onto, a template whose
  layers have the step.
  """
  @spec resolves_conflicts?(term(), term()) :: boolean()
  def resolves_conflicts?(template, layers) when is_binary(template) and is_list(layers),
    do: Enum.any?(List.flatten(layers), &(get(&1, :type) == "resolve-conflicts"))

  def resolves_conflicts?(_template, _layers), do: false

  # ---- who may ----

  @doc "The task's owner or a witness edits it."
  @spec may_edit(map(), map()) :: :ok | {:error, Error.t()}
  def may_edit(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_edit_not_yours)}
  end

  # ---- where an activity stands ----

  @doc "Ready: pending in the open layer."
  @spec ready(map(), map(), map()) :: :ok | {:error, Error.t()}
  def ready(s, task, act) do
    if Rules.graph_view(act, task, s.acts) == :ready,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_activity_not_ready)}
  end

  @doc "Live: ready or active."
  @spec live(map(), map(), map()) :: :ok | {:error, Error.t()}
  def live(s, task, act) do
    if Rules.graph_view(act, task, s.acts) in [:ready, :active],
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_activity_not_live)}
  end

  @doc "Neither done nor skipped."
  @spec unfinished(map()) :: :ok | {:error, Error.t()}
  def unfinished(act) do
    if act.status in ~w(done skipped),
      do: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_activity_finished)},
      else: :ok
  end

  @doc """
  What has moved past an activity (sunna#132): an activity in a later
  layer that finished (done) or was decided (skipped, or a review
  approved and awaiting its merge). One taken, blocked or failed has
  not: it goes back to waiting.
  """
  @spec moved_past(map(), map(), map()) :: [String.t()]
  def moved_past(s, task, act) do
    for later <- Enum.drop(task.layers, Rules.graph_layer_of(task, act.id) + 1),
        id <- later,
        past?(s.acts[id]),
        do: id
  end

  defp past?(a), do: a.status in ~w(done skipped) or Map.get(a, :awaiting_merge) == true

  @doc "The words a refusal says of what moved past."
  @spec finished_words([String.t()]) :: String.t()
  def finished_words([_one]), do: "has finished or been decided"
  def finished_words(_many), do: "have finished or been decided"

  @doc """
  Later work taken, blocked or failed, back to waiting, its runs
  starting over (sunna#131, #132, #134), or nothing.
  """
  @spec returned_after(map(), map(), map(), map()) :: [struct()]
  def returned_after(s, task, act, c) do
    acts =
      for later <- Enum.drop(task.layers, Rules.graph_layer_of(task, act.id) + 1),
          id <- later,
          s.acts[id].status in ~w(active blocked failed),
          do: id

    if acts == [],
      do: [],
      else: [
        %E.ActivitiesReturned{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          acts: acts,
          by: act.id,
          note: c.note
        }
      ]
  end

  # ---- questions (sunna#197) ----

  @doc """
  The question a reference names: its citation (`50.8/q1`) or an old
  question activity's id, its permanent alias; nil when it names none.
  """
  @spec question(map(), term()) :: map() | nil
  def question(s, ref) when is_binary(ref) do
    questions = Map.get(s, :questions) || %{}
    aliases = Map.get(s, :aliases) || %{}
    questions[ref] || questions[aliases[ref]]
  end

  def question(_s, _ref), do: nil

  @doc "The citations of the open questions attached to a step, in asking order (`Guards.open_on/2`)."
  @spec open_on(map(), String.t()) :: [String.t()]
  defdelegate open_on(s, step), to: Guards

  @doc """
  The steps with an open question attached, for the task's `asking`: a
  layer holding one cannot close (sunna#197, `QueueGraph`).
  """
  @spec asking(map()) :: [String.t()]
  def asking(s) do
    for q <- Map.values(Map.get(s, :questions) || %{}),
        q.status == "open",
        uniq: true,
        do: q.asks
  end

  @doc "A step's close waits for its own open questions (sunna#197, `Guards.close_waits/2`)."
  @spec close_waits(map(), map()) :: :ok | {:error, Error.t()}
  defdelegate close_waits(s, act), to: Guards

  # ---- words ----

  @doc "A note that may be left out, or the refusal of one too long."
  @spec optional_words(term()) :: :ok | {:error, Error.t()}
  def optional_words(nil), do: :ok

  def optional_words(text) do
    if is_binary(text) and String.length(text) <= Rules.words(),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_note_invalid)}
  end

  @doc "A spec's field, by atom or string key."
  @spec get(term(), atom()) :: term()
  def get(map, key), do: Rules.get(map, key)

  @doc "The assignee an actor is."
  @spec me(term()) :: String.t() | nil
  def me(actor), do: Rules.assignee_of_actor(actor)

  @doc "The resident whose Claude Code an assignee is, or nil."
  @spec coder_of(term()) :: String.t() | nil
  def coder_of(a), do: Rules.assignee_coder_of(a)

  @doc "The key a citation is attached under."
  @spec doc_key(String.t()) :: String.t()
  def doc_key(citation), do: Household.doc_key(citation)
end
