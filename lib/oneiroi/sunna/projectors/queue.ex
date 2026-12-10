defmodule Oneiroi.Sunna.Projectors.Queue do
  @moduledoc """
  Folds the house queue (sunna#80) into its rows: projects, tasks,
  activities, each activity's history, templates and the queue's state.
  After every change to a task its activities' `view` (ready, waiting,
  or their own status) and the task's open layer are read again off the
  rows by `Oneiroi.Sunna.QueueGraph`, so the screens filter on a column
  and never recompute the layers.
  """
  use Oneiroi.Projection, name: "sunna_queue"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.QueueGraph
  alias Oneiroi.Sunna.QueueStore, as: S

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
      layers: %{"layers" => stringify(e.layers)},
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
          act_id: Queue.get(spec, :id),
          task: e.number,
          layer: i,
          position: j,
          name: Queue.get(spec, :name),
          slot: Queue.get(spec, :slot),
          type: Queue.get(spec, :type),
          assignee: Queue.get(spec, :assignee),
          status: if(imported, do: "done", else: "pending"),
          view: if(imported, do: "done", else: "waiting"),
          artifact: Queue.get(spec, :artifact),
          destination: Queue.get(spec, :destination),
          action: Queue.get(spec, :action),
          optional: Queue.get(spec, :optional) == true,
          throwback: Queue.get(spec, :throwback),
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
      for link <- Enum.uniq_by(List.wrap(e.links), &Queue.doc_key/1) do
        %{
          household_id: e.id,
          task: e.number,
          key: Queue.doc_key(link),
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
  end)

  fold(%E.ActivityTaken{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "active", assignee: e.assignee)
    |> history(e, e.act, "taken", nil, nil, nil)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ActivityDone{} = e, _metadata, fn multi ->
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

  fold(%E.ActivitySkipped{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "skipped", waits_on: nil, reason: nil, note: e.note)
    |> history(e, e.act, "skipped", nil, nil, e.note)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ActivityBlocked{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "blocked", waits_on: e.waits_on, reason: e.reason)
    |> history(e, e.act, "blocked", nil, nil, e.reason)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ActivityReopened{} = e, _metadata, fn multi ->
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
    |> history(e, e.act, if(e.released, do: "released", else: "reopened"), nil, nil, e.note)
    |> refresh(e.id, e.task, e.at)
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
    |> then(fn multi ->
      Enum.reduce(acts, multi, &history(&2, e, &1, "returned to waiting", nil, nil, note))
    end)
    |> refresh(e.id, e.task, e.at)
  end)

  # A promotion's later activities on the same document now work on the
  # house copy (sunna#133).
  fold(%E.ArtifactRepointed{} = e, _metadata, fn multi ->
    acts = List.wrap(e.acts)
    note = "#{e.act} promoted #{e.from} to the house as #{e.to}"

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

  fold(%E.ActivityFailed{} = e, _metadata, fn multi ->
    multi
    |> act(e, status: "failed", reason: e.what)
    |> history(e, e.act, "failed", nil, nil, e.what)
    |> refresh(e.id, e.task, e.at)
  end)

  fold(%E.ActivityAssigned{} = e, _metadata, fn multi ->
    multi
    |> act(e, assignee: e.assignee, handed_off: false)
    |> history(e, e.act, "assigned", e.assignee, nil, e.note)
  end)

  fold(%E.ActivityHandedOff{} = e, _metadata, fn multi ->
    multi
    |> act(e, handed_off: true, note: e.note)
    |> history(e, e.act, "handed off", nil, nil, e.note)
    |> refresh(e.id, e.task, e.at)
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
      set: [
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
      ]
    )
    |> kept(e, returned)
    |> refresh(e.id, e.task, e.at)
  end)

  # The refusal's line naming the questions it kept (sunna#195): every
  # finished question in the layers it sent back, after its target's, that
  # is not on its returned list. Read off the rows as they stand, so a
  # refusal recorded before #195, whose list held them, names none.
  defp kept(multi, e, returned) do
    Multi.run(multi, {:kept, e.act}, fn repo, _ ->
      case kept_questions(repo, e, returned) do
        [] ->
          {:ok, nil}

        kept ->
          words = Enum.map_join(kept, ", ", &"#{&1.act_id} #{kept_word(&1.status)}")

          repo.insert(%S.History{
            household_id: e.id,
            act_id: e.act,
            task: e.task,
            what: "kept",
            note: words,
            actor_kind: kind(e.actor),
            actor_id: actor_id(e.actor),
            at: e.at
          })
      end
    end)
  end

  defp kept_questions(repo, e, returned) do
    case kept_range(repo, e) do
      {from, to} -> finished_questions(repo, e, from, to, returned)
      nil -> []
    end
  end

  # The layers a refusal sent back: after its target's, to its own.
  defp kept_range(repo, e) do
    layers =
      repo.all(
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(a in S.Activity,
          where: a.household_id == ^e.id and a.task == ^e.task,
          where: a.act_id in ^[e.act, e.return_to || ""],
          select: {a.act_id, a.layer}
        )
      )
      |> Map.new()

    with from when is_integer(from) <- layers[e.return_to],
         to when is_integer(to) and from < to <- layers[e.act],
         do: {from, to},
         else: (_none -> nil)
  end

  defp finished_questions(repo, e, from, to, returned) do
    repo.all(
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity,
        where: a.household_id == ^e.id and a.task == ^e.task and a.type == "question",
        where: a.layer > ^from and a.layer <= ^to,
        where: a.status in ["done", "skipped"] and a.act_id not in ^returned,
        order_by: [a.layer, a.position],
        select: %{act_id: a.act_id, status: a.status}
      )
    )
  end

  defp kept_word("done"), do: "answered"
  defp kept_word(status), do: status

  # A question beside the step that asks it (sunna#157), in that step's
  # layer after its last activity; the asking step's record says it was
  # asked, and nothing else on it changes.
  fold(%E.QuestionAdded{} = e, _metadata, fn multi ->
    owner = if e.owner, do: "; the task's owner is #{e.owner}", else: ""

    multi
    |> Multi.run(:question, fn repo, _ ->
      %{layer: layer} =
        repo.get_by!(S.Activity, household_id: e.id, act_id: e.asks)

      position =
        repo.one(
          # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
          from(a in S.Activity,
            where: a.household_id == ^e.id and a.task == ^e.task and a.layer == ^layer,
            select: max(a.position)
          )
        ) || 0

      repo.insert(
        %S.Activity{
          household_id: e.id,
          act_id: e.act,
          task: e.task,
          layer: layer,
          position: position + 1,
          name: e.name,
          type: "question",
          assignee: e.answerer,
          status: "pending",
          view: "waiting",
          asks: e.asks,
          decision: e.decision,
          updated_at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:household_id, :act_id]
      )
    end)
    |> history(e, e.act, "asked", nil, nil, "for #{e.answerer}: #{e.decision}")
    |> history(
      e,
      e.asks,
      "question asked",
      nil,
      nil,
      "#{e.act} to #{e.answerer}: #{e.decision}#{owner}"
    )
    |> refresh(e.id, e.task, e.at)
  end)

  # The answer onto the asking step's record (sunna#157), so its next run
  # reads it; the question's own row is done by its `ActivityDone`.
  fold(%E.QuestionAnswered{} = e, _metadata, fn multi ->
    history(multi, e, e.asks, "answered", nil, nil, "#{e.act}: #{e.answer}")
  end)

  # A question passed to a witness by its resident answerer (sunna#178):
  # he holds it now, her note kept on it and in its history.
  fold(%E.QuestionRouted{} = e, _metadata, fn multi ->
    multi
    |> act(e,
      assignee: e.to,
      handed_off: false,
      routed_from: e.from,
      routed_note: e.note,
      routed_at: e.at
    )
    |> history(e, e.act, "routed", e.to, nil, e.note)
  end)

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

  # A note-only move (sunna#159): in the history, nothing else.
  fold(%E.TaskNoted{} = e, _metadata, fn multi ->
    history(multi, e, nil, "noted", nil, nil, e.note)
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
    |> Multi.run(:placed, fn repo, _ ->
      for {spec, i, j} <- placed do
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
        key: Queue.doc_key(e.citation),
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
    key = Queue.doc_key(e.citation)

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
    |> history(e, nil, "completed", nil, nil, nil)
  end)

  fold(%E.TaskDropped{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [status: "dropped", completed_at: e.at, open_layer: nil, note: e.note]
    )
    |> history(e, nil, "dropped", nil, nil, e.note)
  end)

  fold(%E.TaskArchived{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: [archived_at: e.at, note: e.note]
    )
    |> history(e, nil, "archived", nil, nil, e.note)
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
        set_at: e.at
      },
      on_conflict: {:replace, [:reason, :set_by, :set_at]},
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

  fold(%E.BatchMade{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :batch,
      %S.Batch{household_id: e.id, number: e.number, name: e.name, made_at: e.at},
      on_conflict: :nothing,
      conflict_target: [:household_id, :number]
    )
  end)

  # The arrangement (sunna#103): each entry's rank its place; a batch's
  # tasks ranked within it; a task left out keeps where it was.
  fold(%E.BacklogArranged{} = e, _metadata, fn multi ->
    e.entries
    |> Enum.map(&plain/1)
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {entry, i}, multi -> arrange(multi, e.id, entry, i) end)
  end)

  fold(%E.QueuePaused{} = e, _metadata, fn multi ->
    state(multi, e.id, paused: true, paused_at: e.at, note: e.note)
  end)

  fold(%E.QueueResumed{} = e, _metadata, fn multi ->
    state(multi, e.id, paused: false, paused_at: nil, note: e.note)
  end)

  # The household's M (sunna#162, #179), read at every claim and every N
  # set of its residents.
  fold(%E.HouseholdRunsSet{} = e, _metadata, fn multi ->
    state(multi, e.id, work_runs: e.runs)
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
      set: [
        status: "pending",
        waits_on: nil,
        reason: nil,
        handed_off: false,
        awaiting_merge: false,
        awaiting_release: false,
        note: e.words,
        updated_at: e.at
      ]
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
      "Cancelled by the document reset#{reason_words(e.reason)}; #{e.holder} is told."
    )
  end)

  fold(%E.QuestionClosed{} = e, _metadata, fn multi ->
    history(
      multi,
      e,
      e.act,
      "closed unanswered",
      e.answerer,
      nil,
      "Closed unanswered by the document reset#{reason_words(e.reason)}: it no longer waits on #{e.answerer}, and the work goes by the asker's lean."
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
          act_id: Queue.get(spec, :id),
          task: e.task,
          layer: i,
          position: j,
          name: Queue.get(spec, :name),
          slot: Queue.get(spec, :slot),
          type: Queue.get(spec, :type),
          assignee: Queue.get(spec, :assignee),
          status: "pending",
          view: "waiting",
          artifact: Queue.get(spec, :artifact),
          destination: Queue.get(spec, :destination),
          action: Queue.get(spec, :action),
          optional: Queue.get(spec, :optional) == true,
          throwback: Queue.get(spec, :throwback),
          imported: false,
          updated_at: e.at
        }
      end

    task_set =
      [
        template_version: e.version_after,
        resolve_conflicts: resolves_conflicts?(e.template, e.layers),
        bounces: 0,
        escalated: false,
        escalation_act: nil
      ] ++ if(e.kind == "template", do: [forked: false], else: [])

    multi
    |> Multi.delete_all(
      :reset_acts,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(a in S.Activity, where: a.household_id == ^e.id and a.task == ^e.task)
    )
    |> Multi.insert_all(:reset_rows, S.Activity, rows)
    |> Multi.update_all(
      :reset_task,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
      from(t in S.Task, where: t.household_id == ^e.id and t.number == ^e.task),
      set: task_set
    )
    |> fact(e, "reset", e.kind, nil, %{
      kind: e.kind,
      template: e.template,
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

  defp reason_words(nil), do: ""
  defp reason_words(reason), do: " (#{reason})"

  defp reset_words(e) do
    who = if e.kind == "template", do: "Template reset", else: "Documents reset"

    parts =
      [
        "#{who} by #{who(e.actor)}: #{e.template || "no template"} version #{e.version_before || "unknown"} → #{e.version_after || "unknown"}.",
        list_words("Detached", List.wrap(e.detached), & &1),
        list_words(
          "Cancelled",
          List.wrap(e.cancelled),
          &"#{Queue.get(&1, :act_id)} (#{Queue.get(&1, :holder)})"
        ),
        list_words(
          "Closed unanswered",
          List.wrap(e.closed),
          &"#{Queue.get(&1, :act_id)} (#{Queue.get(&1, :answerer)})"
        ),
        e.reason && "Reason: #{e.reason}."
      ]

    parts |> Enum.reject(&is_nil/1) |> Enum.join(" ")
  end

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
    do: Enum.any?(List.flatten(layers), &(Queue.get(&1, :type) == "resolve-conflicts"))

  defp resolves_conflicts?(_template, _layers), do: false

  defp place(repo, e, spec, i, j) do
    id = Queue.get(spec, :id)

    set = [
      layer: i,
      position: j,
      name: Queue.get(spec, :name),
      slot: Queue.get(spec, :slot),
      type: Queue.get(spec, :type),
      assignee: Queue.get(spec, :assignee),
      artifact: Queue.get(spec, :artifact),
      destination: Queue.get(spec, :destination),
      action: Queue.get(spec, :action),
      optional: Queue.get(spec, :optional) == true,
      throwback: Queue.get(spec, :throwback),
      updated_at: e.at
    ]

    # A new holder starts from her own handoff (sunna#117).
    assignee = set[:assignee]

    set =
      case repo.get_by(S.Activity, household_id: e.id, act_id: id) do
        %{assignee: old} when old != assignee -> set ++ [handed_off: false]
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

  defp act(multi, e, set),
    do:
      Multi.update_all(
        multi,
        {:act, e.act},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(a in S.Activity, where: a.household_id == ^e.id and a.act_id == ^e.act),
        set: set ++ [updated_at: e.at]
      )

  defp history(multi, e, act_id, what, outcome, pin, note) do
    Multi.insert(multi, {:history, what, act_id}, %S.History{
      household_id: e.id,
      act_id: act_id,
      task: Map.get(e, :task) || Map.get(e, :number),
      what: what,
      outcome: outcome,
      pin: pin,
      note: note,
      actor_kind: kind(e.actor),
      actor_id: actor_id(e.actor),
      at: e.at
    })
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
      layers:
        rows
        |> Enum.group_by(& &1.layer, & &1.act_id)
        |> Enum.sort()
        |> Enum.map(&elem(&1, 1))
    }

    acts = Map.new(rows, &{&1.act_id, %{id: &1.act_id, status: &1.status}})
    open = QueueGraph.open_layer(task, acts)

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
    view = Atom.to_string(QueueGraph.view(acts[row.act_id], task, acts))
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

  defp source(%{source: %{} = source}, key), do: Queue.get(source, key)
  defp source(_e, _key), do: nil

  defp stringify(layers),
    do: Enum.map(layers, fn layer -> Enum.map(layer, &stringify_spec/1) end)

  defp stringify_spec(spec), do: Map.new(spec, fn {k, v} -> {to_string(k), v} end)

  defp who(actor), do: "#{kind(actor)}:#{actor_id(actor)}"

  defp kind(%{kind: kind}), do: to_string(kind)
  defp kind(_none), do: "platform"

  defp actor_id(%{id: id}), do: id
  defp actor_id(_none), do: nil

  defp arrange(multi, h, %{"batch" => n, "tasks" => tasks} = entry, i) do
    multi =
      Multi.update_all(
        multi,
        {:batch, n},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(b in S.Batch, where: b.household_id == ^h and b.number == ^n),
        set: [rank: i, open: entry["open"] == true]
      )

    tasks
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {t, j}, multi ->
      place(multi, h, t, batch: n, rank: j, open: false)
    end)
  end

  defp arrange(multi, h, %{"task" => t} = entry, i),
    do: place(multi, h, t, batch: nil, rank: i, open: entry["open"] == true)

  defp arrange(multi, _h, _entry, _i), do: multi

  # An entry as the store gives it back, its keys read as strings.
  defp plain(entry) when is_map(entry), do: Map.new(entry, fn {k, v} -> {to_string(k), v} end)
  defp plain(other), do: other

  defp place(multi, h, t, set),
    do:
      Multi.update_all(
        multi,
        {:place, t},
        # oneiroi:allow projector_scope: the household's id is unique across the store, and every row is within it
        from(x in S.Task, where: x.household_id == ^h and x.number == ^t),
        set: set
      )
end
