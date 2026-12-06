defmodule Oneiroi.Sunna.QueueTask.Layers do
  @moduledoc """
  A task's layers rearranged, a part of a task's aggregate
  (`Oneiroi.Sunna.QueueTask`, sunna#136): an edit by the task's owner or
  a witness, which keeps what started where it was and the layers before
  the open one as they were, numbers what it adds on from the highest
  given, and holds the result to the shape rule (sunna#82) and its
  builders; and one activity moved out of its layer into one of its own
  directly after it (sunna#131).

  Writes the task's `layers` and `next_k`, and the activities an edit
  adds, changes or removes.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.QueueTask.Acts,
    only: [
      activity: 3,
      activity_from: 3,
      completing: 4,
      finished_words: 1,
      get: 2,
      may_edit: 2,
      me: 1,
      moved_past: 3,
      next_k: 1,
      open_task: 2,
      returned_after: 4,
      spec_fields: 0
    ]

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueGraph, as: G
  alias Oneiroi.Sunna.QueueRules, as: R

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.EditLayers, C.MoveToOwnLayer]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.LayersEdited, E.ActivityLayerMoved]

  # ---- execute ----

  def execute(%{} = s, %C.EditLayers{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_edit(task, c.actor),
         {:ok, layers, removed} <- edited_layers(s, task, c.layers),
         :ok <- questions_placed(s, layers),
         :ok <- edited_shape_ok(layers),
         :ok <- edit_builders(changed_holders(s, layers), c.builders) do
      edited = %E.LayersEdited{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        layers: layers,
        removed: removed,
        note: c.note
      }

      completing(s, [edited], c, &apply/2)
    end
  end

  # An activity out of its layer into a new one of its own, directly
  # after it (sunna#131; the witness, 2026-12-01, task #22: a promote
  # that ran beside its draft). The owner's or a witness's, on an open
  # task, while nothing after it has finished or been decided; what was
  # taken after it goes back to waiting, and the activity itself, skipped,
  # failed, blocked or taken, opens again.
  def execute(%{} = s, %C.MoveToOwnLayer{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- own_layer_mover(task, act, c.actor),
         :ok <- own_layer_unfinished(act),
         :ok <- own_layer_no_question(s, task, act),
         :ok <- own_layer_shared(task, act),
         :ok <- own_layer_nothing_past(s, task, act),
         {:ok, layers} <- own_layers(s, task, act) do
      moved = %E.ActivityLayerMoved{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        from: G.layer_of(task, act.id),
        layers: layers,
        note: c.note
      }

      reopened =
        if act.status == "pending",
          do: [],
          else: [
            %E.ActivityReopened{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              released: false,
              note: c.note
            }
          ]

      [moved | reopened] ++ returned_after(s, task, act, c)
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.LayersEdited{} = e) do
    acts = Map.drop(s.acts, List.wrap(e.removed))

    acts =
      for layer <- e.layers, spec <- layer, into: acts do
        id = get(spec, :id)

        act =
          case acts[id] do
            nil -> activity_from(spec, e.task, false)
            old -> edited_act(old, activity_from(spec, e.task, false))
          end

        {id, act}
      end

    layers = Enum.map(e.layers, fn layer -> Enum.map(layer, &get(&1, :id)) end)
    given = next_k(layers ++ [List.wrap(e.removed)])

    %{
      s
      | acts: acts,
        tasks:
          Map.update!(s.tasks, e.task, fn t ->
            %{t | layers: layers} |> Map.put(:next_k, max(Map.get(t, :next_k) || 0, given))
          end)
    }
  end

  def apply(%{} = s, %E.ActivityLayerMoved{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &%{&1 | layers: e.layers})}

  # An edit that gives a Claude Code activity another holder starts it
  # from that holder's handoff (sunna#117).
  defp edited_act(old, new) do
    merged = Map.merge(old, Map.take(new, spec_fields()))
    if merged.assignee == old.assignee, do: merged, else: Map.put(merged, :handed_off, false)
  end

  # ---- editing a task's layers ----

  # The new arrangement, each activity whole: an existing one by its id
  # (a pending one with its changes), a new one numbered on from the
  # task's highest. What started stays put and unchanged; the layers
  # before the open one stay as they were; new and moved activities go in
  # the open layer or after it.
  defp edited_layers(s, task, given) do
    open = G.open_layer(task, s.acts) || length(task.layers)
    before = Enum.flat_map(task.layers, & &1)
    next = Map.get(task, :next_k) || next_k(task.layers)

    with {:ok, layers} <- arrange(s, task, given, next),
         ids = Enum.flat_map(layers, fn l -> Enum.map(l, & &1.id) end),
         true <- Enum.uniq(ids) == ids || :refused,
         true <- kept_in_place?(s, task, layers, open) || :refused,
         removed = before -- ids,
         true <- Enum.all?(removed, &(s.acts[&1].status == "pending")) || :refused,
         true <- throwbacks_earlier?(layers) || :throwback do
      {:ok, layers, removed}
    else
      :refused -> {:error, Error.new(:sunna_queue_edit_refused, :sunna_queue_edit_started)}
      :throwback -> {:error, Error.new(:sunna_queue_throwback_order, :sunna_queue_edit_throwback)}
      _invalid -> {:error, Error.new(:sunna_queue_invalid, :sunna_queue_edit_layers)}
    end
  end

  defp arrange(s, task, given, next) when is_list(given) and given != [] do
    {layers, _k} =
      Enum.map_reduce(given, next, fn layer, k ->
        if is_list(layer) and layer != [],
          do: Enum.map_reduce(layer, k, &arranged(s, task, &1, &2)),
          else: {[nil], k}
      end)

    flat = List.flatten(layers)

    cond do
      :started in flat -> :refused
      Enum.any?(flat, &is_nil/1) -> :invalid
      true -> {:ok, layers}
    end
  end

  defp arrange(_s, _task, _given, _next), do: :invalid

  # An entry naming an activity of this task: kept, its spec changed only
  # while it is pending; any other entry: a new activity.
  defp arranged(s, task, entry, k) do
    case is_map(entry) && get(entry, :id) do
      id when is_binary(id) ->
        case s.acts[id] do
          %{task: n} = old when n == task.number -> {changed(old, entry), k}
          _other -> {nil, k}
        end

      # One added to an open task is named by whoever adds it (sunna#90):
      # the task's own copy of its template holds the name.
      _new ->
        spec = R.spec_of(entry, "#{task.number}.#{k}")
        {spec && spec.name && spec, k + 1}
    end
  end

  defp changed(%{status: "pending"} = old, entry) do
    fields = spec_fields()
    given = Map.take(entry, fields ++ Enum.map(fields, &Atom.to_string/1))
    merged = Map.merge(Map.take(old, fields), Map.new(given, fn {k, v} -> {to_key(k), v} end))
    R.spec_of(merged, old.id)
  end

  defp changed(old, entry) do
    asked = Map.new(Map.drop(entry, [:id, "id"]), fn {k, v} -> {to_key(k), v} end)
    kept = Map.take(old, spec_fields()) |> Map.put(:id, old.id)
    # Started work is kept as it is: a change to it is refused, not read
    # as a malformed entry.
    if Enum.all?(asked, fn {k, v} -> Map.get(old, k) == v end), do: kept, else: :started
  end

  defp to_key(k) when is_atom(k), do: k
  defp to_key(k), do: Enum.find(spec_fields(), :unknown, &(Atom.to_string(&1) == k))

  # Started work in the layer it was in, and nothing new or moved before
  # the open layer.
  defp kept_in_place?(s, task, layers, open) do
    Enum.with_index(layers)
    |> Enum.all?(fn {layer, i} -> Enum.all?(layer, &placed_ok?(s, task, &1, i, open)) end) and
      Enum.take(layers, open) |> Enum.map(fn l -> Enum.map(l, & &1.id) end) ==
        Enum.take(task.layers, open)
  end

  defp placed_ok?(s, task, a, i, open) do
    case s.acts[a.id] do
      nil -> i >= open
      %{status: "pending"} -> i >= open or G.layer_of(task, a.id) == i
      _started -> G.layer_of(task, a.id) == i
    end
  end

  # A throwback names an activity in an earlier layer.
  defp throwbacks_earlier?(layers) do
    at = for {l, i} <- Enum.with_index(layers), a <- l, into: %{}, do: {a.id, i}

    Enum.all?(at, fn {id, i} ->
      a = Enum.find(Enum.at(layers, i), &(&1.id == id))
      is_nil(a.throwback) or (Map.has_key?(at, a.throwback) and at[a.throwback] < i)
    end)
  end

  defp edited_shape_ok(layers) do
    case R.shape_fault(layers) do
      nil -> :ok
      fault -> edit_shape_refusal(fault)
    end
  end

  defp edit_shape_refusal({:artifact, named}),
    do:
      {:error,
       Error.new(:sunna_queue_artifact_required, :sunna_queue_edit_artifact, named: named)}

  defp edit_shape_refusal({:review, named}),
    do: {:error, Error.new(:sunna_queue_shape, :sunna_queue_edit_shape, named: named)}

  defp edit_builders(specs, builders) do
    case R.builder_fault(specs, builders, nil) do
      nil ->
        :ok

      named ->
        {:error,
         Error.new(:sunna_queue_builder_required, :sunna_queue_edit_builder, named: named)}
    end
  end

  # What an edit gives a holder or a type: new activities, and pending
  # ones whose holder or type it changes. One it leaves as it was is not
  # its to answer for (the witness, 2026-11-27: removing #15's deliver was
  # refused for the implement beside it, held by him before #117).
  defp changed_holders(s, layers) do
    Enum.filter(List.flatten(layers), fn spec ->
      case s.acts[spec.id] do
        nil ->
          true

        old ->
          old.status == "pending" and (old.assignee != spec.assignee or old.type != spec.type)
      end
    end)
  end

  # A question sits beside the step that asks it, in that step's layer
  # (sunna#157): one is added by its own move, never by an edit, and an
  # edit keeps each in its asking step's layer.
  defp questions_placed(s, layers) do
    at = for {l, i} <- Enum.with_index(layers), a <- l, into: %{}, do: {a.id, i}
    Enum.find_value(List.flatten(layers), :ok, &question_fault(s.acts[&1.id], &1, at))
  end

  defp question_fault(nil, %{type: "question"} = a, _at),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_edit_question,
         named:
           "#{a.id} is a question: a question is added beside the step that asks it with its own move, never by an edit"
       )}

  defp question_fault(%{type: "question"}, %{type: type} = a, _at) when type != "question",
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_edit_question_type,
         named: "#{a.id} is a question and stays one"
       )}

  defp question_fault(%{type: "question", asks: asks}, a, at) do
    cond do
      at[asks] == at[a.id] ->
        nil

      is_nil(at[asks]) ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_layer_removed,
           named: "#{a.id} asks for #{asks} and sits in its layer; the edit removes #{asks}"
         )}

      true ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_layer,
           named:
             "#{a.id} asks for #{asks} and sits in its layer; the edit puts them in different layers"
         )}
    end
  end

  defp question_fault(_old, _a, _at), do: nil

  # ---- its own layer (sunna#131) ----

  # A question stays beside its asking step, and an asking step keeps its
  # open questions beside it (sunna#157).
  defp own_layer_no_question(_s, _task, %{type: "question"} = act),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_own_layer_question,
         named: "#{act.id} is a question and stays beside the step that asks it"
       )}

  defp own_layer_no_question(s, task, act) do
    open =
      for layer <- task.layers,
          id <- layer,
          q = s.acts[id],
          q.type == "question" and q.asks == act.id and q.status not in ~w(done skipped),
          do: id

    if open == [],
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_own_layer_asking,
           named:
             "#{act.id} has open questions beside it (#{Enum.join(open, ", ")}): answer or skip them first"
         )}
  end

  defp own_layer_mover(task, act, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_own_layer_not_yours,
           named:
             "only task ##{task.number}'s owner or a witness moves #{act.id} to a layer of its own"
         )}
  end

  defp own_layer_unfinished(%{status: "done"} = act),
    do:
      {:error,
       Error.new(:sunna_queue_own_layer_refused, :sunna_queue_own_layer_done,
         named: "#{act.id} is done; running finished work again is a reopen first"
       )}

  defp own_layer_unfinished(_act), do: :ok

  defp own_layer_shared(task, act) do
    if Enum.at(task.layers, G.layer_of(task, act.id)) == [act.id],
      do:
        {:error,
         Error.new(:sunna_queue_own_layer_refused, :sunna_queue_own_layer_alone,
           named: "#{act.id} is alone in its layer already"
         )},
      else: :ok
  end

  defp own_layer_nothing_past(s, task, act) do
    case moved_past(s, task, act) do
      [] ->
        :ok

      moved ->
        {:error,
         Error.new(:sunna_queue_own_layer_refused, :sunna_queue_own_layer_moved_on,
           named: "#{Enum.join(moved, ", ")} after #{act.id} #{finished_words(moved)}"
         )}
    end
  end

  # The task's layers with the activity out of its own and in a new layer
  # directly after it, held to the shape rule (sunna#82) as an edit is.
  defp own_layers(s, task, act) do
    i = G.layer_of(task, act.id)

    layers =
      task.layers
      |> List.update_at(i, &List.delete(&1, act.id))
      |> List.insert_at(i + 1, [act.id])

    specs =
      Enum.map(layers, fn layer ->
        Enum.map(layer, &(s.acts[&1] |> Map.take(spec_fields()) |> Map.put(:id, &1)))
      end)

    case R.shape_fault(specs) do
      nil ->
        {:ok, layers}

      {_kind, named} ->
        {:error, Error.new(:sunna_queue_shape, :sunna_queue_own_layer_shape, named: named)}
    end
  end
end
