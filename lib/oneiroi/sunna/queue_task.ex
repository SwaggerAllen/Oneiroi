defmodule Oneiroi.Sunna.QueueTask do
  @moduledoc """
  One house queue task (sunna#80, #124), on its own stream,
  `task-<household_id>-<number>`: the task, its layers and its
  activities. The household's aggregate (`Oneiroi.Sunna.Queue`) numbers
  it; this one opens it and holds every move on it.

  The rules are `Oneiroi.Sunna.QueueGraph`'s and `QueueRules`'; this
  module holds the state they read and the permissions:

  - an activity is worked (taken, finished, blocked, failed) by its
    assignee, the task's owner or a witness; an `unknown` one by whoever
    takes it, and a resident's Claude Code one (`claude-code:<id>`) by
    that resident, whose memories it runs on (§3), once she has handed it
    off to it (sunna#117);
  - a review is decided by its assignee alone, since the decision is the
    authorization (§6.1);
  - an activity is skipped by the task's owner, or by its assignee when
    the template declared it optional (§7), and a review standing in front
    of a live gated activity is never skipped;
  - a task is dropped by its owner or a witness.

  Scarlett's guards (her revision-3 review): a gated activity runs only on
  the pin its review approved, re-read at execution, and a head that moved
  lapses the approval (1); a task imported part-way carries no approval,
  so it cannot start at a gated layer (3); blocks refuse cycles at any
  length (4), read across the house's tasks by the caller (`waits` on
  `BlockActivity`, sunna#124). Promotion's own audience check (2) is the
  library's, run by the caller before it finishes a `promote-to-house`.

  A task's completion, or its drop, releases what waits on it in other
  tasks; that is not this stream's to write, and
  `Oneiroi.Sunna.QueueRelease` does it (`ReleaseActivity`, sunna#125).

  The state keeps the shape the household's queue had before the split,
  `tasks` (this one, by its number) and `acts` (its activities), so every
  rule reads it as it did.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Events.Restream
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueGraph, as: G
  alias Oneiroi.Sunna.QueueRules, as: R

  defstruct tasks: %{}, acts: %{}

  @outcomes ~w(approved changes declined)
  @spec_fields [
    :name,
    :slot,
    :type,
    :assignee,
    :artifact,
    :destination,
    :action,
    :optional,
    :throwback
  ]

  # ---- the task ----

  # Opened once, with the number the household gave it, checked as the
  # household checked it.
  def execute(%__MODULE__{tasks: tasks}, %C.OpenTask{} = c) when map_size(tasks) == 0 do
    n = c.task

    with true <- R.task_head_valid?(c) || R.task_head_invalid(),
         {:ok, layers} <- R.opening(c, n) do
      %E.TaskOpened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: n,
        project: c.project,
        slug: c.slug,
        title: String.trim(c.title),
        outcome: String.trim(c.outcome),
        owner: c.owner,
        index: c.index || "tasks/#{c.project}/#{c.slug}.md",
        template: c.template,
        layers: layers,
        start_layer: c.start_layer || 0,
        links: List.wrap(c.links)
      }
    end
  end

  def execute(%__MODULE__{}, %C.OpenTask{}),
    do: {:error, Error.new(:sunna_queue_task_exists, :sunna_queue_task_open_twice)}

  # What waited on another task, released by its completion (sunna#125):
  # only while it is still blocked waiting on that task; anything else is
  # nothing, so a release asked twice, or after a person moved it, writes
  # nothing.
  def execute(%__MODULE__{} = s, %C.ReleaseActivity{} = c) do
    case s.acts[c.act] do
      %{status: "blocked", waits_on: on} when on == c.of ->
        %E.ActivityReopened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          released: true,
          note: "Task ##{c.of} is complete (#{c.how}), so this is no longer blocked."
        }

      _other ->
        []
    end
  end

  def execute(%__MODULE__{} = s, %C.EditLayers{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_edit(task, c.actor),
         {:ok, layers, removed} <- edited_layers(s, task, c.layers),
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

      completing(s, [edited], c)
    end
  end

  def execute(%__MODULE__{} = s, %C.DropTask{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- owner_or_witness(task, c.actor) do
      dropped = %E.TaskDropped{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
      dropped
    end
  end

  # A task made by mistake (sunna#120): an open one dropped first (what
  # waits on it is released, sunna#125), then archived; any task not archived
  # already, the owner's or a witness's.
  def execute(%__MODULE__{} = s, %C.ArchiveTask{} = c) do
    with {:ok, task} <- archivable(s, c.task),
         :ok <- owner_or_witness(task, c.actor) do
      archived = %E.TaskArchived{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}

      if task.status == "open" do
        dropped = %E.TaskDropped{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
        [dropped, archived]
      else
        [archived]
      end
    end
  end

  # ---- activities ----

  def execute(%__MODULE__{} = s, %C.TakeActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- ready(s, task, act),
         :ok <- may_work(task, act, c.actor) do
      unless_lapsed(lapsed(s, task, act, c.head, c), fn -> taken(act, c) end)
    end
  end

  def execute(%__MODULE__{} = s, %C.FinishActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- live(s, task, act),
         :ok <- not_review(act),
         :ok <- promoted(act, c.promoted),
         :ok <- may_work(task, act, c.actor),
         :ok <- optional_words(c.note) do
      unless_lapsed(lapsed(s, task, act, c.head, c), fn -> finished(s, task, act, c) end)
    end
  end

  def execute(%__MODULE__{} = s, %C.SkipActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- unfinished(act),
         :ok <- may_skip(task, act, c.actor),
         :ok <- not_guarding(s, task, act) do
      skipped = %E.ActivitySkipped{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        note: c.note
      }

      completing(s, [skipped], c)
    end
  end

  def execute(%__MODULE__{} = s, %C.BlockActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- blockable(act),
         :ok <- may_work(task, act, c.actor),
         :ok <- reason_ok(c.reason),
         :ok <- block_ok(task, c.waits_on, c.waits) do
      # A target already complete clears the block at once (§1): the
      # release is `QueueRelease`'s (sunna#125).
      %E.ActivityBlocked{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        reason: String.trim(c.reason),
        waits_on: c.waits_on
      }
    end
  end

  def execute(%__MODULE__{} = s, %C.ReopenActivity{} = c) do
    with {:ok, task, act} <- any_activity(s, c.task, c.act),
         :ok <- may_reopen(s, task, act, c.actor) do
      reopened = %E.ActivityReopened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        released: false,
        note: c.note
      }

      # Finished work reopened sends what was taken after it back to
      # waiting (sunna#132).
      if act.status in ~w(done skipped),
        do: [reopened | returned_after(s, task, act, c)],
        else: reopened
    end
  end

  # An activity out of its layer into a new one of its own, directly
  # after it (sunna#131; the witness, 2026-12-01, task #22: a promote
  # that ran beside its draft). The owner's or a witness's, on an open
  # task, while nothing after it has finished or been decided; what was
  # taken after it goes back to waiting, and the activity itself, skipped,
  # failed, blocked or taken, opens again.
  def execute(%__MODULE__{} = s, %C.MoveToOwnLayer{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- own_layer_mover(task, act, c.actor),
         :ok <- own_layer_unfinished(act),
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

  def execute(%__MODULE__{} = s, %C.FailActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- live(s, task, act),
         :ok <- may_work(task, act, c.actor),
         :ok <- reason_ok(c.what) do
      %E.ActivityFailed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        what: String.trim(c.what)
      }
    end
  end

  def execute(%__MODULE__{} = s, %C.AssignActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- unfinished(act),
         :ok <- may_assign(task, act, c.actor),
         :ok <- assignee_ok(act, c.assignee, c.builders),
         :ok <- optional_words(c.note) do
      %E.ActivityAssigned{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        assignee: c.assignee,
        note: c.note && String.trim(c.note)
      }
    end
  end

  def execute(%__MODULE__{} = s, %C.HandOffActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- hand_off_ok(s, task, act, c.actor) do
      %E.ActivityHandedOff{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        note: c.note
      }
    end
  end

  # The pull request merged (sunna#118): at the approved head the review
  # is done; at another, what merged was never approved, and the review
  # is blocked for a person to settle.
  def execute(%__MODULE__{} = s, %C.SettleMerge{} = c) do
    with {:ok, _task, act} <- activity(s, c.task, c.act),
         :ok <- platform_only(c.actor),
         :ok <- awaiting_merge(act) do
      if is_binary(c.sha) and is_binary(act.approved_pin) and same_pin?(c.sha, act.approved_pin) do
        completing(
          s,
          [
            %E.MergeSettled{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              sha: c.sha
            }
          ],
          c
        )
      else
        %E.ActivityBlocked{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          reason:
            "the pull request merged at #{short(c.sha)}, not at #{short(act.approved_pin)}, the revision approved; reopen the review to approve what merged, or skip it",
          waits_on: nil
        }
      end
    end
  end

  def execute(%__MODULE__{} = s, %C.DecideReview{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- review(act),
         :ok <- live(s, task, act),
         :ok <- reviewer(act, c.actor),
         :ok <- outcome_ok(c.outcome),
         :ok <- seen_ok(act, c.pin, c.head) do
      decide(s, task, act, c)
    end
  end

  def execute(%__MODULE__{} = s, %C.AttachDocument{} = c) do
    citation = R.blank_nil(c.citation)
    role = R.blank_nil(c.role) || "source"

    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_attach(task, s, c.actor) do
      cond do
        not R.words?(citation, 300) or not R.words?(role, 64) or
            String.starts_with?(citation, "slot:") ->
          {:error, Error.new(:sunna_queue_invalid, :sunna_queue_attach_invalid)}

        Map.has_key?(Map.get(task, :documents, %{}), doc_key(citation)) ->
          []

        true ->
          %E.DocumentAttached{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            citation: citation,
            role: role
          }
      end
    end
  end

  def execute(%__MODULE__{} = s, %C.DetachDocument{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_attach(task, s, c.actor) do
      if Map.has_key?(Map.get(task, :documents, %{}), doc_key(to_string(c.citation))),
        do: %E.DocumentDetached{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          citation: c.citation
        },
        else:
          {:error,
           Error.new(:sunna_queue_not_attached, :sunna_queue_detach_absent,
             named:
               "#{c.citation} is not on task ##{c.task}; its documents are: " <>
                 attached_list(task)
           )}
    end
  end

  def execute(%__MODULE__{} = s, %C.FillSlot{} = c) do
    slot = "slot:#{c.slot}"

    with {:ok, task} <- open_task(s, c.task) do
      # A slot a template left open (`slot:<name>`), or a word that names
      # no citation (a task opened without a template names its document
      # so, sunna#130): either is the place the citation goes.
      held =
        for layer <- task.layers,
            id <- layer,
            s.acts[id].artifact in [slot, bare_word(c.slot)],
            do: id

      mine = me(c.actor)

      cond do
        held == [] ->
          {:error, Error.new(:sunna_queue_no_such_activity, :sunna_queue_fill_no_slot)}

        not R.words?(c.artifact, 300) or String.starts_with?(c.artifact, "slot:") ->
          {:error, Error.new(:sunna_queue_invalid, :sunna_queue_fill_invalid)}

        c.actor.kind != :witness and mine != task.owner and
            not Enum.any?(held, &(s.acts[&1].assignee == mine)) ->
          {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_fill_not_yours)}

        true ->
          %E.SlotFilled{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            slot: c.slot,
            artifact: String.trim(c.artifact),
            acts: held
          }
      end
    end
  end

  # A task's event from before the split, copied to its stream
  # (sunna#126): folded as the original.
  def apply(%__MODULE__{} = s, %Restream.Copied{} = copied),
    do: apply(s, Restream.original(copied))

  def apply(%__MODULE__{} = s, %E.TaskOpened{} = e) do
    start = e.start_layer || 0

    layers =
      Enum.map(e.layers, fn layer -> Enum.map(layer, &get(&1, :id)) end)

    acts =
      for {layer, i} <- Enum.with_index(e.layers), spec <- layer, into: s.acts do
        act = activity_from(spec, e.number, i < start)
        {act.id, act}
      end

    task = %{
      number: e.number,
      status: "open",
      layers: layers,
      owner: e.owner,
      project: e.project,
      slug: e.slug,
      next_k: next_k(layers)
    }

    %{s | tasks: Map.put(s.tasks, e.number, task), acts: acts}
  end

  def apply(%__MODULE__{} = s, %E.LayersEdited{} = e) do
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

  def apply(%__MODULE__{} = s, %E.ActivityTaken{} = e),
    do: put_act(s, e.act, status: "active", assignee: e.assignee)

  def apply(%__MODULE__{} = s, %E.ActivityDone{} = e),
    do: put_act(s, e.act, status: "done", waits_on: nil)

  def apply(%__MODULE__{} = s, %E.ActivitySkipped{} = e),
    do: put_act(s, e.act, status: "skipped", waits_on: nil)

  def apply(%__MODULE__{} = s, %E.ActivityBlocked{} = e),
    do: put_act(s, e.act, status: "blocked", waits_on: e.waits_on)

  def apply(%__MODULE__{} = s, %E.ActivityReopened{} = e),
    do:
      put_act(s, e.act,
        status: "pending",
        waits_on: nil,
        approved_pin: nil,
        handed_off: false,
        awaiting_merge: false
      )

  def apply(%__MODULE__{} = s, %E.ActivityLayerMoved{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &%{&1 | layers: e.layers})}

  def apply(%__MODULE__{} = s, %E.ActivitiesReturned{} = e),
    do:
      Enum.reduce(
        List.wrap(e.acts),
        s,
        &put_act(&2, &1, status: "pending", waits_on: nil, awaiting_merge: false)
      )

  def apply(%__MODULE__{} = s, %E.ArtifactRepointed{} = e),
    do: Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.to))

  def apply(%__MODULE__{} = s, %E.ActivityHandedOff{} = e),
    do: put_act(s, e.act, handed_off: true)

  def apply(%__MODULE__{} = s, %E.MergeAwaited{} = e),
    do: put_act(s, e.act, status: "active", approved_pin: e.pin, awaiting_merge: true)

  def apply(%__MODULE__{} = s, %E.MergeSettled{} = e),
    do: put_act(s, e.act, status: "done", awaiting_merge: false)

  def apply(%__MODULE__{} = s, %E.ActivityFailed{} = e),
    do: put_act(s, e.act, status: "failed")

  # A new holder starts from her own handoff (sunna#117).
  def apply(%__MODULE__{} = s, %E.ActivityAssigned{} = e),
    do: put_act(s, e.act, assignee: e.assignee, handed_off: false)

  def apply(%__MODULE__{} = s, %E.ReviewDecided{outcome: "approved"} = e) do
    s = put_act(s, e.act, status: "done", approved_pin: e.pin)
    Enum.reduce(List.wrap(e.skipped), s, &put_act(&2, &1, status: "skipped"))
  end

  def apply(%__MODULE__{} = s, %E.ReviewDecided{} = e) do
    s = put_act(s, e.act, status: "pending", approved_pin: nil, awaiting_merge: false)
    # A returned review's approval goes with it (sunna#114): it approved
    # a revision that has just been sent back.
    Enum.reduce(
      List.wrap(e.returned),
      s,
      # Work sent back is handed off again, with what the review asked
      # (sunna#117).
      &put_act(&2, &1, status: "pending", waits_on: nil, approved_pin: nil, handed_off: false)
    )
  end

  def apply(%__MODULE__{} = s, %E.ApprovalLapsed{} = e) do
    s
    |> put_act(e.act, status: "pending", approved_pin: nil)
    |> put_act(e.gated, status: "pending")
  end

  def apply(%__MODULE__{} = s, %E.DocumentAttached{} = e),
    do: update_docs(s, e.task, &Map.put(&1, doc_key(e.citation), e.role))

  def apply(%__MODULE__{} = s, %E.DocumentDetached{} = e),
    do: update_docs(s, e.task, &Map.delete(&1, doc_key(e.citation)))

  def apply(%__MODULE__{} = s, %E.SlotFilled{} = e),
    do: Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.artifact))

  def apply(%__MODULE__{} = s, %E.TaskCompleted{}), do: s

  def apply(%__MODULE__{} = s, %E.TaskDropped{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &%{&1 | status: "dropped"})}

  def apply(%__MODULE__{} = s, %E.TaskArchived{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &Map.put(&1, :archived, true))}

  # ---- the review's decision ----

  defp decide(s, task, act, %{outcome: "approved"} = c) do
    cond do
      slot?(act.artifact) ->
        {:error, Error.new(:sunna_queue_slot_open, :sunna_queue_decide_slot)}

      act.artifact && not R.words?(c.pin, 64) ->
        {:error, Error.new(:sunna_queue_pin_required, :sunna_queue_decide_pin)}

      true ->
        approve(s, task, act, c)
    end
  end

  defp decide(s, task, act, c) do
    target = c.return_to || act.throwback

    case returned(s, task, act, target) do
      {:ok, returned} ->
        %E.ReviewDecided{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          outcome: c.outcome,
          pin: c.pin,
          return_to: target,
          withhold: false,
          returned: returned,
          skipped: [],
          note: c.note
        }

      :error ->
        {:error, Error.new(:sunna_queue_return_required, :sunna_queue_decide_return)}
    end
  end

  defp approve(s, task, act, c) do
    skipped = if c.withhold == true, do: authorized(s, task, act), else: []

    decided = %E.ReviewDecided{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      outcome: "approved",
      pin: c.pin,
      return_to: nil,
      withhold: c.withhold == true,
      returned: [],
      skipped: skipped,
      note: c.note
    }

    if merge_awaited?(s, task, act),
      do:
        completing(
          s,
          [
            decided,
            %E.MergeAwaited{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              pin: c.pin
            }
          ],
          c
        ),
      else: completing(s, [decided], c)
  end

  # A pull request's review with no merge step after it is the merge
  # (sunna#118; the witness, 2026-11-27: "the conclusion of the pr review
  # is the merge"): approving it waits for the merge, at the pin approved.
  # A task that still has its merge step keeps it.
  defp merge_awaited?(s, task, review) do
    i = G.layer_of(task, review.id)

    review.action == "merge" and is_binary(review.artifact) and
      not Enum.any?(
        Enum.at(task.layers, i + 1) || [],
        &(s.acts[&1].type == "merge" and guards?(review, s.acts[&1]))
      )
  end

  # A merge is settled by what the platform reads off GitHub, never by a
  # person's word.
  defp platform_only(%{kind: kind}) when kind in [:job, :platform], do: :ok

  defp platform_only(_actor),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_merge_settle_not_yours)}

  defp awaiting_merge(act) do
    if Map.get(act, :awaiting_merge) == true and act.status == "active",
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_merge_not_awaited)}
  end

  defp short(sha) when is_binary(sha), do: String.slice(sha, 0, 7)
  defp short(_none), do: "an unknown head"

  # A Claude Code activity is handed off once, while it is ready, by the
  # resident whose Claude Code it is or a witness (sunna#117).
  defp hand_off_ok(s, task, act, actor) do
    hers = claude_code_of(act.assignee)

    cond do
      is_nil(hers) ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_hand_off_not_claude_code)}

      Map.get(act, :handed_off) == true ->
        {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_hand_off_done)}

      not (actor.kind == :witness or me(actor) == hers) ->
        {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_hand_off_not_yours)}

      true ->
        ready(s, task, act)
    end
  end

  # What a refusal sends back (§7): the target, an earlier activity of
  # the same task, ready again; everything finished between it and the
  # review back to waiting, and everything finished beside the review in
  # its own layer (sunna#114, the witness, 2026-11-27: a peer review
  # sharing the final review's layer kept its approval of the text sent
  # back). The review itself opens again (a new review, the refused one
  # kept in history).
  defp returned(_s, _task, _act, nil), do: :error

  defp returned(s, task, act, target) do
    from = G.layer_of(task, target)
    to = G.layer_of(task, act.id)

    if is_integer(from) and from < to do
      between =
        for i <- (from + 1)..to//1,
            id <- Enum.at(task.layers, i),
            id != act.id,
            s.acts[id].status in ~w(done skipped),
            do: id

      {:ok, [target | between]}
    else
      :error
    end
  end

  # The gated activities a review authorizes (§6.1): in the layer after
  # it, of its artifact, destination and action, still standing.
  defp authorized(s, task, review) do
    i = G.layer_of(task, review.id)

    for id <- Enum.at(task.layers, i + 1) || [],
        a = s.acts[id],
        a.type in G.guarded_types(),
        a.status not in ~w(done skipped),
        guards?(review, a),
        do: id
  end

  defp guards?(review, gated),
    do:
      review.artifact == gated.artifact and review.destination == gated.destination and
        review.action == gated.type

  # The approving review in front of a gated activity, or nil.
  defp review_of(s, task, act) do
    case G.layer_of(task, act.id) do
      i when is_integer(i) and i > 0 ->
        task.layers
        |> Enum.at(i - 1)
        |> Enum.map(&s.acts[&1])
        |> Enum.find(&(&1.type == "review" and guards?(&1, act)))

      _first ->
        nil
    end
  end

  # Scarlett's first guard: a head that moved past the approved pin
  # lapses the approval, at the moment of execution.
  defp lapsed(s, task, act, head, c) do
    with true <- act.type in G.guarded_types(),
         %{approved_pin: approved} = review when is_binary(approved) <- review_of(s, task, act),
         true <- is_binary(head) and not same_pin?(head, approved) do
      %E.ApprovalLapsed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: task.number,
        act: review.id,
        gated: act.id,
        approved_pin: approved,
        head: head
      }
    else
      _ -> nil
    end
  end

  # The move itself, unless the approval it rests on has lapsed: then the
  # lapse is the event instead.
  defp unless_lapsed(nil, move), do: move.()
  defp unless_lapsed(lapse, _move), do: lapse

  defp taken(act, c) do
    assignee = if Assignee.unknown?(act.assignee), do: me(c.actor), else: act.assignee

    %E.ActivityTaken{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      assignee: assignee
    }
  end

  defp finished(s, task, act, c) do
    with :ok <- pin_ok(s, task, act, c.pin) do
      done = %E.ActivityDone{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        pin: c.pin,
        result: c.promoted || c.result,
        note: c.note && String.trim(c.note)
      }

      completing(s, [done | repointed(s, task, act, c)], c)
    end
  end

  # A promotion finished repoints the later activities on the document it
  # shared to the house copy (sunna#133): what follows a promotion works
  # on what the house holds. Finished work keeps what it worked on.
  defp repointed(s, task, %{type: "promote-to-house"} = act, %{cited: cited} = c)
       when is_binary(cited) and cited != "" do
    i = G.layer_of(task, act.id)
    shared = same_document(act.artifact)

    acts =
      for later <- Enum.drop(task.layers, i + 1),
          id <- later,
          a = s.acts[id],
          a.status not in ~w(done skipped),
          is_binary(a.artifact),
          a.artifact != cited,
          same_document(a.artifact) == shared,
          do: id

    if acts == [] or is_nil(shared),
      do: [],
      else: [
        %E.ArtifactRepointed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: act.id,
          from: act.artifact,
          to: cited,
          acts: acts
        }
      ]
  end

  defp repointed(_s, _task, _act, _c), do: []

  # The document an artifact names, its pin aside: a citation or a word
  # alike (`design` and `design.md` are one, as citations resolve).
  defp same_document(artifact) when is_binary(artifact) do
    if String.starts_with?(artifact, "slot:"), do: nil, else: doc_key(artifact)
  end

  defp same_document(_none), do: nil

  # A gated activity is done on the revision its review approved, named.
  defp pin_ok(s, task, act, pin) do
    cond do
      act.type in G.gated_types() ->
        approved_pin_ok(review_of(s, task, act), pin)

      # A promotion with a review in front of it is done on the revision
      # that review approved; with none, or none approving, on any (sunna#105).
      act.type in G.guarded_types() ->
        case review_of(s, task, act) do
          %{approved_pin: approved} = review when is_binary(approved) ->
            approved_pin_ok(review, pin)

          _no_review ->
            :ok
        end

      true ->
        :ok
    end
  end

  defp approved_pin_ok(%{approved_pin: approved}, pin) when is_binary(approved) do
    if is_binary(pin) and same_pin?(pin, approved),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_pin_mismatch, :sunna_queue_finish_pin)}
  end

  defp approved_pin_ok(_unapproved, _pin),
    do: {:error, Error.new(:sunna_queue_review_required, :sunna_queue_finish_unreviewed)}

  # The reviewer approves what was in front of them: a head read now that
  # differs from the pin they saw means the artifact changed as they read.
  defp seen_ok(_act, _pin, nil), do: :ok
  defp seen_ok(%{artifact: nil}, _pin, _head), do: :ok

  defp seen_ok(_act, pin, head) do
    if is_binary(pin) and same_pin?(pin, head),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_changed_while_read, :sunna_queue_decide_moved)}
  end

  # A short sha and the full one are one revision.
  defp same_pin?(a, b),
    do: String.starts_with?(a, b) or String.starts_with?(b, a)

  # ---- completion and release ----

  # The events, then the task's completion when the events complete it;
  # what that releases in other tasks is `QueueRelease`'s (sunna#125).
  defp completing(s, events, c) do
    after_s = follow(s, events)
    task = after_s.tasks[c.task]

    if task.status == "open" and G.complete?(task, after_s.acts),
      do: events ++ [%E.TaskCompleted{actor: c.actor, at: c.at, id: c.id, task: c.task}],
      else: events
  end

  defp follow(s, events), do: Enum.reduce(events, s, &apply(&2, &1))

  defp edit_shape_refusal({:artifact, named}),
    do:
      {:error,
       Error.new(:sunna_queue_artifact_required, :sunna_queue_edit_artifact, named: named)}

  defp edit_shape_refusal({:review, named}),
    do: {:error, Error.new(:sunna_queue_shape, :sunna_queue_edit_shape, named: named)}

  defp attached_list(task) do
    case Map.keys(Map.get(task, :documents, %{})) do
      [] -> "none"
      keys -> Enum.join(Enum.sort(keys), ", ")
    end
  end

  defp edit_builders(specs, builders) do
    case R.builder_fault(specs, builders, nil) do
      nil ->
        :ok

      named ->
        {:error,
         Error.new(:sunna_queue_builder_required, :sunna_queue_edit_builder, named: named)}
    end
  end

  # A template's steps as their holders stand: a role is no holder yet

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

  # A task's layers as given, each activity numbered `<task>.<k>`, a

  defp activity_from(spec, task, imported?) do
    %{
      id: get(spec, :id),
      task: task,
      name: get(spec, :name),
      slot: get(spec, :slot),
      type: get(spec, :type),
      assignee: get(spec, :assignee),
      artifact: get(spec, :artifact),
      destination: get(spec, :destination),
      action: get(spec, :action),
      optional: get(spec, :optional) == true,
      throwback: get(spec, :throwback),
      status: if(imported?, do: "done", else: "pending"),
      imported: imported?,
      waits_on: nil,
      approved_pin: nil,
      handed_off: false,
      awaiting_merge: false
    }
  end

  # An edit that gives a Claude Code activity another holder starts it
  # from that holder's handoff (sunna#117).
  defp edited_act(old, new) do
    merged = Map.merge(old, Map.take(new, @spec_fields))
    if merged.assignee == old.assignee, do: merged, else: Map.put(merged, :handed_off, false)
  end

  defp put_act(s, id, kv), do: %{s | acts: Map.update!(s.acts, id, &Enum.into(kv, &1))}

  defp archivable(s, n) do
    case s.tasks[n] do
      nil -> {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_archive_absent)}
      %{archived: true} -> {:error, Error.new(:sunna_queue_archived, :sunna_queue_archive_twice)}
      task -> {:ok, task}
    end
  end

  defp open_task(s, n) do
    case s.tasks[n] do
      %{status: "open"} = task ->
        if G.complete?(task, s.acts),
          do: {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_task_complete)},
          else: {:ok, task}

      _none ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_task_absent)}
    end
  end

  defp activity(s, n, id) do
    with {:ok, task} <- open_task(s, n) do
      case s.acts[id] do
        %{task: ^n} = act -> {:ok, task, act}
        _none -> {:error, Error.new(:sunna_queue_no_such_activity, :sunna_queue_activity_absent)}
      end
    end
  end

  # A task's activity whether the task is open or complete (a finished
  # activity reopened can reopen its task, sunna#116); never a dropped one.
  defp any_activity(s, n, id) do
    case {s.tasks[n], s.acts[id]} do
      {%{status: "dropped"}, _act} ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_task_dropped)}

      {%{} = task, %{task: ^n} = act} ->
        {:ok, task, act}

      {nil, _act} ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_reopen_task_absent)}

      _none ->
        {:error, Error.new(:sunna_queue_no_such_activity, :sunna_queue_reopen_act_absent)}
    end
  end

  # Stuck work (blocked or failed) reopens for whoever may work it. A
  # finished one (done or skipped) reopens for a witness or the task's
  # owner, and only while nothing after it has moved (sunna#116, the
  # witness, 2026-11-27: he finished 15.6 meaning to reassign it): undoing
  # it must not leave later work resting on undone work.
  defp may_reopen(s, task, act, actor) do
    cond do
      act.status in ~w(blocked failed) ->
        may_work(task, act, actor)

      act.status in ~w(done skipped) ->
        with :ok <- may_edit(task, actor), do: nothing_past(s, task, act)

      true ->
        {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_reopen_not_stuck)}
    end
  end

  # Nothing after it has moved past it (sunna#116, #132), or the refusal
  # naming what has.
  defp nothing_past(s, task, act) do
    case moved_past(s, task, act) do
      [] ->
        :ok

      moved ->
        {:error,
         Error.new(:sunna_queue_not_ready, :sunna_queue_reopen_moved_on,
           moved: moved,
           named: "#{Enum.join(moved, ", ")} after #{act.id} #{finished_words(moved)}"
         )}
    end
  end

  # What has moved past an activity (sunna#132): an activity in a later
  # layer that finished (done) or was decided (skipped, or a review
  # approved and awaiting its merge). One taken, blocked or failed has
  # not: it goes back to waiting.
  defp moved_past(s, task, act) do
    for later <- Enum.drop(task.layers, G.layer_of(task, act.id) + 1),
        id <- later,
        past?(s.acts[id]),
        do: id
  end

  defp past?(a), do: a.status in ~w(done skipped) or Map.get(a, :awaiting_merge) == true

  defp finished_words([_one]), do: "has finished or been decided"
  defp finished_words(_many), do: "have finished or been decided"

  # Later work taken, blocked or failed, back to waiting, its runs
  # starting over (sunna#131, #132, #134), or nothing.
  defp returned_after(s, task, act, c) do
    acts =
      for later <- Enum.drop(task.layers, G.layer_of(task, act.id) + 1),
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

  # ---- its own layer (sunna#131) ----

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
        Enum.map(layer, &(s.acts[&1] |> Map.take(@spec_fields) |> Map.put(:id, &1)))
      end)

    case R.shape_fault(specs) do
      nil ->
        {:ok, layers}

      {_kind, named} ->
        {:error, Error.new(:sunna_queue_shape, :sunna_queue_own_layer_shape, named: named)}
    end
  end

  # Ready: pending in the open layer.
  defp ready(s, task, act) do
    if G.view(act, task, s.acts) == :ready,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_activity_not_ready)}
  end

  # Live: ready or active.
  defp live(s, task, act) do
    if G.view(act, task, s.acts) in [:ready, :active],
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_activity_not_live)}
  end

  defp unfinished(act) do
    if act.status in ~w(done skipped),
      do: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_activity_finished)},
      else: :ok
  end

  defp blockable(act) do
    if act.status in ~w(pending active),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_block_not_live)}
  end

  defp not_review(%{type: "review"}),
    do: {:error, Error.new(:sunna_queue_review_decides, :sunna_queue_finish_review)}

  defp not_review(_act), do: :ok

  # Scarlett's second guard: a promotion to the house is finished only by
  # the promotion, which runs the library's audience check on its own.
  defp promoted(%{type: "promote-to-house"}, copy) do
    if R.words?(copy, 300),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_promote_by_promotion, :sunna_queue_finish_promote)}
  end

  defp promoted(_act, _copy), do: :ok

  defp review(%{type: "review"}), do: :ok

  defp review(_act),
    do: {:error, Error.new(:sunna_queue_not_a_review, :sunna_queue_decide_not_review)}

  defp reviewer(act, actor) do
    if act.assignee == me(actor),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_decide_not_reviewer)}
  end

  defp outcome_ok(outcome) when outcome in @outcomes, do: :ok

  defp outcome_ok(_other),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_decide_outcome)}

  defp may_work(task, act, actor) do
    mine = me(actor)

    if actor.kind == :witness or work_line?(actor) or member_may_work?(task, act, mine),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_activity_not_yours)}
  end

  # Her work line's own job (sunna#109): it fails the activity a stop
  # ended, on her behalf, its actor saying it was the line, not she.
  defp work_line?(%{kind: :job, id: "sunna_work"}), do: true
  defp work_line?(_actor), do: false

  defp member_may_work?(_task, _act, nil), do: false

  defp member_may_work?(task, act, mine) do
    mine in [act.assignee, task.owner] or Assignee.unknown?(act.assignee) or
      (not is_nil(mine) and mine == claude_code_of(act.assignee))
  end

  # The task's owner, a witness (sunna#115, the witness, 2026-11-27: he
  # could work an activity but never skip one), or an optional
  # activity's assignee. A review guarding the next layer stays unskipped
  # whoever asks (sunna#82).
  defp may_skip(task, act, actor) do
    mine = me(actor)

    cond do
      actor.kind == :witness -> :ok
      not is_nil(mine) and mine == task.owner -> :ok
      act.optional and not is_nil(mine) and mine == act.assignee -> :ok
      true -> {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_skip_not_yours)}
    end
  end

  defp may_assign(task, act, actor) do
    mine = me(actor)

    if actor.kind == :witness or (not is_nil(mine) and mine in [task.owner, act.assignee]),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_assign_not_yours)}
  end

  defp assignee_ok(act, assignee, builders) do
    cond do
      not assignee?(assignee) ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_assign_assignee)}

      not R.builder_ok?(act.type, assignee, builders) ->
        {:error, Error.new(:sunna_queue_builder_required, :sunna_queue_assign_builder)}

      true ->
        :ok
    end
  end

  # ---- editing a task's layers ----

  # A task's documents are changed by its owner, the witness, or anyone
  # holding one of its activities (sunna#91).
  defp may_attach(task, s, actor) do
    mine = me(actor)

    held? =
      Enum.any?(List.flatten(task.layers), fn id ->
        get(Map.get(s.acts, id, %{}), :assignee) == mine
      end)

    if actor.kind == :witness or mine == task.owner or held?,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_attach_not_yours)}
  end

  defp update_docs(s, n, fun),
    do: %{
      s
      | tasks:
          Map.update!(s.tasks, n, &Map.put(&1, :documents, fun.(Map.get(&1, :documents, %{}))))
    }

  defp may_edit(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_edit_not_yours)}
  end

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
    merged =
      Map.merge(
        Map.take(old, @spec_fields),
        Map.new(Map.take(entry, @spec_fields ++ Enum.map(@spec_fields, &Atom.to_string/1)), fn {k,
                                                                                                v} ->
          {to_key(k), v}
        end)
      )

    R.spec_of(merged, old.id)
  end

  defp changed(old, entry) do
    asked = Map.new(Map.drop(entry, [:id, "id"]), fn {k, v} -> {to_key(k), v} end)
    kept = Map.take(old, @spec_fields) |> Map.put(:id, old.id)
    # Started work is kept as it is: a change to it is refused, not read
    # as a malformed entry.
    if Enum.all?(asked, fn {k, v} -> Map.get(old, k) == v end), do: kept, else: :started
  end

  defp to_key(k) when is_atom(k), do: k
  defp to_key(k), do: Enum.find(@spec_fields, :unknown, &(Atom.to_string(&1) == k))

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

  # One past the highest activity number in these layers: an id is never
  # given twice in a task, a removed one's included (the task keeps the
  # highest it has given, `next_k`).
  defp next_k(layers) do
    layers
    |> List.flatten()
    |> Enum.map(fn id -> id |> String.split(".") |> List.last() |> String.to_integer() end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(1)
  end

  defp edited_shape_ok(layers) do
    case R.shape_fault(layers) do
      nil -> :ok
      fault -> edit_shape_refusal(fault)
    end
  end

  defp owner_or_witness(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_drop_not_yours)}
  end

  # A review standing in front of a gated activity still to run is never
  # skipped (§7): skip the gated activity first, or approve it.
  defp not_guarding(s, task, %{type: "review"} = act) do
    if authorized(s, task, act) == [],
      do: :ok,
      else: {:error, Error.new(:sunna_queue_review_required, :sunna_queue_skip_review)}
  end

  defp not_guarding(_s, _task, _act), do: :ok

  # A block waiting on another task, read against the house's waits as
  # the caller read them (sunna#124): `waits` is `%{known: [n], waits:
  # %{n => [m]}}`.
  defp block_ok(_task, nil, _waits), do: :ok

  defp block_ok(task, waits_on, %{known: known, waits: waits}) when is_integer(waits_on) do
    case G.block_verdict(known, waits, task.number, waits_on) do
      :ok -> :ok
      :self -> {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_self)}
      :cycle -> {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_cycle)}
      :no_such_task -> {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_missing)}
    end
  end

  defp block_ok(_task, _other, _waits),
    do: {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_not_a_task)}

  defp reason_ok(text) do
    if R.words?(text, 500),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_reason_invalid)}
  end

  defp optional_words(nil), do: :ok

  defp optional_words(text) do
    if is_binary(text) and String.length(text) <= R.words(),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_note_invalid)}
  end

  defp slot?(artifact), do: is_binary(artifact) and String.starts_with?(artifact, "slot:")

  defp get(map, key), do: R.get(map, key)

  # A slot's name as the bare word an untemplated activity carries; nil
  # for anything that could be a citation.
  defp bare_word(word) when is_binary(word) do
    if String.contains?(word, [":", "/", "@"]), do: nil, else: word
  end

  defp bare_word(_word), do: nil
  defp me(actor), do: Assignee.of_actor(actor)
  defp claude_code_of(a), do: Assignee.claude_code_of(a)
  defp assignee?(a), do: Assignee.valid?(a)
  defp doc_key(citation), do: Queue.doc_key(citation)
end
