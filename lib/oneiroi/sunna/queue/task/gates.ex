defmodule Oneiroi.Sunna.Queue.Task.Gates do
  @moduledoc """
  The gate act on a task, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136; sunna/queue#29, #30): a review
  added or dropped, one visible, attributed act with its note, and the
  only way a task's set of reviews changes.

  - **Dropping** is a witness's alone. A decided review is refused
    (`<id> already approved; reopen it to change it`), so is one in
    front of a gated activity that is done (`<id> already ran`), and a
    waived or skipped one is out of force already. The review leaves the
    layers (an emptied layer with it) and the drop is recorded on the
    task: its id, the review, the gated activities it stood in front of,
    the actor, the note and the time.
  - **Adding** is a witness's or the task's owner's: a review layer at a
    position the actor names, or directly in front of an activity it
    guards. A gated activity in front of which it goes that is done
    refuses it (`<id> already ran; there is nothing in front of it to
    guard`); an active one returns to waiting. When it guards the
    activity a standing drop names, it ends that drop.
  - **The drop's record** (`drops` on the task, by id) is read by the
    guards in the missing review's place (`QueueTask.Guards`), carried
    from the template as the task opens (`DropsCarried`), and keeps each
    finish under it, its pin and the drop's id (`DropFinishRecorded`).
    It is never edited: only an added gate ends it.

  The gate sheet (`sheet/3`) reads each review's state and the one
  action valid now through the same checks the act refuses by
  (`drop_check/3`, `drop_actor/2`, `add_check/4`).

  Writes the task's `layers`, `next_k`, `drops` and `removed`, and the
  activities it adds or removes.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [activity_from: 3, completing: 4, me: 1, next_k: 1, spec_fields: 0]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Guards
  alias Oneiroi.Sunna.Queue.Task.Triage
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.ChangeGate]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.GateDropped, E.GateAdded, E.DropsCarried, E.DropFinishRecorded]

  # ---- execute ----

  def execute(%{} = s, %C.ChangeGate{change: "drop"} = c) do
    with {:ok, task} <- open(s, c.task),
         :ok <- drop_actor(task, c.actor),
         :ok <- note_ok(c.note),
         {:ok, review} <- review_named(s, task, c.review),
         :ok <- drop_check(s, task, review) do
      gated = guarded(s, task, review)

      layers =
        task.layers
        |> Enum.map(&List.delete(&1, review.id))
        |> Enum.reject(&(&1 == []))

      with :ok <- shape_ok(s, task, layers, gated) do
        dropped = %E.GateDropped{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          drop: drop_id(task),
          review: %{
            id: review.id,
            name: review.name,
            artifact: review.artifact,
            destination: review.destination,
            action: review.action,
            assignee: review.assignee,
            status: review.status
          },
          gated: gated,
          layers: layers,
          note: String.trim(c.note)
        }

        completing(s, [dropped], c, &apply/2)
      end
    end
  end

  def execute(%{} = s, %C.ChangeGate{change: "add"} = c) do
    with {:ok, task} <- known(s, c.task),
         :ok <- add_actor(task, c.actor),
         :ok <- note_ok(c.note),
         {:ok, position, spec} <- add_target(s, task, c),
         guarded = guarded_at(s, task, position, spec),
         :ok <- add_check(s, task, position, guarded),
         {:ok, task} <- open(s, c.task) do
      k = Map.get(task, :next_k) || next_k(task.layers)
      id = "#{task.number}.#{k}"
      spec = Map.put(spec, :id, id)
      layers = List.insert_at(task.layers, position, [id])

      ends =
        Enum.find_value(guarded, &((drop = Guards.drop_of(task, &1)) && drop && drop_key(drop)))

      with :ok <- shape_ok(s, task, layers, [], ends, Map.put(s.acts, id, spec)) do
        added = %E.GateAdded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: id,
          spec: spec,
          position: position,
          layers: layers,
          ends: ends,
          note: String.trim(c.note)
        }

        [added | returned(s, task, position, id, c)]
      end
    end
  end

  def execute(%{}, %C.ChangeGate{}),
    do:
      {:error,
       Error.new(:sunna_queue_invalid, :sunna_queue_gate_change,
         named: "a gate change is add or drop"
       )}

  # ---- apply ----

  def apply(%{} = s, %E.GateDropped{} = e) do
    rid = Rules.get(e.review, :id)

    record = %{
      id: e.drop,
      review: e.review,
      gated: List.wrap(e.gated),
      actor: e.actor,
      note: e.note,
      at: e.at,
      ended: nil,
      finishes: []
    }

    task =
      s.tasks[e.task]
      |> Map.put(:layers, e.layers)
      |> Map.put(:drops, Map.put(Map.get(s.tasks[e.task], :drops) || %{}, e.drop, record))
      |> Map.update(:removed, %{rid => removed_words(rid, e.drop)}, fn removed ->
        Map.put(removed || %{}, rid, removed_words(rid, e.drop))
      end)

    %{s | acts: Map.delete(s.acts, rid), tasks: Map.put(s.tasks, e.task, task)}
  end

  def apply(%{} = s, %E.GateAdded{} = e) do
    act = activity_from(e.spec, e.task, false)
    task = s.tasks[e.task]

    drops =
      case e.ends do
        nil ->
          Map.get(task, :drops)

        ended ->
          Map.update!(task.drops, ended, fn d ->
            %{d | ended: %{by: e.act, actor: e.actor, note: e.note, at: e.at}}
          end)
      end

    task =
      task
      |> Map.put(:layers, e.layers)
      |> Map.put(:drops, drops)
      |> Map.put(:next_k, max(Map.get(task, :next_k) || 0, next_k(e.layers)))

    %{s | acts: Map.put(s.acts, act.id, act), tasks: Map.put(s.tasks, e.task, task)}
  end

  def apply(%{} = s, %E.DropsCarried{} = e) do
    task = s.tasks[e.task]

    drops =
      for d <- List.wrap(e.drops), into: Map.get(task, :drops) || %{} do
        id = Rules.get(d, :id)

        {id,
         %{
           id: id,
           from: Rules.get(d, :from),
           review: Rules.get(d, :review),
           gated: List.wrap(Rules.get(d, :gated)),
           actor: Rules.get(d, :actor),
           note: Rules.get(d, :note),
           at: Rules.get(d, :at),
           ended: nil,
           finishes: []
         }}
      end

    %{s | tasks: Map.put(s.tasks, e.task, Map.put(task, :drops, drops))}
  end

  def apply(%{} = s, %E.DropFinishRecorded{} = e) do
    task = s.tasks[e.task]

    drops =
      Map.update!(task.drops, e.drop, fn d ->
        %{d | finishes: d.finishes ++ [%{act: e.act, pin: e.pin, at: e.at}]}
      end)

    %{s | tasks: Map.put(s.tasks, e.task, Map.put(task, :drops, drops))}
  end

  # ---- what other parts and the opening ask ----

  @doc """
  The record of a finish under a drop (sunna/queue#30): for a gated
  activity with no review in front of it and a standing drop naming it,
  the event keeping its pin with the drop's id; else none.
  """
  @spec finish_under_drop(map(), map(), map(), map()) :: [struct()]
  def finish_under_drop(s, task, act, c) do
    with true <- Rules.plugins_gated?(act),
         nil <- in_front(s, task, act),
         %{id: drop} <- Guards.drop_of(task, act.id) do
      [
        %E.DropFinishRecorded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: act.id,
          drop: drop,
          pin: c.pin
        }
      ]
    else
      _ -> []
    end
  end

  @doc """
  A template's drops carried onto a task as it opens (sunna/queue#30),
  each naming the task's activities it names, or none.
  """
  @spec carried(map(), [[map()]]) :: [struct()]
  def carried(c, layers) do
    case Rules.gates_carried(Map.get(c, :drops), layers) do
      [] ->
        []

      drops ->
        numbered =
          drops
          |> Enum.with_index(1)
          |> Enum.map(fn {d, i} -> Map.put(d, "id", "#{c.task}/drop#{i}") end)

        [%E.DropsCarried{actor: c.actor, at: c.at, id: c.id, task: c.task, drops: numbered}]
    end
  end

  @doc "The gated activities the task's standing drops name: what the shape rule excuses there."
  @spec excused(map()) :: [String.t()]
  def excused(task), do: Rules.gates_excused(Map.get(task, :drops))

  # ---- the checks, shared with the sheet ----

  @doc """
  Whether a review may be dropped as it stands (sunna/queue#29): `:ok`,
  or the refusal naming why not. Who drops is `drop_actor/2`'s.
  """
  @spec drop_check(map(), map(), map()) :: :ok | {:error, Error.t()}
  def drop_check(s, task, review) do
    ran = for id <- guarded(s, task, review), s.acts[id].status == "done", do: id

    cond do
      is_binary(Map.get(review, :waived_by)) ->
        {:error,
         Error.new(:sunna_queue_gate_drop_out_of_force, :sunna_queue_gate_drop_out_of_force,
           named:
             "#{review.id} was waived by #{review.waived_by}; its waiver stays its record, and there is nothing to drop"
         )}

      review.status == "skipped" ->
        {:error,
         Error.new(:sunna_queue_gate_drop_out_of_force, :sunna_queue_gate_drop_out_of_force_2,
           named:
             "#{review.id} was skipped; its skip stays its record, and there is nothing to drop"
         )}

      decided?(review) or held_decision?(task, review) ->
        {:error,
         Error.new(:sunna_queue_gate_drop_decided, :sunna_queue_gate_drop_decided,
           named: "#{review.id} already approved; reopen it to change it"
         )}

      ran != [] ->
        {:error,
         Error.new(:sunna_queue_gate_drop_ran, :sunna_queue_gate_drop_ran,
           named: "#{review.id} already ran"
         )}

      true ->
        :ok
    end
  end

  @doc "A drop is a witness's alone (sunna/queue#29): `:ok`, or the refusal saying how to ask him."
  @spec drop_actor(map(), map()) :: :ok | {:error, Error.t()}
  def drop_actor(_task, %{kind: :witness}), do: :ok

  def drop_actor(task, _actor),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_gate_drop_witness_only,
         named:
           "dropping a gate is the witness's alone; to have one dropped on task ##{task.number}, ask him with a queue question (queue (action: \"question\")) on your step, naming the review and why"
       )}

  @doc """
  Whether a review may go in at `position` (0-based, the layer it makes)
  in front of `guarded`, the gated activities it would guard there
  (sunna/queue#29, #30): `:ok` or the refusal.
  """
  @spec add_check(map(), map(), non_neg_integer(), [String.t()]) :: :ok | {:error, Error.t()}
  def add_check(s, task, position, guarded) do
    open = Rules.graph_open_layer(task, s.acts) || length(task.layers)
    ran = Enum.filter(guarded, &(s.acts[&1].status == "done"))

    shifted_ran =
      for id <- Enum.at(task.layers, position) || [],
          s.acts[id].status in ~w(done skipped),
          do: id

    cond do
      ran != [] ->
        {:error,
         Error.new(:sunna_queue_gate_add_ran, :sunna_queue_gate_add_ran,
           named: "#{Enum.join(ran, ", ")} already ran; there is nothing in front of it to guard"
         )}

      position < open ->
        {:error,
         Error.new(:sunna_queue_gate_add_position, :sunna_queue_gate_add_position,
           named:
             "the layers before the open one stay as they are; a gate goes in at the open layer or after it"
         )}

      position == open and shifted_ran != [] ->
        {:error,
         Error.new(:sunna_queue_gate_add_position, :sunna_queue_gate_add_shifted_ran,
           named:
             "#{Enum.join(shifted_ran, ", ")} in that layer already finished; a gate goes in after it"
         )}

      true ->
        :ok
    end
  end

  @doc "Adding a gate is a witness's or the task's owner's (sunna/queue#29)."
  @spec add_actor(map(), map()) :: :ok | {:error, Error.t()}
  def add_actor(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_gate_add_not_yours,
           named: "a gate on task ##{task.number} is added by its owner or a witness"
         )}
  end

  @doc """
  The gated activities a review stands guard for: after it, whose guard
  it is (`Rules.gates_gated_after/3`).
  """
  @spec guarded(map(), map(), map()) :: [String.t()]
  def guarded(s, task, review) do
    i = Rules.graph_layer_of(task, review.id)

    for {a, _k, _j} <- Rules.gates_gated_after(Guards.spec_layers(s, task), i, review),
        do: a.id
  end

  # ---- the gate sheet (sunna/queue#29) ----

  @doc """
  The gate sheet's server half (sunna/queue#29): for each review on the
  task, in layer order, its state, its holder and layer, what it guards
  and the one action valid now, decided by the checks the act refuses by
  (`viewer` the person reading it); the words a plugin asks shown before
  a drop saves (xenia#29); and the Dropped list, each drop offering an
  add in front of what it names. The person and note behind a decided,
  waived or skipped state are the history's, which the read adds.
  """
  @spec sheet(map(), pos_integer(), map()) :: map() | nil
  def sheet(s, number, viewer) do
    case s.tasks[number] do
      nil ->
        nil

      task ->
        reviews =
          for {layer, i} <- Enum.with_index(task.layers),
              id <- layer,
              a = s.acts[id],
              a.type == "review",
              do: entry(s, task, a, i, viewer)

        %{
          task: number,
          reviews: reviews,
          dropped: dropped(s, task, viewer),
          # Each layer a gate could go in at (1-based, the layer it makes),
          # offered or refused by the act's own checks.
          add_at:
            for p <- 0..length(task.layers) do
              %{position: p + 1, add: offer(add_offer(s, task, p, viewer))}
            end
        }
    end
  end

  defp entry(s, task, a, i, viewer) do
    guards = guarded(s, task, a)

    drop = with :ok <- drop_check(s, task, a), do: drop_actor(task, viewer)

    add = add_offer(s, task, i + 1, viewer)

    %{
      id: a.id,
      name: a.name,
      holder: a.assignee,
      layer: i + 1,
      state: state(a),
      guards: guards,
      drop: offer(drop),
      add: offer(add),
      # The words are the dropped review's own plugin's (influencer.review),
      # else those of the activity it guards, else, for the merge's own
      # review, its plugin's words for dropping the merge (sunna/queue#30).
      drop_words: Rules.gates_review_drop_words(a, Enum.map(guards, &s.acts[&1]))
    }
  end

  defp add_offer(s, task, position, viewer) do
    with :ok <- add_actor(task, viewer), do: add_check(s, task, position, [])
  end

  defp re_add(s, task, gated, viewer) do
    position =
      gated
      |> Enum.map(&Rules.graph_layer_of(task, &1))
      |> Enum.reject(&is_nil/1)
      |> Enum.min(fn -> nil end)

    with :ok <- add_actor(task, viewer),
         true <-
           is_integer(position) ||
             {:error,
              Error.new(:sunna_queue_gate_add_position, :sunna_queue_gate_add_position_2,
                named: "what it named is gone"
              )},
         do: offer(add_check(s, task, position, gated)),
         else: (refusal -> offer(refusal))
  end

  defp dropped(s, task, viewer) do
    for {_id, d} <- Enum.sort_by(Map.get(task, :drops) || %{}, &elem(&1, 0)) do
      add =
        case d.ended do
          %{} -> {:refused, "ended by #{d.ended.by}"}
          nil -> re_add(s, task, d.gated, viewer)
        end

      %{
        id: d.id,
        review: d.review,
        gated: d.gated,
        actor: d.actor,
        note: d.note,
        at: d.at,
        ended: d.ended,
        finishes: d.finishes,
        add: add
      }
    end
  end

  defp offer(:ok), do: :offered
  defp offer({:error, e}), do: {:refused, Keyword.get(List.wrap(e.details), :named) || e.meaning}

  defp state(a) do
    cond do
      is_binary(Map.get(a, :waived_by)) -> "waived"
      a.status == "skipped" -> "skipped"
      decided?(a) -> "decided"
      a.status in ~w(active listening) -> "active"
      true -> "pending"
    end
  end

  # ---- helpers ----

  # A review decided and its close held for triage (sunna/queue#7) is
  # decided all the same: its held decision never disappears through a
  # drop.
  defp held_decision?(task, review), do: is_map(Triage.held_close(task, review.id))

  defp decided?(a),
    do:
      is_binary(Map.get(a, :approved_pin)) or Map.get(a, :awaiting_merge) == true or
        a.status == "done"

  defp in_front(s, task, act), do: Guards.review_of(s, task, act)

  defp open(s, n) do
    case s.tasks[n] do
      %{status: "open"} = task ->
        if Acts.over?(s, task),
          do: {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_gate_task_complete)},
          else: {:ok, task}

      _none ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_gate_task_absent)}
    end
  end

  # A task, open or complete, so an add in front of work that already ran
  # says so (sunna/queue#30); never a dropped one.
  defp known(s, n) do
    case s.tasks[n] do
      %{status: "open"} = task -> {:ok, task}
      _none -> {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_gate_add_task_absent)}
    end
  end

  defp review_named(s, task, id) do
    case s.acts[id] do
      %{task: n, type: "review"} = a when n == task.number ->
        {:ok, a}

      %{task: n} = a when n == task.number ->
        {:error,
         Error.new(:sunna_queue_gate_not_a_review, :sunna_queue_gate_not_a_review,
           named: "#{a.id} is a #{a.type}, not a review: only a review is a gate"
         )}

      _none ->
        {:error, Rules.get(task, :removed) |> absent_words(id)}
    end
  end

  defp absent_words(removed, id) do
    case Map.get(removed || %{}, id) do
      words when is_binary(words) ->
        Error.new(:sunna_queue_step_cancelled, :sunna_queue_gate_review_removed, named: words)

      _ ->
        Error.new(:sunna_queue_no_such_activity, :sunna_queue_gate_review_absent)
    end
  end

  # Where an add goes, and the review it is (sunna/queue#29): directly in
  # front of an activity named, with that activity's artifact,
  # destination and action; or at a position, as its spec says.
  defp add_target(s, task, %{guards: guards} = c) when is_binary(guards) do
    case s.acts[guards] do
      %{task: n} = act when n == task.number ->
        review_in_front(s, task, act, c)

      _none ->
        {:error, Error.new(:sunna_queue_no_such_activity, :sunna_queue_gate_guards_absent)}
    end
  end

  defp add_target(_s, task, %{position: p} = c) when is_integer(p) and p >= 1 do
    if p <= length(task.layers) + 1 do
      with {:ok, spec} <- review_spec(c.spec, %{}), do: {:ok, p - 1, spec}
    else
      {:error,
       Error.new(:sunna_queue_gate_add_position, :sunna_queue_gate_add_position_3,
         named:
           "task ##{task.number} has #{length(task.layers)} layers; a gate goes in at 1 to #{length(task.layers) + 1}"
       )}
    end
  end

  defp add_target(_s, _task, _c),
    do:
      {:error,
       Error.new(:sunna_queue_gate_add_position, :sunna_queue_gate_add_position_4,
         named:
           "an added gate names where it goes: guards, the activity it goes in front of, or position, the layer it makes"
       )}

  defp review_in_front(s, task, act, c) do
    if Rules.plugins_guarded?(act) do
      i = Rules.graph_layer_of(task, act.id)

      spec =
        review_spec(c.spec, %{
          artifact: act.artifact,
          destination: Rules.gates_destination(act),
          action: Rules.gates_action(act),
          name: "Review before #{act.name || act.id}"
        })

      # Its guard restored where its plugin names one none stands as now
      # (xenia#29); else a plain review.
      plugin = Rules.gates_restored(Guards.spec_layers(s, task), i, act)["plugin"]

      with {:ok, spec} <- spec, do: {:ok, i, with_plugin(spec, plugin)}
    else
      {:error,
       Error.new(:sunna_queue_gate_add_unguarded, :sunna_queue_gate_add_unguarded,
         named:
           "#{act.id} declares no external action, so a gate has nothing to guard in front of it; name a position instead"
       )}
    end
  end

  defp with_plugin(spec, nil), do: spec
  defp with_plugin(spec, plugin), do: Map.put(spec, :plugin, plugin)

  defp review_spec(given, defaults) do
    given = Map.new(given || %{}, fn {k, v} -> {to_string(k), v} end)

    fields =
      defaults
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.merge(Map.take(given, ~w(name assignee throwback)))
      |> Map.merge(
        if defaults == %{}, do: Map.take(given, ~w(artifact destination action)), else: %{}
      )
      |> Map.put("type", "review")

    case Rules.spec_of(fields, "new") do
      %{name: name} = spec when is_binary(name) ->
        {:ok, spec |> Map.take(spec_fields()) |> Map.delete(:slot)}

      _ ->
        {:error,
         Error.new(:sunna_queue_gate_add_spec, :sunna_queue_gate_add_spec,
           named: "an added gate names its review: its name and its holder, as a step does"
         )}
    end
  end

  # The gated activities the review would guard once in at `position`.
  defp guarded_at(s, task, position, spec) do
    layers = List.insert_at(Guards.spec_layers(s, task), position, [spec])
    for {a, _k, _j} <- Rules.gates_gated_after(layers, position, spec), do: a.id
  end

  # Work in the layer the gate goes in front of that was taken, blocked
  # or failed goes back to waiting, its run starting over (sunna/queue#30).
  defp returned(s, task, position, by, c) do
    acts =
      for id <- Enum.at(task.layers, position) || [],
          s.acts[id].status in ~w(active blocked failed),
          do: id

    case acts do
      [] ->
        []

      acts ->
        [
          %E.ActivitiesReturned{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            acts: acts,
            by: by,
            note: c.note
          }
        ]
    end
  end

  # The shape rule (sunna/queue#28) over the layers after the act: with
  # the task's standing drops, `more` the gated activities a new drop
  # names, less the one an add ends.
  defp shape_ok(s, task, layers, more, ends \\ nil, acts \\ nil) do
    acts = acts || s.acts

    excused =
      (excused(task) ++ more) --
        if(ends, do: List.wrap(task.drops[ends].gated), else: [])

    specs =
      Enum.map(layers, fn layer ->
        Enum.map(layer, &(acts[&1] |> Map.take([:plugin | spec_fields()]) |> Map.put(:id, &1)))
      end)

    case Rules.shape_fault(specs, excused) do
      nil ->
        :ok

      {_kind, named} ->
        {:error, Error.new(:sunna_queue_shape, :sunna_queue_gate_shape, named: named)}
    end
  end

  defp drop_id(task), do: "#{task.number}/drop#{map_size(Map.get(task, :drops) || %{}) + 1}"
  defp drop_key(drop), do: drop.id

  defp removed_words(id, drop),
    do: "#{id} was dropped by the gate act (#{drop}); a decision on it is refused"

  defp note_ok(note) do
    case Rules.words_fault(note, Rules.words()) do
      nil ->
        :ok

      :blank ->
        {:error,
         Error.new(:sunna_queue_gate_note_required, :sunna_queue_gate_note_required,
           named: "a gate change carries a note saying why"
         )}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_queue_gate_note_long,
           named: Rules.too_long_words("a gate change's note", n, Rules.words())
         )}
    end
  end
end
