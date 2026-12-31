defmodule Oneiroi.Sunna.Queue.Projector do
  @moduledoc """
  Folds the house queue (sunna#80) into its rows: projects, tasks,
  activities, each activity's history, questions (sunna#197), templates
  and the queue's state. An old event naming an old question activity
  folds onto its question, never onto an activity row.
  After every change to a task its activities' `view` (ready, waiting,
  or their own status) and the task's open layer are read again off the
  rows by `Oneiroi.Sunna.Rules.Graph`, so the screens filter on a column
  and never recompute the layers.
  """
  use Oneiroi.Projection, name: "sunna_queue"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Task.Marks
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.HistoryReplay
  alias Oneiroi.Sunna.Store.Queue, as: S

  @doc "Operator replay of this writer's history for a household (sunna/queue#50)."
  def replay_history(h) do
    if Oneiroi.Gaia.household_members(h) == [],
      do: raise(ArgumentError, "a house queue is required")

    HistoryReplay.run(h, :queue, &source?(&1, h), &handle/2)
  end

  defp source?(%{data: %Events.Restream.Copied{}}, _), do: false

  defp source?(%{data: %Events.CheckinRunChanged{household: h}, stream_uuid: "work-" <> _}, h),
    do: true

  defp source?(%{stream_uuid: stream}, h),
    do: stream == "queue-" <> h or String.starts_with?(stream, "task-#{h}-")

  # A handoff cleared clears its binding with it (sunna#219).
  @unbound [
    binding_state: nil,
    binding_session_key: nil,
    binding_runtime: nil,
    binding_title: nil,
    binding_since: nil,
    binding_attempt_id: nil,
    binding_letters: []
  ]

  fold(%Oneiroi.Sunna.Events.CheckinRunChanged{} = e, _metadata, fn multi ->
    words =
      Enum.join(
        Enum.reject(
          ["Run #{e.run_id}", e.turn && "turn #{e.turn}", e.action, e.reason],
          &is_nil/1
        ),
        ", "
      )

    history(multi, %{e | id: e.household}, e.act, "run " <> e.action, nil, nil, words)
  end)

  fold(%E.ProjectOpened{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :project,
      %S.Project{
        household_id: e.id,
        slug: e.slug,
        name: e.name,
        owner: e.owner,
        status: "open",
        opened_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :slug]
    )
  end)

  fold(%E.ProjectClosed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :project,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(p in S.Project, where: p.household_id == ^e.id and p.slug == ^e.slug),
      set: [status: "closed", closed_at: e.at, note: e.note]
    )
  end)

  fold(%E.TemplateDefined{} = e, _metadata, fn multi ->
    set = [
      title: e.title,
      # Its drops beside its layers (sunna/queue#30), carried onto each
      # task opened from it.
      layers: %{"layers" => stringify(e.layers), "drops" => stringify_keys(e.drops || [])},
      defined_by: who(e.actor),
      defined_at: e.at
    ]

    # Its version counts its definitions (sunna#90): a task records the
    # version it was opened from.
    Multi.insert(
      multi,
      :template,
      struct(S.Template, [household_id: e.id, name: e.name, version: 1] ++ set),
      on_conflict: [set: set, inc: [version: 1]],
      conflict_target: [:household_id, :name]
    )
  end)

  # A witness's notice on a task (sunna#189, #190): once a witness and
  # post or line.
  fold(%E.WitnessNoticed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :notice,
      %S.Notice{
        household_id: e.id,
        task: e.task,
        account_id: e.account,
        ref: e.ref,
        kind: e.kind,
        about: e.about || %{},
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :task, :account_id, :ref]
    )
  end)

  fold(%E.TaskOpened{} = e, _metadata, fn multi ->
    start = e.start_layer || 0

    rows =
      for {layer, i} <- Enum.with_index(e.layers),
          {spec, j} <- Enum.with_index(layer) do
        imported = i < start

        %{
          household_id: e.id,
          act_id: Household.get(spec, :id),
          task: e.number,
          layer: i,
          position: j,
          name: Household.get(spec, :name),
          slot: Household.get(spec, :slot),
          type: Household.get(spec, :type),
          plugin: Household.get(spec, :plugin),
          settings: Rules.step_settings(e.settings, Household.get(spec, :id)),
          assignee: coder(Household.get(spec, :assignee)),
          status: if(imported, do: "done", else: "pending"),
          view: if(imported, do: "done", else: "waiting"),
          artifact: Household.get(spec, :artifact),
          destination: Household.get(spec, :destination),
          surface_additions: Household.get(spec, :surface_additions) || [],
          surface_additions_by: Household.get(spec, :surface_additions_by),
          action: Household.get(spec, :action),
          optional: Household.get(spec, :optional) == true,
          throwback: Household.get(spec, :throwback),
          imported: imported,
          updated_at: e.at
        }
      end

    multi
    |> Multi.insert(
      :task,
      %S.Task{
        household_id: e.id,
        number: e.number,
        project: e.project,
        slug: e.slug,
        title: e.title,
        outcome: e.outcome,
        owner: e.owner,
        index_doc: e.index,
        checkin: e.checkin,
        # Its timing and what opened it when no person did (sunna/queue#36).
        timing: e.timing,
        opened_from: e.opened_by,
        # A delegated session's fire, frozen, and its record to come
        # (sunna#264, seshat#194); its entry opened open by the fire.
        session: session_row(e.session),
        open: not is_nil(e.session),
        template: e.template,
        links: List.wrap(e.links),
        source_task: source(e, :task),
        source_act: source(e, :act),
        resolve_conflicts: resolves_conflicts?(e.template, e.layers),
        status: "open",
        opened_by: who(e.actor),
        opened_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :number]
    )
    |> Multi.insert_all(:acts, S.Activity, rows,
      on_conflict: :nothing,
      conflict_target: [:household_id, :act_id]
    )
    |> Multi.run(:template_version, fn repo, _ ->
      # The version on the event's own record (sunna#90, #205); an event
      # from before it carried none reads the template's version as it
      # opened, as it always did.
      version = e.template_version || (e.template && template_version(repo, e))

      {:ok,
       repo.update_all(
         # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
         from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.number),
         set: [template_version: version]
       )}
    end)
    # Its links are its first documents, sources (sunna#91).
    |> Multi.insert_all(
      :documents,
      S.Document,
      for link <- Enum.uniq_by(List.wrap(e.links), &Household.doc_key/1) do
        %{
          household_id: e.id,
          task: e.number,
          key: Household.doc_key(link),
          citation: link,
          role: "source",
          attached_by: who(e.actor),
          attached_at: e.at
        }
      end,
      on_conflict: :nothing,
      conflict_target: [:household_id, :task, :key]
    )
    |> history(e, nil, "opened", nil, nil, opened_note(start, e))
    |> refresh(e.id, e.number, e.at)
    |> Backlog.board_projection_refresh(e, "task opened")
  end)

  fold(%E.ActivityTaken{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, status: "active", assignee: coder(e.assignee))
      |> history(e, e.act, "taken", nil, nil, nil)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.ActivityDone{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        status: "done",
        waits_on: nil,
        reason: nil,
        pin: e.pin,
        result: e.result,
        note: e.note
      )
      |> history(e, e.act, "done", nil, e.pin, e.note)
      |> new_head(e)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.ActivitySkipped{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        status: "skipped",
        waits_on: nil,
        reason: nil,
        note: e.note,
        nothing_to_do: e.nothing_to_do
      )
      |> history(e, e.act, "skipped", nil, nil, e.note)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.ActivityBlocked{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, status: "blocked", waits_on: e.waits_on, reason: e.reason, block_source: e.source)
      |> history(e, e.act, "blocked", nil, nil, e.reason)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  # Her step set listening (sunna#216): its status, one row for the
  # listen, and a line in its history naming what it waits for and until
  # when.
  fold(%E.ActivityListening{} = e, _metadata, fn multi ->
    events = Enum.map(List.wrap(e.events), &stringify_spec/1)

    on_activity(multi, e, fn multi ->
      multi
      |> act(e, status: "listening")
      |> Multi.insert(
        :listen,
        %S.Listen{
          household_id: e.id,
          listen_id: e.listen,
          task: e.task,
          act_id: e.act,
          resident_id: e.resident,
          events: events,
          started_at: e.at,
          deadline_at: e.deadline_at
        },
        on_conflict: :nothing,
        conflict_target: [:household_id, :listen_id]
      )
      |> history(e, e.act, "listening", nil, nil, listening_note(events, e.deadline_at))
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  # A listen's one end (sunna#216): the step active again, the row
  # closed with its cause. A deadline's block is its own event after it.
  fold(%E.ListenEnded{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, status: "active")
      |> Multi.update_all(
        :listen_ended,
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(l in S.Listen,
          where: l.household_id == ^e.id and l.listen_id == ^e.listen and is_nil(l.ended_at)
        ),
        set: [ended_at: e.at, cause: e.cause, letter: e.letter]
      )
      |> history(e, e.act, "listen ended", e.cause, nil, ended_note(e))
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.ActivityReopened{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        status: "pending",
        waits_on: nil,
        reason: nil,
        approved_pin: nil,
        handed_off: false,
        awaiting_merge: false,
        awaiting_release: false,
        waived_by: nil,
        waived_from: nil,
        nothing_to_do: nil,
        note: e.note
      )
      # A finished activity reopened reopens a completed task (sunna#116).
      |> Multi.update_all(
        :reopened_task,
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(t in S.Task,
          where: t.household_id == ^e.id and t.number == ^e.task and t.status == "complete"
        ),
        set: [status: "open", completed_at: nil]
      )
      |> Backlog.board_projection_refresh(e, "task reopened")
      |> history(e, e.act, if(e.released, do: "released", else: "reopened"), nil, nil, e.note)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  # An activity moved to a layer of its own (sunna#131): every row of the
  # task at its layer and place after the move, then the views read again.
  fold(%E.ActivityLayerMoved{} = e, _metadata, fn multi ->
    placed =
      for {layer, i} <- Enum.with_index(e.layers),
          {id, j} <- Enum.with_index(layer),
          do: {id, i, j}

    placed
    |> Enum.reduce(multi, fn {id, i, j}, multi ->
      Multi.update_all(
        multi,
        {:placed, id},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^id),
        set: [layer: i, position: j, updated_at: e.at]
      )
    end)
    |> history(e, e.act, "moved to its own layer", nil, nil, e.note)
    |> refresh(e.id, e.task, e.at)
  end)

  # The gate act (sunna/queue#29): a review dropped, its row gone and the
  # rest at their new layers; one line on the history naming the act.
  fold(%E.GateDropped{} = e, _metadata, fn multi ->
    rid = Household.get(e.review, :id)

    multi
    |> Multi.delete_all(
      :gate_dropped,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^rid)
    )
    |> relayer(e)
    |> history(
      e,
      rid,
      "gate dropped",
      e.drop,
      nil,
      Rules.gates_act_words(e.actor, "drop", rid, e.note)
    )
    |> refresh(e.id, e.task, e.at)
  end)

  # A review added by the gate act: its row, the rest at their new layers.
  fold(%E.GateAdded{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:gate_added, fn repo, _ -> place(repo, e, e.spec, e.position, 0) end)
    |> relayer(e)
    |> history(
      e,
      e.act,
      "gate added",
      e.ends,
      nil,
      Rules.gates_act_words(e.actor, "add", e.act, e.note)
    )
    |> refresh(e.id, e.task, e.at)
  end)

  # A template's drops carried onto the task as it opened (sunna/queue#30).
  fold(%E.DropsCarried{} = e, _metadata, fn multi ->
    words =
      Enum.map_join(List.wrap(e.drops), "; ", fn d ->
        "#{Household.get(d, :id)}: #{Household.get(d, :note)}"
      end)

    history(multi, e, nil, "drops carried", nil, nil, "from its template: " <> words)
  end)

  # A gated activity finished under a drop (sunna/queue#30): its pin and
  # the drop's id, the evidence of what ran.
  fold(%E.DropFinishRecorded{} = e, _metadata, fn multi ->
    history(multi, e, e.act, "finished under drop", e.drop, e.pin, nil)
  end)

  # Later work back to waiting (sunna#131, #132), each with what sent it.
  fold(%E.ActivitiesReturned{} = e, _metadata, fn multi ->
    acts = List.wrap(e.acts)
    note = "#{e.by} moved: #{e.note}"

    multi
    |> Multi.update_all(
      :returned,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^acts),
      set: [
        status: "pending",
        waits_on: nil,
        reason: nil,
        awaiting_merge: false,
        awaiting_release: false,
        note: note,
        updated_at: e.at
      ]
    )
    |> Multi.run(:returned_aliases, fn repo, _ -> {:ok, aliases_in(repo, e.id, acts)} end)
    |> Multi.merge(fn %{returned_aliases: old} ->
      Enum.reduce(acts -- Map.keys(old), Multi.new(), fn id, multi ->
        history(multi, e, id, "returned to waiting", nil, nil, note)
      end)
    end)
    |> refresh(e.id, e.task, e.at)
  end)

  # A promotion's later activities on the same document now work on the
  # house copy (sunna#133); a redraft's, on the revision it finished at
  # (sunna#209).
  fold(%E.ArtifactRepointed{} = e, _metadata, fn multi ->
    acts = List.wrap(e.acts)

    note =
      if e.why == "redraft",
        do: "#{e.act} finished a new revision of #{e.from}, so this now names #{e.to}",
        else: "#{e.act} promoted #{e.from} to the house as #{e.to}"

    multi
    |> Multi.update_all(
      :repointed,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^acts),
      set: [artifact: e.to, updated_at: e.at]
    )
    |> then(fn multi ->
      Enum.reduce(acts, multi, &history(&2, e, &1, "repointed", nil, nil, note))
    end)
  end)

  # A pull request attached to a merge's review (sunna#139); a review
  # approved and waiting stands for its head as read then.
  fold(%E.PrAttached{} = e, _metadata, fn multi ->
    acts = List.wrap(e.acts)

    multi
    |> Multi.update_all(
      :attached,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^acts),
      set: [artifact: e.to, updated_at: e.at]
    )
    |> Multi.update_all(
      :attached_pin,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity,
        where: a.household_id == ^e.id and a.act_id == ^e.act and a.awaiting_merge == true
      ),
      set: [approved_pin: e.pin]
    )
    |> history(e, e.act, "pr attached", nil, e.pin, "#{e.to}, in place of #{e.from || "nothing"}")
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ArtifactsRespelled{} = e, _metadata, fn multi ->
    # Stored and read back, each change's keys come back as atoms.
    changes =
      e.changes |> List.wrap() |> Enum.map(&Map.new(&1, fn {k, v} -> {to_string(k), v} end))

    multi =
      changes
      |> Enum.with_index()
      |> Enum.reduce(multi, fn {change, i}, multi ->
        %{"act" => act, "field" => field, "from" => from, "to" => to} = change
        field = String.to_existing_atom(field)

        Multi.update_all(
          multi,
          {:respelled, i},
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(a in S.Activity,
            where: a.household_id == ^e.id and a.act_id == ^act and field(a, ^field) == ^from
          ),
          set: [{field, to}, {:updated_at, e.at}]
        )
      end)

    changes
    |> Enum.group_by(& &1["act"])
    |> Enum.reduce(multi, fn {act, mine}, multi ->
      note = Enum.map_join(mine, "; ", &"#{&1["to"]}, in place of #{&1["from"]}")
      history(multi, e, act, "respelled", nil, nil, note)
    end)
  end)

  fold(%E.ActivityFailed{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, status: "failed", reason: e.what)
      |> history(e, e.act, "failed", nil, nil, e.what)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.ActivityAssigned{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, assignee: coder(e.assignee), handed_off: false)
      |> history(e, e.act, "assigned", coder(e.assignee), nil, e.note)
    end)
  end)

  fold(%E.ActivityHandedOff{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, handed_off: true, note: e.note)
      |> history(e, e.act, "handed off", nil, nil, e.note)
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  # The binding's transitions (sunna#219), each a line in the step's
  # history and its row's binding.
  fold(%E.StepBound{} = e, metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        binding_state: if(is_nil(e.session_key), do: "pending", else: "live"),
        binding_session_key: e.session_key,
        binding_runtime: e.runtime,
        binding_title: e.title,
        binding_since: e.at,
        binding_attempt_id: metadata[:event_id],
        binding_letters: e.letters || []
      )
      |> history(e, e.act, "bound", e.runtime, nil, bound_note(e.session_key, e.title))
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.BindingSettled{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        binding_state: "live",
        binding_session_key: e.session_key,
        binding_title: e.title,
        binding_since: e.at,
        binding_letters: e.letters || []
      )
      |> history(e, e.act, "bound", nil, nil, bound_note(e.session_key, e.title))
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.BindingEnded{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e, binding_state: "ended", binding_since: e.at)
      |> history(e, e.act, "bound conversation ended", nil, nil, e.reason)
      |> worker_state(e, "working", "lost")
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.BindingResumed{} = e, metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        binding_state: "live",
        binding_since: e.at,
        binding_attempt_id: metadata[:event_id]
      )
      |> history(e, e.act, "bound conversation resumed", nil, nil, nil)
      |> worker_state(e, "lost", "working")
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  fold(%E.BindingMoved{} = e, metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      multi
      |> act(e,
        binding_session_key: e.session_key,
        binding_title: e.title,
        binding_since: e.at,
        binding_attempt_id: metadata[:event_id]
      )
      |> history(e, e.act, "binding moved", nil, nil, bound_note(e.session_key, e.title))
      |> refresh(e.id, e.task, e.at)
    end)
  end)

  # The task's worker under her coder (sunna/coder#3): one line on the
  # task's history when it starts, one when it is replaced, one when it
  # is released, and its row's worker.
  fold(%E.WorkerStarted{} = e, _metadata, fn multi ->
    multi
    |> worker(e,
      worker_resident_id: e.resident_id,
      worker_session_key: e.session_key,
      worker_title: e.title,
      worker_state: "working",
      worker_started_at: e.at,
      worker_act: e.act,
      worker_replaced: 0
    )
    |> history(e, e.act, "worker started", nil, nil, worker_note(e))
  end)

  fold(%E.WorkerReplaced{} = e, _metadata, fn multi ->
    multi
    |> worker(e,
      worker_resident_id: e.resident_id,
      worker_session_key: e.session_key,
      worker_title: e.title,
      worker_state: "working",
      worker_started_at: e.at,
      worker_act: e.act,
      worker_replaced: e.replaced || 1
    )
    |> history(
      e,
      e.act,
      "worker replaced",
      nil,
      nil,
      "its worker's conversation #{e.from_key} was lost; " <> worker_note(e)
    )
  end)

  fold(%E.WorkerReleased{} = e, _metadata, fn multi ->
    multi
    |> worker(e, worker_state: "released")
    |> history(e, nil, "worker released", nil, nil, "the task #{e.how}")
  end)

  fold(%E.LimitBlockRefused{} = e, _metadata, fn multi ->
    on_activity(multi, e, fn multi ->
      history(multi, e, e.act, "limit block refused", nil, nil, e.reason)
    end)
  end)

  # A step resting on its open questions, and its rest lifted (sunna#225):
  # its status and view unchanged, each a line on its history.
  fold(%E.StepRested{} = e, _metadata, fn multi ->
    multi
    |> act(e, rested_at: e.at)
    |> history(e, e.act, "rests", nil, nil, rest_note(e.questions))
  end)

  fold(%E.RestLifted{} = e, _metadata, fn multi ->
    multi
    |> act(e, rested_at: nil)
    |> history(e, e.act, "rest lifted", e.cause, nil, nil)
  end)

  fold(%E.MergeAwaited{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "active", approved_pin: e.pin, awaiting_merge: true)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.MergeSettled{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "done", awaiting_merge: false, pin: e.sha)
    |> history(
      e,
      e.act,
      "merged",
      nil,
      e.sha,
      "The pull request merged at the revision approved."
    )
    |> refresh(e.id, e.task, e.at)
  end)

  # A review waived by its assignee (sunna#180), or under her standing
  # waiver (sunna#181): done, or a merge's review waiting on its merge,
  # with no revision approved.
  fold(%E.ReviewWaived{} = e, _metadata, fn multi ->
    state =
      if e.awaiting == true,
        do: [status: "active", awaiting_merge: true],
        else: [status: "done"]

    multi
    |> act(
      e,
      state ++
        [approved_pin: nil, pin: nil, waived_by: e.by, waived_from: e.from, note: e.note]
    )
    |> history(e, e.act, "waived", "waived", nil, e.note)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.WaiverStood{} = e, _metadata, fn multi ->
    history(multi, e, e.act, "standing waiver", e.by, nil, e.note)
  end)

  # A standing waiver withdrawn (sunna#184): its reviewer in `outcome`, as
  # the standing waiver's own row names her, so the page reads who holds
  # one off the history alone.
  fold(%E.WaiverWithdrawn{} = e, _metadata, fn multi ->
    history(multi, e, e.act, "standing waiver withdrawn", e.by, nil, e.note)
  end)

  # The platform merged the task's pull request into staging (sunna#182):
  # the merge's review is done, saying what let it.
  fold(%E.MergedByPlatform{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "done", awaiting_merge: false, pin: e.sha, merge_gate: nil)
    |> history(e, e.act, "merged by the platform", nil, e.sha, e.gate)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.AutoMergeHeld{} = e, _metadata, fn multi ->
    multi
    |> act(e, merge_gate: e.line)
    |> history(e, e.act, "auto-merge held", e.kind, nil, e.line)
  end)

  fold(%E.ReviewDecided{outcome: "approved"} = e, _metadata, fn multi ->
    skipped = List.wrap(e.skipped)

    multi
    |> act(e,
      status: "done",
      approved_pin: e.pin,
      approved_base: e.base,
      pin: e.pin,
      note: e.note
    )
    |> history(e, e.act, "decided", "approved", e.pin, e.note)
    |> Multi.update_all(
      :skipped,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^skipped),
      set: [status: "skipped", note: "The review chose to keep it where it is.", updated_at: e.at]
    )
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ReviewDecided{} = e, _metadata, fn multi ->
    returned = List.wrap(e.returned)

    multi
    |> act(e,
      status: "pending",
      approved_pin: nil,
      approved_base: nil,
      pin: nil,
      awaiting_merge: false,
      waived_by: nil,
      waived_from: nil,
      note: e.note
    )
    |> history(e, e.act, "decided", e.outcome, e.pin, e.note)
    |> Multi.update_all(
      :returned,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^returned),
      set:
        [
          status: "pending",
          waits_on: nil,
          reason: nil,
          approved_pin: nil,
          handed_off: false,
          awaiting_merge: false,
          waived_by: nil,
          waived_from: nil,
          note: e.note,
          updated_at: e.at
        ] ++ @unbound
    )
    |> returned_questions(e, returned)
    |> refresh(e.id, e.task, e.at)
  end)

  # ---- triage (sunna/queue#5 to #14) ----

  # A filing's record (sunna/queue#6): in triage, out of the backlog and
  # every batch until it is accepted, or accepted at filing.
  fold(%E.TaskFiled{} = e, _metadata, fn multi ->
    filing = %{
      "conversation" => e.conversation,
      "surface" => e.surface,
      "filer" => e.filer,
      "attached" => plain_map(e.attached),
      "named" => e.named,
      "batch" => e.batch,
      "labels" => List.wrap(e.labels),
      "source_waits" => e.source_waits == true
    }

    set =
      if e.state == "open",
        do: [triage: "open", filing: filing, batch: nil, batch_rule: nil, rank: nil, open: false],
        else: [triage: e.state, filing: filing]

    multi
    |> Multi.update_all(
      :triage_filed,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: set
    )
    |> history(e, nil, "filed", e.state, nil, filed_note(e))
  end)

  fold(%E.StepHeld{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      {:held, e.act},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity,
        where:
          a.household_id == ^e.id and a.act_id == ^e.act and
            not fragment("? = ANY(?)", ^e.filing, a.held_by)
      ),
      push: [held_by: e.filing]
    )
    |> history(e, e.act, "held", to_string(e.filing), nil, "Held by ##{e.filing} in triage.")
  end)

  fold(%E.StepReleased{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      {:released, e.act},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^e.act),
      pull: [held_by: e.filing]
    )
    |> history(e, e.act, "released", e.how, nil, e.note || "##{e.filing} #{e.how}.")
  end)

  fold(%E.FilingUnattached{} = e, _metadata, fn multi ->
    Multi.run(multi, :unattached, fn repo, _ ->
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      query = from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task)

      case repo.one(query) do
        %{filing: %{} = f} ->
          filing = Map.merge(f, %{"attached" => nil, "named" => e.note})
          {:ok, repo.update_all(query, set: [filing: filing])}

        _ ->
          {:ok, nil}
      end
    end)
    |> history(e, nil, "unattached", nil, nil, e.note)
  end)

  fold(%E.CloseHeld{} = e, _metadata, fn multi ->
    held = %{
      "why" => e.why,
      "by" => e.by,
      "at" => DateTime.to_iso8601(e.at),
      "kind" => (plain_map(e.command) || %{})["type"],
      "note" => e.note
    }

    multi
    |> act(e, held_close: held)
    |> history(e, e.act, "close held", e.why, nil, e.note)
  end)

  fold(%E.HeldCloseEnded{} = e, _metadata, fn multi ->
    multi
    |> act(e, held_close: nil)
    |> history(e, e.act, "held close " <> e.how, e.how, nil, e.note)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.TriageDecided{} = e, _metadata, fn multi ->
    decision = %{
      "what" => e.what,
      "by" => who(e.actor),
      "conversation" => e.conversation,
      "surface" => e.surface,
      "batch" => e.batch,
      "labels" => List.wrap(e.labels),
      "template" => e.template,
      "source_waits" => e.source_waits,
      "source" => e.source,
      "fold" => plain_map(e.fold),
      "note" => e.note
    }

    set = [triage: e.what, triage_decision: decision, triage_decided_at: e.at]
    set = if e.what == "folded", do: set ++ [status: "folded", completed_at: e.at], else: set

    multi
    |> Multi.update_all(
      :triage_decided,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: set
    )
    |> then(fn multi ->
      if e.what == "folded",
        do:
          Multi.update_all(
            multi,
            :withdrawn_acts,
            # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
            from(a in S.Activity, where: a.household_id == ^e.id and a.task == ^e.task),
            set: [status: "withdrawn", view: "withdrawn", updated_at: e.at]
          ),
        else: multi
    end)
    |> history(e, nil, "triage " <> e.what, e.what, nil, e.note)
    |> refresh(e.id, e.task, e.at)
    |> Backlog.board_projection_refresh(e, "accepted from triage")
  end)

  fold(%E.TaskFolded{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:folded_owes, fn repo, _ ->
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      query = from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task)
      owes = (repo.one(query) || %{owes: nil}).owes || %{}
      owes = Map.update(owes, e.owing, [e.filing], &Enum.uniq(&1 ++ [e.filing]))
      {:ok, repo.update_all(query, set: [outcome: e.outcome, owes: owes])}
    end)
    |> Multi.update_all(
      {:fold_line, e.act},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^e.act),
      push: [fold_lines: e.line]
    )
    |> history(e, e.act, "folded", to_string(e.filing), nil, e.line)
    |> history(e, e.owing, "owes", to_string(e.filing), nil, "#{e.owing} owes ##{e.filing}")
  end)

  fold(%E.OwedWorkDone{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:owed_done, fn repo, _ ->
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      query = from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task)
      owes = (repo.one(query) || %{owes: nil}).owes || %{}
      owes = if e.act, do: Map.delete(owes, e.act), else: %{}
      {:ok, repo.update_all(query, set: [owes: owes])}
    end)
    |> history(e, e.act, "owed work done", nil, nil, e.note)
  end)

  # An accepted task at the end of its hand batch (sunna/backlog#3).
  fold(%E.TaskPlaced{} = e, _metadata, fn multi ->
    Multi.run(multi, :placed, fn repo, _ ->
      last =
        repo.one(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(t in S.Task,
            where:
              t.household_id == ^e.id and t.batch == ^e.batch and t.status == "open" and
                is_nil(t.archived_at) and t.number != ^e.task,
            select: max(t.rank)
          )
        )

      {:ok,
       repo.update_all(
         # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
         from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
         set: [batch: e.batch, batch_rule: nil, rank: (last || -1) + 1, open: false]
       )}
    end)
    |> history(e, nil, "joined batch #{e.batch}", nil, nil, "accepted from triage")
    |> Backlog.board_projection_scheduled(e)
  end)

  defp plain_map(nil), do: nil

  defp plain_map(%{} = m),
    do: Map.new(m, fn {k, v} -> {to_string(k), if(is_map(v), do: plain_map(v), else: v)} end)

  defp filed_note(%{state: "accepted"}), do: "Accepted at filing by its witness."

  defp filed_note(e) do
    held =
      case e.attached do
        %{} = a -> "holds #{a[:act] || a["act"]}"
        _ -> "holds nothing" <> if(e.named, do: " (#{e.named})", else: "")
      end

    "In triage; #{held}."
  end

  # An old question activity's events (sunna#197): a move on one folds
  # onto its question, never onto an activity row. Only an event from
  # before sunna#197 can name one, since every move naming a question is
  # refused since.
  defp on_activity(multi, e, fold) do
    multi
    |> Multi.run({:alias, e.act}, fn repo, _ -> {:ok, alias_of(repo, e.id, e.act)} end)
    |> Multi.merge(fn changes ->
      case changes[{:alias, e.act}] do
        nil -> fold.(Multi.new())
        q -> old_move(Multi.new(), e, q)
      end
    end)
  end

  # An old question activity's finish was its answer; its skip is its
  # withdrawal, the skip's note and actor kept verbatim (sunna#197, U4 a);
  # anything else on it (taken, blocked, reopened, assigned) nothing.
  defp old_move(multi, %E.ActivityDone{} = e, q),
    do:
      question(multi, e, q.citation,
        status: "answered",
        answer: e.note,
        answered_by: who(e.actor),
        answered_at: e.at
      )

  defp old_move(multi, %E.ActivitySkipped{} = e, q) do
    multi
    |> question(e, q.citation,
      status: "withdrawn",
      note: e.note,
      closed_by: who(e.actor),
      closed_at: e.at
    )
    |> history(e, q.asks, "#{q.citation} withdrawn", nil, nil, e.note)
    |> refresh(e.id, e.task, e.at)
  end

  defp old_move(multi, _e, _q), do: multi

  defp alias_of(_repo, _h, nil), do: nil

  defp alias_of(repo, h, id),
    # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
    do: repo.one(from(q in S.Question, where: q.household_id == ^h and q.alias == ^id))

  # The old question activities among these ids (sunna#197), id → its
  # question, read in the fold's transaction.
  defp aliases_in(repo, h, ids) do
    ids = Enum.filter(List.wrap(ids), &is_binary/1)

    if ids == [],
      do: %{},
      else:
        repo.all(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(q in S.Question, where: q.household_id == ^h and q.alias in ^ids)
        )
        |> Map.new(&{&1.alias, &1})
  end

  # A question asked as an activity, before sunna#197: the question on
  # its asking step, numbered in the order asked, the activity's id its
  # alias, its lean not recorded.
  fold(%E.QuestionAdded{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:question, fn repo, _ ->
      n = next_n(repo, e.id, e.task, e.asks)
      citation = "#{e.asks}/q#{n}"

      {:ok, _} =
        repo.insert(
          %S.Question{
            household_id: e.id,
            citation: citation,
            task: e.task,
            asks: e.asks,
            n: n,
            alias: e.act,
            asker: who(e.actor),
            answerer: e.answerer,
            owner: e.owner,
            decision: e.decision,
            lean: nil,
            lean_recorded: false,
            status: "open",
            asked_at: e.at
          },
          on_conflict: :nothing,
          conflict_target: [:household_id, :citation]
        )

      {:ok, citation}
    end)
    |> Multi.merge(fn %{question: citation} ->
      history(Multi.new(), e, e.asks, "#{citation} asked", nil, nil, asked_note(e, nil))
    end)
    |> refresh(e.id, e.task, e.at)
  end)

  # A question asked (sunna#197), on its asking step; a supersession
  # closes the one it replaces, each naming the other.
  fold(%E.QuestionAsked{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :question,
      %S.Question{
        household_id: e.id,
        citation: e.question,
        task: e.task,
        asks: e.asks,
        n: e.n,
        asker: e.asker,
        answerer: e.answerer,
        owner: e.owner,
        decision: e.decision,
        lean: e.lean,
        lean_recorded: true,
        subject: e.subject,
        discussion: e.discussion,
        status: "open",
        supersedes: e.supersedes,
        asked_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :citation]
    )
    |> history(e, e.asks, "#{e.question} asked", nil, nil, asked_note(e, e.lean))
    |> superseding(e)
    |> refresh(e.id, e.task, e.at)
  end)

  # The answer onto the asking step's record (sunna#157, #197), so its
  # next run reads it; by citation, or an old one by its alias.
  fold(%E.QuestionAnswered{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:answered, fn repo, _ -> {:ok, resolve(repo, e.id, e.question, e.act)} end)
    |> Multi.merge(fn
      %{answered: nil} ->
        Multi.new()

      %{answered: q} ->
        Multi.new()
        |> question(e, q.citation,
          status: "answered",
          answer: e.answer,
          answered_by: who(e.actor),
          answered_at: e.at
        )
        |> history(e, q.asks, "#{q.citation} answered", nil, nil, e.answer)
    end)
    |> refresh(e.id, e.task, e.at)
  end)

  # Withdrawn by its asker, the task's owner or a witness, or by the
  # platform on a drop or an archive (sunna#197): the lean stands as the
  # decision, and the history says so.
  fold(%E.QuestionWithdrawn{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:withdrawn, fn repo, _ -> {:ok, resolve(repo, e.id, e.question, nil)} end)
    |> Multi.merge(fn
      %{withdrawn: nil} ->
        Multi.new()

      %{withdrawn: q} ->
        Multi.new()
        |> question(e, q.citation,
          status: "withdrawn",
          note: e.note,
          closed_by: e.by,
          closed_at: e.at
        )
        |> history(e, q.asks, "#{q.citation} withdrawn", nil, nil, withdrawn_note(e.note, q))
    end)
    |> refresh(e.id, e.task, e.at)
  end)

  # Passed by its resident answerer to a witness (sunna#178): he answers
  # it now, her note kept on it and in its history.
  fold(%E.QuestionRouted{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:routed, fn repo, _ -> {:ok, resolve(repo, e.id, e.question, e.act)} end)
    |> Multi.merge(fn
      %{routed: nil} ->
        Multi.new()

      %{routed: q} ->
        Multi.new()
        |> question(e, q.citation,
          answerer: e.to,
          routed_from: e.from,
          routed_note: e.note,
          routed_at: e.at
        )
        |> history(e, q.asks, "#{q.citation} routed to #{e.to}", nil, nil, e.note)
    end)
  end)

  defp superseding(multi, %{supersedes: nil}), do: multi

  defp superseding(multi, e) do
    multi
    |> question(e, e.supersedes,
      status: "superseded",
      superseded_by: e.question,
      closed_by: e.asker,
      closed_at: e.at
    )
    |> history(e, e.asks, "#{e.supersedes} superseded by #{e.question}", nil, nil, nil)
  end

  # The words of a question's asked line (sunna#197, U6).
  defp asked_note(e, lean) do
    lean = if is_binary(lean), do: lean, else: "not recorded"
    "for #{e.answerer}: #{e.decision}; lean: #{lean}"
  end

  defp withdrawn_note("Outcome changed at " <> _ = note, _), do: note

  defp withdrawn_note(note, %{lean_recorded: true, lean: lean}) when is_binary(lean),
    do: "#{note} The lean stands as the decision: #{lean}"

  defp withdrawn_note(note, _q), do: note

  defp resolve(repo, h, citation, _act) when is_binary(citation),
    do: repo.get_by(S.Question, household_id: h, citation: citation)

  defp resolve(repo, h, _citation, act), do: alias_of(repo, h, act)

  # One past every question its step has had, withdrawn ones included.
  defp next_n(repo, h, task, asks) do
    repo.one(
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(q in S.Question,
        where: q.household_id == ^h and q.task == ^task and q.asks == ^asks,
        select: count(q.citation)
      )
    ) + 1
  end

  defp question(multi, e, citation, set),
    do:
      Multi.update_all(
        multi,
        {:question, citation},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(q in S.Question, where: q.household_id == ^e.id and q.citation == ^citation),
        set: set
      )

  # A release step whose layer opened (sunna#161): active, waiting on main.
  fold(%E.ReleaseAwaited{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "active", awaiting_release: true)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ReleaseSettled{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "done", awaiting_release: false, pin: e.sha)
    |> history(
      e,
      e.act,
      "released",
      nil,
      e.sha,
      "Main contains the commit that merged the pull request into staging."
    )
    |> refresh(e.id, e.task, e.at)
  end)

  # An old refusal that returned an answered question activity (before
  # sunna#195) put it back to waiting on the record: it reads open again,
  # as it did then, so what the record did with it next decides what it
  # is now (sunna#197). No refusal since returns one.
  defp returned_questions(multi, e, returned) do
    Multi.run(multi, {:returned_questions, e.act}, fn repo, _ ->
      for {_id, q} <- aliases_in(repo, e.id, returned) do
        repo.update_all(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(x in S.Question, where: x.household_id == ^e.id and x.citation == ^q.citation),
          set: [status: "open", answer: nil, answered_by: nil, answered_at: nil]
        )
      end

      {:ok, nil}
    end)
  end

  # A note-only move (sunna#159): in the history, nothing else.
  fold(%E.TaskNoted{} = e, _metadata, fn multi ->
    history(multi, e, nil, "noted", nil, nil, e.note)
  end)

  # A delegated session's record (seshat#194): each call's entry, its
  # turns counted, its ends and their letters, on the task's own row.
  fold(%E.SessionCallRecorded{} = e, _metadata, fn multi ->
    session(multi, e, fn s ->
      entry =
        e.entry
        |> stringify_spec()
        |> Map.merge(%{"key" => e.key, "at" => DateTime.to_iso8601(e.at)})

      Map.update(s, "entries", [entry], &(&1 ++ [entry]))
    end)
  end)

  fold(%E.SessionTurnCounted{} = e, _metadata, fn multi ->
    session(multi, e, &Map.put(&1, "turns_spent", e.count))
  end)

  fold(%E.SessionEnded{} = e, metadata, fn multi ->
    ended = %{
      "event" => metadata.event_id,
      "how" => e.how,
      "note" => e.note,
      "at" => DateTime.to_iso8601(e.at)
    }

    session(multi, e, &Map.update(&1, "ended", [ended], fn l -> l ++ [ended] end))
  end)

  fold(%E.SessionLettered{} = e, _metadata, fn multi ->
    letter = %{"ended" => e.ended, "letter" => e.letter, "to" => e.to}
    session(multi, e, &Map.update(&1, "letters", [letter], fn l -> l ++ [letter] end))
  end)

  fold(%E.ApprovalLapsed{} = e, _metadata, fn multi ->
    note =
      "The artifact moved from #{e.approved_pin} to #{e.head} after approval: review it again."

    multi
    |> act(e, status: "pending", approved_pin: nil, note: note)
    |> Multi.update_all(
      :gated,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^e.gated),
      set: [status: "pending", updated_at: e.at]
    )
    |> history(e, e.act, "lapsed", nil, e.head, note)
    |> refresh(e.id, e.task, e.at)
  end)

  # A task's layers edited (sunna#85): the removed pending rows gone,
  # every kept row at its new layer and place with its spec, the new ones
  # pending; then the views read again.
  fold(%E.LayersEdited{} = e, _metadata, fn multi ->
    removed = List.wrap(e.removed)

    placed =
      for {layer, i} <- Enum.with_index(e.layers), {spec, j} <- Enum.with_index(layer) do
        {spec, i, j}
      end

    multi
    |> Multi.delete_all(
      :removed,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^removed)
    )
    # A removed step's questions stay citable, marked removed (sunna#197,
    # U7 a); so does an old question activity an old edit left out.
    |> Multi.update_all(
      :removed_questions,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(q in S.Question,
        where:
          q.household_id == ^e.id and q.task == ^e.task and
            (q.asks in ^removed or q.alias in ^removed)
      ),
      set: [removed: true]
    )
    |> Multi.run(:placed, fn repo, _ ->
      old =
        aliases_in(
          repo,
          e.id,
          Enum.map(placed, fn {spec, _i, _j} -> Household.get(spec, :id) end)
        )

      for {spec, i, j} <- placed, not Map.has_key?(old, Household.get(spec, :id)) do
        place(repo, e, spec, i, j)
      end

      {:ok, length(placed)}
    end)
    # Its own copy of its template from here on (sunna#90).
    |> Multi.update_all(
      :forked,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [forked: true]
    )
    |> history(e, nil, "layers edited", nil, nil, e.note)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.DocumentAttached{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :document,
      %S.Document{
        household_id: e.id,
        task: e.task,
        key: Household.doc_key(e.citation),
        citation: e.citation,
        role: e.role,
        attached_by: who(e.actor),
        attached_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :task, :key]
    )
    |> history(e, nil, "document attached", e.role, nil, e.citation)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.DocumentDetached{} = e, _metadata, fn multi ->
    key = Household.doc_key(e.citation)

    multi
    |> Multi.delete_all(
      :document,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(d in S.Document,
        where: d.household_id == ^e.id and d.task == ^e.task and d.key == ^key
      )
    )
    |> history(e, nil, "document detached", nil, nil, e.citation)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.SlotFilled{} = e, _metadata, fn multi ->
    acts = List.wrap(e.acts)

    multi
    |> Multi.update_all(
      :filled,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^acts),
      set: [artifact: e.artifact, updated_at: e.at]
    )
    |> history(e, nil, "filled", e.slot, nil, e.artifact)
  end)

  fold(%E.TaskCompleted{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [status: "complete", completed_at: e.at, open_layer: nil]
    )
    |> Backlog.board_projection_advance(e.id, "status")
    |> history(e, nil, "completed", nil, nil, nil)
    |> Backlog.board_projection_scheduled(e)
  end)

  fold(%E.TaskDropped{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [status: "dropped", completed_at: e.at, open_layer: nil, note: e.note]
    )
    |> Backlog.board_projection_advance(e.id, "status")
    |> history(e, nil, "dropped", nil, nil, e.note)
    |> Backlog.board_projection_scheduled(e)
  end)

  # A dropped task restored (sunna/queue#19): live again, loose at the
  # bottom, closed, never arranged, a rule batch free to claim it; or,
  # dropped from triage, in triage again, attached to nothing, its old
  # decision left on its history. Its history names what its drop
  # released and its own waits.
  fold(%E.TaskRestored{} = e, _metadata, fn multi ->
    multi
    |> back_to_triage(e)
    |> Multi.update_all(
      :reopened_task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task,
        where: t.household_id == ^e.id and t.number == ^e.task and t.status == "dropped"
      ),
      set: [
        status: "open",
        completed_at: nil,
        note: nil,
        batch: nil,
        batch_rule: nil,
        rank: nil,
        open: false
      ]
    )
    |> history(e, nil, "restored", nil, nil, restored_note(e))
    |> refresh(e.id, e.task, e.at)
    |> Backlog.board_projection_refresh(e, "task restored")
  end)

  fold(%E.TaskArchived{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [archived_at: e.at, note: e.note]
    )
    |> Backlog.board_projection_advance(e.id, "archive")
    |> history(e, nil, "archived", nil, nil, e.note)
    |> Backlog.board_projection_scheduled(e)
  end)

  # A task waiting on whole tasks (sunna#144): a row a wait, and its
  # history. The activities' views stay the layers' (the wait governs
  # what is offered, never a move), so nothing is read again.
  fold(%E.TaskWaitSet{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :task_wait,
      %S.TaskWait{
        household_id: e.id,
        task: e.task,
        waits_on: e.on,
        reason: e.reason,
        set_by: who(e.actor),
        set_at: e.at,
        spin_off: e.spin_off == true
      },
      on_conflict: {:replace, [:reason, :set_by, :set_at, :spin_off]},
      conflict_target: [:household_id, :task, :waits_on]
    )
    |> history(e, nil, "waits on", to_string(e.on), nil, e.reason)
  end)

  fold(%E.TaskWaitCleared{} = e, _metadata, fn multi ->
    multi
    |> Multi.delete_all(
      :task_wait,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(w in S.TaskWait,
        where: w.household_id == ^e.id and w.task == ^e.task and w.waits_on == ^e.on
      )
    )
    |> history(e, nil, "no longer waits", to_string(e.on), nil, e.note)
  end)

  fold(%E.CutOver{} = e, _metadata, fn multi ->
    state(multi, e.id, cut_over: true, cut_at: e.at, commit: e.commit, note: e.note)
  end)

  fold(%E.CutBack{} = e, _metadata, fn multi ->
    state(multi, e.id, cut_over: false, note: e.note)
  end)

  fold(%E.MarkChanged{} = e, _metadata, fn multi ->
    set = [mark: Marks.mark(e)]
    set = if e.outcome, do: Keyword.put(set, :outcome, e.outcome), else: set
    note = if e.outcome, do: wording(e), else: e.note

    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: queue rows belong to this workspace
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: set
    )
    |> history(e, nil, e.what, e.outcome, nil, note)
  end)

  fold(%E.OutcomeChanged{} = e, _metadata, fn multi ->
    before = "of the outcome before #{DateTime.to_iso8601(e.at)}"

    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: queue rows belong to this workspace
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [mark: nil, outcome: e.outcome, bounces: 0, escalated: false, escalation_act: nil]
    )
    |> Multi.update_all(
      :steps,
      # oneiroi:allow projector_scope: queue rows belong to this workspace
      from(a in S.Activity, where: a.household_id == ^e.id and a.task == ^e.task),
      set:
        @unbound ++
          [
            status: "pending",
            view: "waiting",
            imported: false,
            waits_on: nil,
            reason: nil,
            pin: nil,
            approved_pin: nil,
            approved_base: nil,
            handed_off: false,
            awaiting_merge: false,
            awaiting_release: false,
            waived_by: nil,
            waived_from: nil,
            rested_at: nil,
            block_source: nil,
            merge_gate: nil,
            result: nil,
            note: nil,
            ready_at: nil,
            updated_at: e.at
          ]
    )
    |> Multi.update_all(
      :prior_answers,
      # oneiroi:allow projector_scope: queue rows belong to this workspace
      from(q in S.Question,
        where:
          q.household_id == ^e.id and q.task == ^e.task and q.status in ["answered", "skipped"] and
            is_nil(q.before_outcome),
        update: [set: [before_outcome: ^e.at]]
      ),
      []
    )
    |> history(
      e,
      nil,
      "outcome changed",
      e.outcome,
      nil,
      "#{wording(e)}. Restarted from the first layer. Earlier approvals and pins are #{before}."
    )
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.LabelDefined{} = e, _metadata, fn multi ->
    multi |> state(e.id, backlog_revision: e.revision) |> Backlog.board_projection_change(e)
  end)

  fold(%E.LabelRetired{} = e, _metadata, fn multi ->
    multi |> state(e.id, backlog_revision: e.revision) |> Backlog.board_projection_change(e)
  end)

  fold(%E.TaskLabelsChanged{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_scheduled(e)
  end)

  fold(%E.TaskPriorityChanged{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_scheduled(e)
  end)

  # A batch made or renamed reaches the backlog alone (apsu#98): it
  # holds no task until a rule is saved on it, its own event.
  fold(%E.BatchCreated{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_notice(e)
  end)

  fold(%E.BatchRenamed{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_notice(e)
  end)

  fold(%E.BatchRuleSaved{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_scheduled(e)
  end)

  # Opening or closing changes what is scheduled, never a member
  # (sunna/backlog#6): the backlog and the order's reads (apsu#98).
  fold(%E.BatchOpened{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_scheduled(e)
    |> Backlog.board_projection_notice(e)
  end)

  fold(%E.BatchClosed{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_scheduled(e)
    |> Backlog.board_projection_notice(e)
  end)

  fold(%E.BatchDeleted{} = e, _metadata, fn multi ->
    multi
    |> state(e.id, backlog_revision: e.revision)
    |> Backlog.board_projection_change(e)
    |> Backlog.board_projection_scheduled(e)
  end)

  fold(%E.BatchOrderMigrated{} = e, _metadata, fn multi ->
    multi |> state(e.id, backlog_revision: e.revision) |> Backlog.board_projection_change(e)
  end)

  fold(%E.BatchMade{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :batch,
      %S.Batch{household_id: e.id, number: e.number, name: e.name, made_at: e.at},
      on_conflict: :nothing,
      conflict_target: [:household_id, :number]
    )
    |> Backlog.board_projection_notice(e)
  end)

  # The arrangement (sunna#264): each entry's rank its place; a batch's
  # tasks ranked within it; a task left out keeps where it was.
  fold(%E.BacklogArranged{} = e, _metadata, fn multi ->
    multi = if e.revision, do: state(multi, e.id, backlog_revision: e.revision), else: multi

    multi = Backlog.board_projection_before_arrangement(multi, e.id)

    multi
    |> arrange(e.id, Enum.map(e.entries, &plain/1))
    |> Backlog.board_projection_arranged(e)
    |> Backlog.board_projection_scheduled(e)
    |> Backlog.board_projection_notice(e)
  end)

  # A move that names only what moves (sunna/backlog#5): the order after
  # it, as an arrangement's, each explicit move on its history, and a
  # resident's own scheduling recorded hers.
  fold(%E.BacklogMoved{} = e, _metadata, fn multi ->
    multi = state(multi, e.id, backlog_revision: e.revision)
    multi = Backlog.board_projection_before_arrangement(multi, e.id)

    multi
    |> arrange(e.id, Enum.map(e.entries, &plain/1))
    |> Backlog.board_projection_arranged(e)
    |> Backlog.board_projection_moves(e)
    |> Backlog.board_projection_scheduled(e)
    |> Backlog.board_projection_notice(e)
  end)

  fold(%E.BatchSorted{} = e, _metadata, fn multi ->
    record = %{
      batch: e.batch,
      actor: who(e.actor),
      at: DateTime.to_iso8601(e.at),
      before: e.before,
      after: e.after
    }

    prior = Map.new(Enum.with_index(e.before))
    note = "Before [#{Enum.join(e.before, ", ")}] → after [#{Enum.join(e.after, ", ")}]"

    multi =
      multi
      |> state(e.id, backlog_revision: e.revision)
      |> Backlog.board_projection_sorted(e, record)
      |> Multi.update_all(
        :last_sort,
        # oneiroi:allow projector_scope: batch numbers are local to this household
        from(b in S.Batch, where: b.household_id == ^e.id and b.number == ^e.batch),
        set: [last_sort: record]
      )

    Enum.reduce(Enum.with_index(e.after), multi, fn {n, r}, acc ->
      acc = place(acc, e.id, n, rank: r)

      if prior[n] == r do
        acc
      else
        history(
          acc,
          Map.put(e, :task, n),
          nil,
          "sorted by dependencies in batch #{e.batch}",
          nil,
          nil,
          note
        )
      end
    end)
    |> Backlog.board_projection_scheduled(e)
    # A sort orders a batch's members and never changes them (sunna#247).
    |> Backlog.board_projection_notice(e)
  end)

  fold(%E.QueuePaused{} = e, _metadata, fn multi ->
    state(multi, e.id, paused: true, paused_at: e.at, note: e.note)
  end)

  fold(%E.QueueResumed{} = e, _metadata, fn multi ->
    state(multi, e.id, paused: false, paused_at: nil, note: e.note)
  end)

  # The household's M (sunna#265, #179), read at every claim and every N
  # set of its residents.
  fold(%E.HouseholdRunsSet{} = e, _metadata, fn multi ->
    state(multi, e.id, work_runs: e.runs)
  end)

  # ---- activity plugins (sunna/queue#34) ----

  # The household's enabled plugins, unit → its version, who enabled it,
  # when, and what its enable asked; a disable takes the unit off.
  fold(%E.ActivityPluginEnabled{} = e, _metadata, fn multi ->
    entry = %{
      "version" => e.version,
      "by" => who(e.actor),
      "at" => DateTime.to_iso8601(e.at),
      "asks" => e.asks || %{},
      "note" => e.note
    }

    plugins(multi, e.id, &Map.put(&1, e.key, entry))
  end)

  fold(%E.ActivityPluginDisabled{} = e, _metadata, fn multi ->
    plugins(multi, e.id, &Map.delete(&1, e.key))
  end)

  # ---- the merge pass (sunna#199 to #204) ----

  # A return (sunna#202): resolve-conflicts open again, the reviews after
  # it back to waiting with their approvals cleared (not for a head behind
  # staging, whose approvals stand for the carry, sunna#200), the count,
  # and the escalation (sunna#203); the fact, with its history line.
  fold(%E.PrReturned{} = e, _metadata, fn multi ->
    returned = List.wrap(e.returned)
    cleared = List.wrap(e.cleared)

    multi
    |> then(fn multi ->
      if is_binary(e.reopened),
        do:
          act(multi, %{e | act: e.reopened},
            status: "pending",
            waits_on: nil,
            reason: nil,
            handed_off: false,
            note: e.words
          ),
        else: multi
    end)
    |> Multi.update_all(
      :pr_returned,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^returned),
      set:
        [
          status: "pending",
          waits_on: nil,
          reason: nil,
          handed_off: false,
          awaiting_merge: false,
          awaiting_release: false,
          note: e.words,
          updated_at: e.at
        ] ++ @unbound
    )
    |> Multi.update_all(
      :pr_cleared,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^cleared),
      set: [approved_pin: nil, approved_base: nil, pin: nil, waived_by: nil, waived_from: nil]
    )
    |> Multi.update_all(
      :pr_bounces,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [
        bounces: e.bounces || 0,
        escalated: e.escalated == true,
        escalation_act: if(e.escalated == true, do: e.question)
      ]
    )
    |> fact(e, "return", e.reason, e.act, %{
      pr: e.pr,
      head: e.head,
      approved_head: e.head,
      approved_base: e.approved_base,
      failed_base: e.failed_base,
      ahead: e.ahead,
      bounces: e.bounces,
      escalated: e.escalated == true,
      # Only a return written before sunna/merge_pass#5, for a head
      # behind staging, left its approvals standing; none is made now.
      carried: e.reason == "behind_staging",
      words: e.words
    })
    |> history(
      e,
      e.reopened || e.act,
      if(e.escalated == true, do: "escalated", else: "returned"),
      e.reason,
      e.head,
      e.words
    )
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.MergePassHeld{} = e, _metadata, fn multi ->
    multi
    |> fact(e, "refusal", e.reason, e.act, %{
      pr: e.pr,
      head: e.head,
      approved_head: e.approved_head,
      approved_base: e.approved_base,
      failed_base: e.failed_base,
      words: e.words
    })
    |> history(e, e.act, "merge refused", e.reason, e.head, e.words)
  end)

  fold(%E.ChecksRerun{} = e, _metadata, fn multi ->
    multi
    |> fact(e, "rerun", "rerun", e.act, %{
      pr: e.pr,
      head: e.head,
      runs: List.wrap(e.runs),
      words: e.words
    })
    |> history(e, e.act, "checks re-run", nil, e.head, e.words)
  end)

  # A head moved by more than a clean merge of staging (sunna#200): the
  # reviews open again on it.
  fold(%E.ApprovalsLapsed{} = e, _metadata, fn multi ->
    acts = List.wrap(e.acts)

    multi
    |> Multi.update_all(
      :lapsed,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id in ^acts),
      set: [
        status: "pending",
        approved_pin: nil,
        approved_base: nil,
        pin: nil,
        awaiting_merge: false,
        note: e.words,
        updated_at: e.at
      ]
    )
    |> fact(e, "lapsed", "head_mismatch", e.act, %{
      pr: e.pr,
      head: e.head,
      approved_head: e.pin,
      acts: acts,
      words: e.words
    })
    |> history(e, e.act, "approvals lapsed", nil, e.head, e.words)
    |> refresh(e.id, e.task, e.at)
  end)

  # ---- the reset buttons (sunna#205, #206) ----

  fold(%E.StepCancelled{} = e, _metadata, fn multi ->
    history(
      multi,
      e,
      e.act,
      "cancelled",
      e.holder,
      nil,
      "Cancelled by reset#{reason_words(e.reason)}; #{e.holder} is told."
    )
  end)

  # The live record rebuilt (sunna#205, #206): every activity row of the
  # task replaced by the rebuilt layers, the task's version, counts and
  # escalation reset, and the inventory kept as a fact.
  fold(%E.TaskReset{} = e, _metadata, fn multi ->
    rows =
      for {layer, i} <- Enum.with_index(e.layers),
          {spec, j} <- Enum.with_index(layer) do
        %{
          household_id: e.id,
          act_id: Household.get(spec, :id),
          task: e.task,
          layer: i,
          position: j,
          name: Household.get(spec, :name),
          slot: Household.get(spec, :slot),
          type: Household.get(spec, :type),
          plugin: Household.get(spec, :plugin),
          settings: Household.get(spec, :settings),
          assignee: coder(Household.get(spec, :assignee)),
          status: "pending",
          view: "waiting",
          artifact: Household.get(spec, :artifact),
          destination: Household.get(spec, :destination),
          surface_additions: Household.get(spec, :surface_additions) || [],
          surface_additions_by: Household.get(spec, :surface_additions_by),
          action: Household.get(spec, :action),
          optional: Household.get(spec, :optional) == true,
          throwback: Household.get(spec, :throwback),
          imported: false,
          updated_at: e.at
        }
      end

    # A template named in place of the task's own becomes its template
    # (sunna#205); an older reset never changed it, so its `template` is
    # the task's.
    task_set =
      [
        template_version: e.version_after,
        resolve_conflicts: resolves_conflicts?(e.template, e.layers),
        bounces: 0,
        escalated: false,
        escalation_act: nil
      ] ++
        if(e.kind == "template", do: [forked: false], else: []) ++
        if(e.retemplated == true, do: [template: e.template], else: [])

    multi
    |> Multi.delete_all(
      :reset_acts,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.task == ^e.task)
    )
    |> Multi.insert_all(:reset_rows, S.Activity, rows)
    # The old steps' questions stay citable, marked removed (sunna#197).
    |> Multi.update_all(
      :reset_questions,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(q in S.Question,
        where: q.household_id == ^e.id and q.task == ^e.task and q.asks in ^List.wrap(e.removed)
      ),
      set: [removed: true]
    )
    |> Multi.update_all(
      :reset_task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: task_set
    )
    |> fact(e, "reset", e.kind, nil, %{
      kind: e.kind,
      template: e.template,
      template_before: if(e.retemplated == true, do: e.template_before, else: e.template),
      reason: e.reason,
      version_before: e.version_before,
      version_after: e.version_after,
      record: List.wrap(e.record),
      slots: e.slots || %{},
      detached: List.wrap(e.detached),
      cancelled: List.wrap(e.cancelled),
      closed: List.wrap(e.closed),
      removed: List.wrap(e.removed)
    })
    |> history(e, nil, "reset", e.kind, nil, reset_words(e))
    |> refresh(e.id, e.task, e.at)
  end)

  # Wrap the generated folds together so a board move and a queue
  # receipt share the same sequence. Keep Commanded's no-op for events
  # this projection does not handle.
  def handle(_event, _metadata), do: :ok
  defoverridable handle: 2

  @impl Commanded.Event.Handler
  def handle(event, metadata) do
    S.History.with_event(metadata.event_number, fn -> super(event, metadata) end)
  end

  defp reason_words(nil), do: ""
  defp reason_words(reason), do: " (#{reason})"

  defp reset_words(e) do
    who = if e.kind == "template", do: "Template reset", else: "Documents reset"

    parts =
      [
        "#{who} by #{who(e.actor)}: #{versions_words(e)}.",
        list_words("Detached", List.wrap(e.detached), & &1),
        list_words(
          "Cancelled",
          List.wrap(e.cancelled),
          &"#{Household.get(&1, :act_id)} (#{Household.get(&1, :holder)})"
        ),
        list_words(
          "Withdrawn by the platform",
          List.wrap(e.closed),
          &"#{Household.get(&1, :question)} (#{Household.get(&1, :answerer)})"
        ),
        e.reason && "Reason: #{e.reason}."
      ]

    parts |> Enum.reject(&is_nil/1) |> Enum.join(" ")
  end

  # Before and after; a template named in place of the task's own is
  # said on both sides (sunna#205).
  defp versions_words(%E.TaskReset{retemplated: true} = e),
    do:
      "#{e.template_before || "no template"} version #{e.version_before || "unknown"} → #{e.template} version #{e.version_after || "unknown"}"

  defp versions_words(e),
    do:
      "#{e.template || "no template"} version #{e.version_before || "unknown"} → #{e.version_after || "unknown"}"

  defp list_words(_label, [], _one), do: nil
  defp list_words(label, items, one), do: "#{label}: #{Enum.map_join(items, ", ", one)}."

  # A resolve-conflicts step finished after a return names the new head
  # awaiting review and its base (sunna#204): written onto the latest
  # return's fact that has none yet.
  defp new_head(multi, e) do
    Multi.run(multi, {:new_head, e.act}, fn repo, _ ->
      with %{type: "resolve-conflicts"} <-
             repo.get_by(S.Activity, household_id: e.id, act_id: e.act),
           %S.Fact{} = f <- latest_return(repo, e),
           nil <- f.data["new_head"] do
        repo.update(
          Ecto.Changeset.change(f,
            data: Map.merge(f.data, %{"new_head" => e.pin, "new_base" => e.base})
          )
        )
      else
        _none -> {:ok, nil}
      end
    end)
  end

  defp template_version(repo, e),
    do:
      repo.one(
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(t in S.Template,
          where: t.household_id == ^e.id and t.name == ^e.template,
          select: t.version
        )
      )

  defp latest_return(repo, e),
    do:
      repo.one(
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(f in S.Fact,
          where:
            f.household_id == ^e.id and f.task == ^e.task and f.kind == "return" and
              fragment("coalesce((?->>'escalated')::boolean, false) = false", f.data),
          order_by: [desc: f.at, desc: f.id],
          limit: 1
        )
      )

  defp fact(multi, e, kind, reason, act_id, data),
    do:
      Multi.insert(multi, {:fact, kind, act_id}, %S.Fact{
        household_id: e.id,
        task: e.task,
        kind: kind,
        reason: reason,
        act_id: act_id,
        data: stringify_keys(data),
        actor_kind: kind(e.actor),
        actor_id: actor_id(e.actor),
        at: e.at
      })

  defp stringify_keys(%{} = map) when not is_struct(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), stringify_keys(v)} end)

  defp stringify_keys(list) when is_list(list), do: Enum.map(list, &stringify_keys/1)
  defp stringify_keys(other), do: other

  defp resolves_conflicts?(template, layers) when is_binary(template) and is_list(layers),
    do: Enum.any?(List.flatten(layers), &(Household.get(&1, :type) == "resolve-conflicts"))

  defp resolves_conflicts?(_template, _layers), do: false

  defp place(repo, e, spec, i, j) do
    id = Household.get(spec, :id)

    set = [
      layer: i,
      position: j,
      name: Household.get(spec, :name),
      slot: Household.get(spec, :slot),
      type: Household.get(spec, :type),
      plugin: Household.get(spec, :plugin),
      assignee: coder(Household.get(spec, :assignee)),
      artifact: Household.get(spec, :artifact),
      destination: Household.get(spec, :destination),
      surface_additions: Household.get(spec, :surface_additions) || [],
      surface_additions_by: Household.get(spec, :surface_additions_by),
      action: Household.get(spec, :action),
      optional: Household.get(spec, :optional) == true,
      throwback: Household.get(spec, :throwback),
      updated_at: e.at
    ]

    # A new holder starts from her own handoff (sunna#117).
    assignee = set[:assignee]

    set =
      case repo.get_by(S.Activity, household_id: e.id, act_id: id) do
        %{assignee: old} when old != assignee -> set ++ [handed_off: false] ++ @unbound
        _same_or_new -> set
      end

    repo.insert(
      struct(
        S.Activity,
        [household_id: e.id, act_id: id, task: e.task, status: "pending", view: "waiting"] ++
          set
      ),
      on_conflict: [set: set],
      conflict_target: [:household_id, :act_id]
    )
  end

  defp listening_note(events, deadline_at),
    do:
      "listening for #{Rules.listen_words(events)} until " <>
        Calendar.strftime(deadline_at, "%Y-%m-%d %H:%M UTC")

  defp rest_note([]),
    do:
      "its run ended while its task waits on its own spin-off: no line offers it again until " <>
        "that wait clears, or something else arrives for it"

  defp rest_note(questions),
    do:
      "its run ended with #{Enum.join(List.wrap(questions), " and ")} open: no line offers it again until " <>
        "that is answered or withdrawn, or something else arrives for it"

  defp ended_note(%{cause: "arrival", letter: n}) when is_integer(n), do: "letter ##{n} arrived"
  defp ended_note(%{cause: cause}), do: "ended by #{cause}"

  defp bound_note(nil, _title), do: "pending: no conversation open"
  defp bound_note(key, nil), do: key
  defp bound_note(key, title), do: "#{title} (#{key})"

  # Every row of a task at its layer and place after a gate act.
  defp relayer(multi, e) do
    for {layer, i} <- Enum.with_index(e.layers), {id, j} <- Enum.with_index(layer) do
      {id, i, j}
    end
    |> Enum.reduce(multi, fn {id, i, j}, multi ->
      Multi.update_all(
        multi,
        {:relayered, id},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^id),
        set: [layer: i, position: j, updated_at: e.at]
      )
    end)
  end

  defp act(multi, e, set) do
    set = if set[:handed_off] == false, do: set ++ @unbound, else: set

    Multi.update_all(
      multi,
      {:act, e.act},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^e.act),
      set: set ++ [updated_at: e.at]
    )
  end

  defp wording(e) do
    credit = if e.proposer, do: " Wording proposed by #{e.proposer}.", else: ""
    "#{e.previous} → #{e.outcome}. #{e.note}#{credit}"
  end

  defp worker(multi, e, set) do
    Multi.update_all(
      multi,
      {:worker, e.task},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: set
    )
  end

  # The worker's conversation ended, or resumed (sunna/coder#3, sunna#219):
  # a worker at that key moves between working and lost.
  defp worker_state(multi, e, from, to) do
    Multi.update_all(
      multi,
      {:worker_state, e.act},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task,
        where:
          t.household_id == ^e.id and t.number == ^e.task and
            t.worker_session_key == ^e.session_key and t.worker_state == ^from
      ),
      set: [worker_state: to]
    )
  end

  defp worker_note(e) do
    where =
      if e.title,
        do: "#{inspect(e.title)}, session_key #{e.session_key}",
        else: "session_key #{e.session_key}"

    "her coder's worker in #{where}, from step #{e.act}"
  end

  defp history(multi, e, act_id, what, outcome, pin, note) do
    row = %S.History{
      household_id: e.id,
      act_id: act_id,
      task: Map.get(e, :task) || Map.get(e, :number),
      what: what,
      outcome: outcome,
      pin: pin,
      note: note,
      actor_kind: kind(e.actor),
      actor_id: actor_id(e.actor),
      cause_id: Map.get(e, :cause_id),
      at: e.at
    }

    Multi.insert(multi, {:history, what, act_id, Map.get(e, :task)}, fn _ ->
      S.History.numbered(row)
    end)
  end

  # The task's activities read again off the rows: each one's view, when
  # a newly ready one became ready, and the task's open layer.
  defp refresh(multi, household_id, number, at) do
    Multi.run(multi, {:refresh, number}, fn repo, _ ->
      {:ok, refresh_task(repo, household_id, number, at)}
    end)
  end

  defp refresh_task(repo, household_id, number, at) do
    rows =
      repo.all(
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(a in S.Activity,
          where: a.household_id == ^household_id and a.task == ^number,
          order_by: [a.layer, a.position]
        )
      )

    task = %{
      number: number,
      status: task_status(repo, household_id, number),
      # The steps with an open question attached (sunna#197): their layer
      # does not close while it is open.
      asking:
        repo.all(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(q in S.Question,
            where: q.household_id == ^household_id and q.task == ^number and q.status == "open",
            distinct: true,
            select: q.asks
          )
        ),
      layers:
        rows
        |> Enum.group_by(& &1.layer, & &1.act_id)
        |> Enum.sort()
        |> Enum.map(&elem(&1, 1))
    }

    acts = Map.new(rows, &{&1.act_id, %{id: &1.act_id, status: &1.status}})
    open = Rules.graph_open_layer(task, acts)

    for row <- rows, do: refresh_row(repo, household_id, row, task, acts, at)

    repo.update_all(
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task,
        where: t.household_id == ^household_id and t.number == ^number and t.status == "open"
      ),
      set: [open_layer: open]
    )

    open
  end

  defp refresh_row(repo, household_id, row, task, acts, at) do
    view = Atom.to_string(Rules.graph_view(acts[row.act_id], task, acts))
    ready_at = if view == "ready", do: row.ready_at || at, else: nil

    if view != row.view or ready_at != row.ready_at,
      do:
        repo.update_all(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(a in S.Activity,
            where: a.household_id == ^household_id and a.act_id == ^row.act_id
          ),
          set: [view: view, ready_at: ready_at]
        )
  end

  defp task_status(repo, household_id, number) do
    case repo.one(
           # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
           from(t in S.Task,
             where: t.household_id == ^household_id and t.number == ^number,
             select: t.status
           )
         ) do
      "dropped" -> "dropped"
      _other -> "open"
    end
  end

  defp state(multi, household_id, set),
    do:
      Multi.insert(
        multi,
        :state,
        struct(S.State, [household_id: household_id] ++ set),
        on_conflict: [set: set],
        conflict_target: [:household_id]
      )

  defp plugins(multi, household_id, change) do
    Multi.run(multi, :plugins, fn repo, _ ->
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      current =
        repo.one(from(s in S.State, where: s.household_id == ^household_id, select: s.plugins))

      {:ok,
       repo.insert(
         %S.State{household_id: household_id, plugins: change.(current || %{})},
         on_conflict: [set: [plugins: change.(current || %{})]],
         conflict_target: [:household_id]
       )}
    end)
  end

  defp back_to_triage(multi, %E.TaskRestored{into: "triage"} = e) do
    Multi.run(multi, :back_to_triage, fn repo, _ ->
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      query = from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task)
      filing = Map.put((repo.one(query) || %{filing: nil}).filing || %{}, "attached", nil)

      {:ok,
       repo.update_all(query,
         set: [triage: "open", triage_decision: nil, triage_decided_at: nil, filing: filing]
       )}
    end)
  end

  defp back_to_triage(multi, _e), do: multi

  # What a restore says (sunna/queue#19): where it came back, what its
  # drop released, which stays released, and its own waits that stand,
  # were cleared and were moved.
  defp restored_note(e) do
    stood =
      for w <- e.stood || [], w = plain(w), do: "still waits on T#{w["on"]} (#{w["reason"]})"

    cleared =
      for w <- e.cleared || [], w = plain(w), do: "no longer waits on T#{w["on"]}: #{w["why"]}"

    moved =
      for w <- e.moved || [],
          w = plain(w),
          do: "waits on T#{w["to"]} in place of T#{w["on"]}, folded into it"

    Enum.join(
      Enum.reject(
        [into_words(e.into), released_words(e.released), waits_words(stood ++ cleared ++ moved)],
        &is_nil/1
      ),
      " "
    )
  end

  defp into_words("triage"), do: "Back in triage, attached to nothing."
  defp into_words(_backlog), do: nil

  defp released_words(none) when none in [nil, []], do: nil

  defp released_words(ns),
    do: "Its drop released #{Enum.map_join(ns, ", ", &"T#{&1}")}, which stay released."

  defp waits_words([]), do: nil
  defp waits_words(lines), do: "It " <> Enum.join(lines, "; it ") <> "."

  defp imported_note(0), do: nil
  defp imported_note(start), do: "Imported with layers 1–#{start} done, carrying no approvals."

  # Its import, and where an adjacent task was found (sunna#156).
  defp opened_note(start, e) do
    found =
      case {source(e, :task), source(e, :act)} do
        {nil, _act} -> nil
        {n, nil} -> "Found while working on task ##{n}."
        {n, act} -> "Found while working on task ##{n}, #{act}."
      end

    case Enum.reject([imported_note(start), found], &is_nil/1) do
      [] -> nil
      lines -> Enum.join(lines, " ")
    end
  end

  defp source(%{source: %{} = source}, key), do: Household.get(source, key)
  defp source(_e, _key), do: nil

  defp stringify(layers),
    do: Enum.map(layers, fn layer -> Enum.map(layer, &stringify_spec/1) end)

  defp stringify_spec(spec), do: Map.new(spec, fn {k, v} -> {to_string(k), v} end)

  # A session's row as it opens (sunna#264): the fire as frozen, its
  # firing conversation's key never shown, and an empty record.
  defp session_row(nil), do: nil

  defp session_row(session),
    do:
      session
      |> stringify_spec()
      |> Map.merge(%{"entries" => [], "turns_spent" => 0, "ended" => [], "letters" => []})

  # One change to a session's row, read and written in the fold.
  defp session(multi, e, fun) do
    Multi.run(multi, {:session, e.task}, fn repo, _ ->
      case repo.get_by(S.Task, household_id: e.id, number: e.task) do
        %S.Task{session: %{} = s} = row ->
          repo.update(Ecto.Changeset.change(row, session: fun.(s)))

        _none ->
          {:ok, nil}
      end
    end)
  end

  defp who(actor), do: "#{kind(actor)}:#{actor_id(actor)}"

  defp kind(%{kind: kind}), do: to_string(kind)
  defp kind(_none), do: "platform"

  defp actor_id(%{id: id}), do: id
  defp actor_id(_none), do: nil

  # Each entry's rank its place, each batch's tasks ranked within it
  # (sunna#264), written only where a row's place, batch or open state
  # differs from what it holds: a move rewrites what moved, not every
  # task of the backlog.
  defp arrange(multi, h, entries) do
    Multi.run(multi, :arrange, fn repo, _changes ->
      tasks =
        repo.all(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(x in S.Task,
            where:
              x.household_id == ^h and is_nil(x.checkin) and x.status == "open" and
                is_nil(x.archived_at),
            select: {x.number, {x.batch, x.rank, x.open}}
          )
        )
        |> Map.new()

      batches =
        repo.all(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(b in S.Batch, where: b.household_id == ^h, select: {b.number, {b.rank, b.open}})
        )
        |> Map.new()

      entries
      |> Enum.with_index()
      |> Enum.each(fn {entry, i} -> arranged_entry(repo, h, entry, i, tasks, batches) end)

      {:ok, :arranged}
    end)
  end

  defp arranged_entry(repo, h, %{"batch" => n, "tasks" => members} = entry, i, tasks, batches) do
    set = [rank: i, open: entry["open"] == true]

    if batches[n] != {set[:rank], set[:open]},
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      do:
        repo.update_all(from(b in S.Batch, where: b.household_id == ^h and b.number == ^n),
          set: set
        )

    for {t, j} <- Enum.with_index(members),
        Map.has_key?(tasks, t),
        tasks[t] != {n, j, false},
        do: placed(repo, h, t, batch: n, rank: j, open: false)
  end

  defp arranged_entry(repo, h, %{"task" => t} = entry, i, tasks, _batches) do
    open = entry["open"] == true

    if Map.has_key?(tasks, t) and tasks[t] != {nil, i, open},
      do: placed(repo, h, t, batch: nil, rank: i, open: open)
  end

  defp arranged_entry(_repo, _h, _entry, _i, _tasks, _batches), do: :ok

  defp placed(repo, h, t, set),
    do:
      repo.update_all(
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(x in S.Task,
          where:
            x.household_id == ^h and x.number == ^t and is_nil(x.checkin) and x.status == "open" and
              is_nil(x.archived_at)
        ),
        set: set
      )

  # An entry as the store gives it back, its keys read as strings.
  defp plain(entry) when is_map(entry), do: Map.new(entry, fn {k, v} -> {to_string(k), v} end)
  defp plain(other), do: other

  defp place(multi, h, t, set),
    do:
      Multi.update_all(
        multi,
        {:place, t},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(x in S.Task,
          where:
            x.household_id == ^h and x.number == ^t and is_nil(x.checkin) and x.status == "open" and
              is_nil(x.archived_at)
        ),
        set: set
      )

  # Her coder in its one spelling (sunna#217): an event built from an
  # aggregate's state, or a snapshot taken before the rename, may still
  # carry claude-code:<id>; the row always says coder:<id>, so a read
  # comparing assignees finds it (sunna#265's handoffs among them).
  defp coder(assignee), do: Events.coder_alias_upcast(assignee)
end
