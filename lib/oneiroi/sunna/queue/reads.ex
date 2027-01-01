defmodule Oneiroi.Sunna.Queue.Reads do
  @moduledoc """
  The house queue's reads (sunna#80): who its members are and who
  builds, a task's documents and the tasks a document belongs to, and
  the projects, templates, tasks, backlog, activities and waiting lists
  the screens, the tools and the work lines read.

  Rows are read under the platform scope by name (gaia#17's rule); the
  caller has already checked the household is the reader's.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue, as: S

  # A task's number is a Postgres integer: no task has a larger one.
  @largest_number 2_147_483_647

  # ---- membership ----

  @doc "The household a member actor is in, or nil."
  def household_of(%Actor{} = actor), do: Gaia.household_of(actor)

  @doc "The members as the queue names them: `resident:<id>` or `witness:<id>`, with the house's name for each; a succession workspace's queue its roster (sunna#135)."
  def members(household_id) do
    for m <- Space.members(household_id) do
      %{
        assignee: "#{m.kind}:#{m.id}",
        kind: m.kind,
        id: m.id,
        name: m.name,
        builder: to_string(m.kind) == "resident" and coder_attached?(m.id)
      }
    end
  end

  @doc """
  Whether a resident's primary coder is attached (sunna#217): a
  conversation of hers opened by that runtime. A secondary alone never
  makes her a builder. With no coder adapter registered, her primary is
  Claude Code, as it was before coders had roles.
  """
  def coder_attached?(resident_id),
    do: Kumbukumbu.runtime_attached?(resident_id, primary_runtime(resident_id))

  @doc "Her primary coder's runtime (sunna#218): the roles', else Claude Code's."
  def primary_runtime(resident_id),
    do: AgathosDaimon.coders(resident_id).primary || "claude-code"

  @doc """
  The residents who build (sunna#117, sunna#217): those whose primary
  coder is attached. Only their coder holds an implement.
  """
  def builders(household_id) do
    for %{builder: true, id: id} <- members(household_id), do: id
  end

  # ---- waiting across tasks (sunna#124) ----

  @doc """
  The house's tasks and what each waits on, for a task wait's cycle check
  (sunna#144): `%{known: [number], waits: %{number => [number]}}`, every
  task's waits, dropped and archived tasks' included.
  """
  def waits(household_id) do
    Scope.platform(fn ->
      known =
        Repo.all(from(t in S.Task, where: t.household_id == ^household_id, select: t.number))

      task_waits =
        Repo.all(
          from(w in S.TaskWait,
            where: w.household_id == ^household_id,
            select: {w.task, w.waits_on}
          )
        )

      # The tasks in triage, each with the step it is attached to, for
      # the waits on them (sunna/queue#8).
      triage =
        Repo.all(
          from(t in S.Task,
            where: t.household_id == ^household_id and t.triage == "open",
            select: {t.number, t.filing, t.source_task}
          )
        )
        |> Map.new(fn {n, f, source} -> {n, (f || %{})["attached"] || named_source(source)} end)

      %{
        known: known,
        waits: Enum.group_by(task_waits, &elem(&1, 0), &elem(&1, 1)),
        triage: triage
      }
    end)
  end

  # An unattached filing that named a source task: that task may still
  # wait on it (sunna/queue#8, #11), though no step is held.
  defp named_source(n) when is_integer(n), do: %{"task" => n, "act" => nil}
  defp named_source(_n), do: nil

  @doc """
  The tasks a task waits on now, of either kind, read off its rows as a
  platform act reads them just before it acts (sunna/queue#56).
  """
  def waits_on(household_id, number) do
    Scope.platform(fn ->
      Repo.all(
        from(w in S.TaskWait,
          where: w.household_id == ^household_id and w.task == ^number,
          order_by: w.waits_on,
          select: w.waits_on
        )
      )
    end)
  end

  @doc """
  What each task waits on (sunna#144): task number → `[%{number, title,
  reason, set_by, set_at}]`, for the tasks given, or every task's.
  """
  def task_waits(household_id, numbers \\ nil) do
    Scope.platform(fn ->
      query =
        from(w in S.TaskWait,
          join: t in S.Task,
          on: t.household_id == w.household_id and t.number == w.waits_on,
          where: w.household_id == ^household_id,
          order_by: [w.task, w.waits_on],
          select:
            {w.task,
             %{
               number: w.waits_on,
               title: t.title,
               reason: w.reason,
               set_by: w.set_by,
               set_at: w.set_at,
               spin_off: w.spin_off
             }}
        )

      query =
        if is_list(numbers), do: from([w, _t] in query, where: w.task in ^numbers), else: query

      query |> Repo.all() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    end)
  end

  # ---- documents ----

  @doc """
  Each task's documents (sunna#91), by task number: the documents its
  activities work on, each under its slot's name (an unfilled slot with
  no citation), then those attached to it, one per document (its path
  without the pin).
  """
  def documents(household_id, numbers) when is_list(numbers) do
    Scope.platform(fn ->
      acts =
        Repo.all(
          from(a in S.Activity,
            where: a.household_id == ^household_id and a.task in ^numbers,
            order_by: [a.task, a.layer, a.position],
            select: {a.task, a.slot, a.artifact}
          )
        )

      attached =
        Repo.all(
          from(d in S.Document,
            where: d.household_id == ^household_id and d.task in ^numbers,
            order_by: [d.task, d.attached_at],
            select: {d.task, d.role, d.citation}
          )
        )

      (Enum.map(acts, &worked_on/1) ++ Enum.map(attached, &attached_doc/1))
      |> Enum.reject(&is_nil/1)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {n, docs} -> {n, Enum.uniq_by(docs, & &1.key)} end)
    end)
  end

  defp worked_on({_task, _slot, nil}), do: nil

  defp worked_on({task, slot, "slot:" <> name}),
    do: {task, %{role: slot || name, citation: nil, key: "slot:" <> name, attached: false}}

  defp worked_on({task, slot, artifact}),
    do:
      {task,
       %{
         role: slot || "worked on",
         citation: artifact,
         key: Household.doc_key(artifact),
         attached: false
       }}

  defp attached_doc({task, role, citation}),
    do:
      {task, %{role: role, citation: citation, key: Household.doc_key(citation), attached: true}}

  @doc """
  The open tasks a document belongs to (sunna#91), by its citation with
  or without a pin: attached to it, or worked on by one of its
  activities. Each `%{number, title, project}`.
  """
  def tasks_for_document(household_id, citation) do
    key = Household.doc_key(to_string(citation))

    Scope.platform(fn ->
      attached =
        from(d in S.Document,
          where: d.household_id == ^household_id and d.key == ^key,
          select: d.task
        )

      # An activity names it as written, with its `.md` or without
      # (sunna#108).
      bare = String.replace_suffix(key, ".md", "")

      worked =
        from(a in S.Activity,
          where:
            a.household_id == ^household_id and
              (a.artifact in ^[key, bare] or like(a.artifact, ^(key <> "@%")) or
                 like(a.artifact, ^(bare <> "@%"))),
          select: a.task
        )

      numbers = Repo.all(attached) ++ Repo.all(worked)

      Repo.all(
        from(t in S.Task,
          where: t.household_id == ^household_id and t.number in ^Enum.uniq(numbers),
          order_by: [desc: t.status == "open", desc: t.number],
          select: %{
            number: t.number,
            title: t.title,
            project: t.project,
            status: t.status,
            labels: t.labels,
            priority: t.priority,
            mark: t.mark
          }
        )
      )
    end)
  end

  # ---- reads ----

  @doc """
  Every review waiting on its pull request's merge, in every household
  (sunna#118), for the platform's watch: household, task, act, the PR's
  citation and the approved pin.
  """
  def awaiting_merge do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where: a.awaiting_merge and a.status == "active" and t.status == "open",
          select: %{
            household: a.household_id,
            task: a.task,
            act: a.act_id,
            artifact: a.artifact,
            pin: a.approved_pin,
            destination: a.destination
          }
        )
      )
    end)
  end

  @doc """
  Every household with a release step on any task, in any state (brain#170):
  the households whose work goes through staging into main, for the
  platform's release pull request. Read whatever the steps' state, so a
  merge into staging by hand or with no task behind it still gets one.
  """
  def release_households do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where: a.type == "release",
          distinct: true,
          select: a.household_id
        )
      )
    end)
  end

  @doc """
  The house tasks holding any of these pull requests on a step (apsu#100,
  the release pull request's changelog): `pulls` full citations
  (sunna#212), each matched against every step's artifact in whatever
  spelling it was stored (full, address or the legacy `github:pr/<n>`
  naming `pulls_repo`), and answered with the task's number and title,
  nothing more. A succession workspace's tasks are left out, and a task
  holding one on several steps is named once.
  """
  def tasks_holding(pulls, pulls_repo) when is_list(pulls) do
    # A repository's name is matched without its case, as GitHub does.
    wanted = Map.new(pulls, &{String.downcase(&1), &1})

    rows =
      if pulls == [],
        do: [],
        else:
          Scope.platform(fn ->
            Repo.all(
              from(a in S.Activity,
                join: t in S.Task,
                on: t.household_id == a.household_id and t.number == a.task,
                where: like(a.artifact, "%pr/%") or like(a.artifact, "%/pull/%"),
                select: %{
                  key: a.household_id,
                  artifact: a.artifact,
                  task: t.number,
                  title: t.title
                }
              )
            )
          end)

    held =
      for r <- rows,
          {:ok, %{full: full}} <- [Oneiroi.Ref.pull_request(r.artifact, pulls_repo)],
          {:ok, pr} <- [Map.fetch(wanted, String.downcase(full))],
          do: %{key: r.key, pr: pr, task: r.task, title: r.title}

    houses =
      for key <- held |> Enum.map(& &1.key) |> Enum.uniq(),
          not Space.workspace?(key),
          into: MapSet.new(),
          do: key

    for(r <- held, MapSet.member?(houses, r.key), do: Map.delete(r, :key)) |> Enum.uniq()
  end

  @doc """
  Every release step waiting on main (sunna#161), in every household, for
  the platform's watch (brain#164): household, task, act, the pull
  request's citation and the branch it is released into.
  """
  def awaiting_release do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where:
            a.awaiting_release and a.status == "active" and a.type == "release" and
              t.status == "open",
          select: %{
            household: a.household_id,
            task: a.task,
            act: a.act_id,
            artifact: a.artifact,
            destination: a.destination
          }
        )
      )
    end)
  end

  @doc "The queue's state: paused or not (sunna#94)."
  def state(household_id), do: State.get(household_id)

  @doc "The household's projects, open first, then by name."
  def projects(household_id) do
    Scope.platform(fn ->
      Repo.all(
        from(p in S.Project,
          where: p.household_id == ^household_id,
          order_by: [desc: p.status == "open", asc: p.name]
        )
      )
    end)
  end

  @doc "The household's templates by name."
  def templates(household_id) do
    Scope.platform(fn ->
      Repo.all(
        from(t in S.Template,
          where: t.household_id == ^household_id,
          order_by: t.name
        )
      )
    end)
  end

  @doc "One template, or nil."
  def template(household_id, name) do
    Scope.platform(fn -> Repo.get_by(S.Template, household_id: household_id, name: name) end)
  end

  @doc "The task a schedule opened for an occurrence, by its project and slug, or nil (sunna/checkins#3)."
  def scheduled_task(h, project, slug),
    do:
      Scope.platform(fn ->
        Repo.one(
          from(t in S.Task,
            where:
              t.household_id == ^h and t.project == ^project and t.slug == ^slug and
                not is_nil(t.checkin)
          )
        )
      end)

  @doc "The open tasks a schedule opened, by its scope and key, whatever their template (sunna/checkins#4)."
  def open_scheduled(h, s),
    do:
      Scope.platform(fn ->
        Repo.all(
          from(t in S.Task,
            where:
              t.household_id == ^h and t.status == "open" and t.checkin["scope"] == ^s["scope"] and
                t.checkin["key"] == ^s["key"]
          )
        )
      end)

  @doc "The tasks, open first and newest first, optionally of one project."
  def tasks(household_id, opts \\ []) do
    Scope.platform(fn ->
      query =
        from(t in S.Task,
          where: t.household_id == ^household_id and is_nil(t.archived_at),
          order_by: [desc: t.status == "open", desc: t.number]
        )

      query =
        case opts[:project] do
          nil -> query
          slug -> from(t in query, where: t.project == ^slug)
        end

      labels = Backlog.board_labels(Repo.get(S.State, household_id))
      Enum.map(Repo.all(query), &Backlog.board_classified(&1, labels))
    end)
  end

  @doc """
  Every activity of the household's tasks, archived ones too, that holds
  an artifact or a result: `%{task, act, artifact, result}`, for the
  citation migration's respelling (sunna#212, seshat#150).
  """
  def artifacts(household_id),
    do:
      Scope.platform(fn ->
        Repo.all(
          from(a in S.Activity,
            where:
              a.household_id == ^household_id and
                (not is_nil(a.artifact) or not is_nil(a.result)),
            order_by: [a.task, a.act_id],
            select: %{task: a.task, act: a.act_id, artifact: a.artifact, result: a.result}
          )
        )
      end)

  @doc """
  The backlog (sunna#264): the open tasks' entries in priority order,
  each a batch (its number, name and tasks in order) or a task in no
  batch, and whether it is open, the top always open; and what finished,
  newest first, tasks only. A task or batch never arranged
  goes to the bottom, closed, in the order it was made.
  """
  def backlog(household_id) do
    revision = backlog_revision(household_id)
    backlog = backlog_entries(household_id)

    if revision == backlog_revision(household_id),
      do: Map.put(backlog, :revision, revision),
      else: backlog(household_id)
  end

  defp backlog_revision(household_id) do
    Scope.platform(fn ->
      Repo.one(
        from(s in S.State, where: s.household_id == ^household_id, select: s.backlog_revision)
      )
    end) || ""
  end

  defp backlog_entries(household_id) do
    board = Scope.platform(fn -> Backlog.board_load(Repo, household_id) end)

    %{
      entries: Backlog.board_entries(board),
      finished:
        Enum.map(
          Backlog.board_finished(board),
          &Map.take(&1, [:kind, :number, :batch, :batch_deleted, :at, :status])
        )
    }
  end

  @doc """
  One task as its page reads it (§2.4): the task, its layers of
  activities in order, its history oldest first, its closed line
  (sunna#147, nil while open), what it waits on and the tasks waiting on
  it (sunna#144), its questions in asking order, each beside its asking
  step and never in the layers (sunna#197), and how many are open
  (client#85). Nil when none, and for a number no task could have, larger
  than a task's number column holds (seshat/turns#4): the words of a post
  name such numbers, and the lookup would fail after the post was saved.
  """
  def task(_household_id, number) when is_integer(number) and number > @largest_number, do: nil

  def task(household_id, number) do
    Scope.platform(fn ->
      case Repo.get_by(S.Task, household_id: household_id, number: number) do
        nil ->
          nil

        task ->
          acts =
            Repo.all(
              from(a in S.Activity,
                where: a.household_id == ^household_id and a.task == ^number,
                order_by: [a.layer, a.position]
              )
            )

          history =
            Repo.all(
              from(h in S.History,
                where: h.household_id == ^household_id and h.task == ^number,
                order_by: [h.at, h.event_number, h.ordinal, h.id]
              )
            )

          questions = task_questions(household_id, number)

          waiting_tasks =
            Repo.all(
              from(w in S.TaskWait,
                join: t in S.Task,
                on: t.household_id == w.household_id and t.number == w.task,
                where: w.household_id == ^household_id and w.waits_on == ^number,
                order_by: w.task,
                select: %{number: w.task, title: t.title, reason: w.reason, set_at: w.set_at}
              )
            )

          facts =
            Repo.all(
              from(f in S.Fact,
                where: f.household_id == ^household_id and f.task == ^number,
                order_by: [f.at, f.id]
              )
            )

          %{
            task:
              Backlog.board_classified(
                task,
                Backlog.board_labels(Repo.get(S.State, household_id))
              ),
            layers: acts |> Enum.group_by(& &1.layer) |> Enum.sort() |> Enum.map(&elem(&1, 1)),
            resets: resets(facts),
            merge: merge(task, facts, questions),
            frozen: frozen(acts),
            successors: successors(acts),
            history: history |> checkin_history() |> annotate_outcomes(),
            waivers: waivers(history),
            closed: closed_line(task, history),
            waits_on: Map.get(task_waits(household_id, [number]), number, []),
            waiting_tasks: waiting_tasks,
            # Its questions, each on its asking step, in asking order
            # (sunna#197), and how many are open (client#85).
            questions: Enum.map(questions, &question_view/1),
            open_questions: Enum.count(questions, &(&1.status == "open")),
            # What each activity's plugin suggests after it, advice only:
            # applying one is the gate act (sunna/queue#29).
            suggested_reviews:
              for(
                a <- acts,
                s = Rules.gates_suggested(a),
                s != [],
                into: %{},
                do: {a.act_id, s}
              )
          }
      end
    end)
    |> slot_waits(household_id)
  end

  defp checkin_history(history) do
    ended =
      for l <- history,
          # "check-in ..." on a run recorded before the generic name.
          l.what in ["run completed", "run failed", "check-in completed", "check-in failed"],
          into: %{},
          do: {l.act_id, l.id}

    Enum.map(history, fn
      %{what: start} = l when start in ["run start", "check-in start"] ->
        if Map.get(ended, l.act_id, 0) > l.id,
          do: l,
          else: %{l | note: "#{l.note} at #{DateTime.to_iso8601(l.at)}, end unrecorded"}

      l ->
        l
    end)
  end

  def annotate_outcomes(history) do
    {lines, _} =
      Enum.map_reduce(Enum.reverse(history), nil, fn
        %{what: "outcome changed"} = line, _ ->
          {line, line.at}

        line, nil ->
          {line, nil}

        line, at ->
          if line.pin || line.what in ~w(done decided skipped waived) ||
               String.ends_with?(line.what, " answered") do
            note =
              Enum.join(
                List.wrap(line.note) ++ ["of the outcome before #{DateTime.to_iso8601(at)}"],
                " · "
              )

            {%{line | note: note}, at}
          else
            {line, at}
          end
      end)

    Enum.reverse(lines)
  end

  @doc """
  A task's page with the folders its steps name (sunna/queue#40,
  seshat/citations#2): `folders`, activity id → `%{citation, pin, files}`
  for each activity whose artifact is a folder's citation at a commit,
  `files` its listing at that pin (each file's path, title and bytes),
  what a review of it is shown; read through the wake port, an activity
  whose folder cannot be read left out. Nil stays nil.
  """
  def with_folders(nil, _household_id), do: nil

  def with_folders(%{layers: layers} = page, household_id) do
    folders =
      for a <- List.flatten(layers),
          {slug, path, pin} <- List.wrap(folder_citation(a.artifact)),
          id = resident_slugged(household_id, slug),
          is_binary(id),
          {:ok, rows} <- [work_files(id, :listing, %{folder: path <> "/", at: pin})],
          into: %{} do
        {a.act_id,
         %{
           citation: a.artifact,
           pin: pin,
           files: Enum.map(rows, &Map.take(&1, [:path, :title, :bytes]))
         }}
      end

    Map.put(page, :folders, folders)
  end

  defp folder_citation(c) when is_binary(c) do
    case Regex.run(~r/\A([^:\/]+):folder\/(.+?)\/?@([0-9A-Za-z]+)\z/, c) do
      [_all, slug, path, pin] -> {slug, path, pin}
      nil -> nil
    end
  end

  defp folder_citation(_none), do: nil

  defp resident_slugged(household_id, slug) do
    Enum.find_value(members(household_id), fn
      %{kind: kind, id: id} when kind in [:resident, "resident"] ->
        case AgathosDaimon.fetch(id) do
          {:ok, %{slug: ^slug}} -> id
          _other -> nil
        end

      _witness ->
        nil
    end)
  end

  # Her work/ files through the wake port (`Oneiroi.Sunna.Wake`'s
  # `work_files/3`), named at the call so no compiler sees the edge.
  defp work_files(resident_id, op, args) do
    port = Oneiroi.Config.fetch!(:sunna, :wake)

    if Code.ensure_loaded?(port) and function_exported?(port, :work_files, 3),
      do: port.work_files(resident_id, op, args),
      else: {:unread, "no port gives her files"}
  end

  # Use the same cards and capacity snapshot the scheduler reads.
  defp slot_waits(nil, _household_id), do: nil

  defp slot_waits(%{task: task} = page, household_id) do
    cards = activities(household_id, %{task: task.number, views: ["ready", "active"]})
    waits = for %{slot_wait: %{} = wait, act: act} <- cards, into: %{}, do: {act, wait}

    holds =
      for c <- cards,
          not is_nil(Rules.work_decision_step_hold(c)),
          into: %{},
          do: {c.act, c.explanation}

    Map.merge(page, %{slot_waits: waits, scheduling_holds: holds})
  end

  @doc """
  The layer edit that removed an activity (sunna#85): its instant and
  actor, from the newest `LayersEdited` of the task's own stream that
  names it among its removed; nil for none. A follow's read (sunna#223),
  never on a page's.
  """
  def removed_by_edit(household_id, task, act_id) do
    case Oneiroi.EventStore.stream_forward("task-#{household_id}-#{task}") do
      {:error, _none} ->
        nil

      stream ->
        stream
        |> Enum.filter(fn
          %{data: %E.LayersEdited{removed: removed}} -> act_id in List.wrap(removed)
          _other -> false
        end)
        |> List.last()
        |> case do
          nil -> nil
          %{data: e} -> %{at: e.at, actor: e.actor}
        end
    end
  end

  @doc "A task's resets (sunna#205, #206), oldest first, each its inventory."
  def resets(facts) do
    for %{kind: "reset"} = f <- facts do
      d = f.data

      %{
        kind: d["kind"],
        at: f.at,
        actor_kind: f.actor_kind,
        actor_id: f.actor_id,
        reason: d["reason"],
        template: d["template"],
        template_before: Map.get(d, "template_before", d["template"]),
        version_before: d["version_before"],
        version_after: d["version_after"],
        record: d["record"] || [],
        slots: d["slots"] || %{},
        detached: d["detached"] || [],
        cancelled: d["cancelled"] || [],
        closed: d["closed"] || [],
        removed: d["removed"] || []
      }
    end
  end

  @doc """
  A task's merge-pass facts (sunna#204): nil for a task not on doc-to-pr's
  resolve-conflicts version; else the latest fact and all of them, the
  bounce count, the escalation and its open question, and the
  resolution's range-diff once a return whose approvals did not carry has
  a new head (sunna#202).
  """
  def merge(%S.Task{resolve_conflicts: true} = task, facts, questions) do
    rows = for f <- facts, f.kind in ["return", "refusal", "rerun", "lapsed"], do: f
    pass = Enum.map(rows, &fact/1)

    %{
      latest: List.last(pass),
      facts: pass,
      bounces: task.bounces || 0,
      escalated: task.escalated == true,
      escalation:
        if(
          task.escalated == true and
            Enum.any?(questions, &(&1.citation == task.escalation_act and &1.status == "open")),
          do: task.escalation_act
        ),
      range_diff: range_diff(Enum.zip(pass, Enum.map(rows, &(&1.data["carried"] == true))))
    }
  end

  def merge(_task, _facts, _questions), do: nil

  defp fact(f) do
    d = f.data

    %{
      kind: f.kind,
      reason: f.reason,
      pr: d["pr"],
      head: d["head"],
      approved_head: d["approved_head"],
      approved_base: d["approved_base"],
      failed_base: d["failed_base"],
      new_head: d["new_head"],
      new_base: d["new_base"],
      ahead: d["ahead"],
      bounces: d["bounces"],
      escalated: d["escalated"] == true,
      runs: d["runs"] || [],
      words: d["words"],
      at: f.at
    }
  end

  # The latest return whose approvals did not carry, once its new head is
  # named: old base and approved head against new base and head. Each
  # fact comes with whether its return left the approvals standing, as
  # the returns written before sunna/merge_pass#5 for a head behind
  # staging did; those carry unless a lapse follows (sunna#200, #202).
  defp range_diff(pass) do
    case Enum.find_index(Enum.reverse(pass), fn {f, _} ->
           f.kind == "return" and not f.escalated
         end) do
      nil ->
        nil

      i ->
        {r, carried?} = Enum.at(pass, length(pass) - 1 - i)
        endpoints(r, carried?, pass |> Enum.take(-i) |> Enum.map(&elem(&1, 0)))
    end
  end

  defp endpoints(%{new_head: h2} = r, carried?, after_it) when is_binary(h2) do
    if not carried? or Enum.any?(after_it, &(&1.kind == "lapsed")) do
      b0 = r.approved_base
      b1 = r.new_base

      %{
        old_base: b0,
        old_head: r.approved_head,
        new_base: b1,
        new_head: h2,
        command:
          "git range-diff #{b0 || "<old base>"}..#{r.approved_head} #{b1 || "<new base>"}..#{h2}"
      }
    end
  end

  defp endpoints(_no_new_head, _carried?, _after_it), do: nil

  @doc """
  The range-diff of a task's latest return (sunna#202), for a review of
  the pull request after it to read as its main evidence: nil when the
  task is on an older version, or no return's approvals failed to carry.
  """
  def range_diff(household_id, number) do
    case task(household_id, number) do
      %{merge: %{range_diff: rd}} -> rd
      _none -> nil
    end
  end

  # ---- questions (sunna#197) ----

  defp task_questions(household_id, number),
    do:
      Repo.all(
        from(q in S.Question,
          where: q.household_id == ^household_id and q.task == ^number,
          order_by: [q.asked_at, q.asks, q.n]
        )
      )

  @doc """
  The questions matching a filter (sunna#197, Work → Questions):
  `answerer` an assignee (a resident's Claude Code's never answers),
  `task` a number, `status` a list of open, answered, withdrawn and
  superseded; each with its task's title and, while open, how long it
  has been open. Open ones first, the longest open leading; then the
  rest, the latest closed first.
  """
  def questions(household_id, filter \\ %{}) do
    Scope.platform(fn ->
      query =
        from(q in S.Question,
          join: t in S.Task,
          on: t.household_id == q.household_id and t.number == q.task,
          where: q.household_id == ^household_id,
          select: {q, t.title, t.labels, t.mark, t.priority}
        )

      query =
        query
        |> q_answerer(filter[:answerer])
        |> q_task(filter[:task])
        |> q_status(filter[:status])

      now = Clock.now()

      query
      |> Repo.all()
      |> Enum.map(fn {q, title, labels, mark, priority} ->
        q
        |> question_view()
        |> Map.merge(%{
          title: title,
          labels: labels,
          priority: priority,
          mark: mark,
          open_for: open_for(q, now)
        })
      end)
      |> Enum.sort_by(&question_order/1)
    end)
  end

  @doc "The open questions a member answers (sunna#191, #197): counted once each, in Work → Questions, on the waiting view and a witness's bell."
  def open_questions(household_id, answerer),
    do: questions(household_id, %{answerer: answerer, status: ["open"]})

  @doc "One question of a task by its citation or an old alias (sunna#197), as `questions/2` gives one; nil when it names none."
  def question(household_id, task, ref) when is_binary(ref) do
    Scope.platform(fn ->
      Repo.one(
        from(q in S.Question,
          join: t in S.Task,
          on: t.household_id == q.household_id and t.number == q.task,
          where:
            q.household_id == ^household_id and q.task == ^task and
              (q.citation == ^ref or q.alias == ^ref),
          select: {q, t.title, t.labels, t.mark, t.priority}
        )
      )
    end)
    |> case do
      nil ->
        nil

      {q, title, labels, mark, priority} ->
        q
        |> question_view()
        |> Map.merge(%{
          title: title,
          labels: labels,
          priority: priority,
          mark: mark,
          open_for: open_for(q, Clock.now())
        })
    end
  end

  def question(_household_id, _task, _ref), do: nil

  @doc "A question row as every read carries it (sunna#197)."
  def question_view(%S.Question{} = q) do
    %{
      citation: q.citation,
      task: q.task,
      asks: q.asks,
      n: q.n,
      alias: q.alias,
      asker: q.asker,
      answerer: q.answerer,
      owner: q.owner,
      decision: q.decision,
      lean: q.lean,
      lean_recorded: q.lean_recorded,
      subject: q.subject,
      discussion: q.discussion,
      status: q.status,
      answer: q.answer,
      answered_by: q.answered_by,
      answered_at: q.answered_at,
      note: question_note(q),
      closed_by: q.closed_by,
      closed_at: q.closed_at,
      routed: if(is_binary(q.routed_from), do: %{from: q.routed_from, note: q.routed_note}),
      supersedes: q.supersedes,
      superseded_by: q.superseded_by,
      asked_at: q.asked_at,
      removed: q.removed
    }
  end

  defp question_note(%{before_outcome: nil} = q), do: q.note

  defp question_note(q),
    do:
      Enum.join(
        List.wrap(q.note) ++ ["of the outcome before #{DateTime.to_iso8601(q.before_outcome)}"],
        " · "
      )

  defp open_for(%{status: "open", asked_at: %DateTime{} = at}, now),
    do: max(DateTime.diff(now, at), 0)

  defp open_for(_q, _now), do: nil

  defp question_order(%{status: "open"} = q), do: {0, unix(q.asked_at), q.citation}

  defp question_order(q),
    do: {1, -unix(q.answered_at || q.closed_at || q.asked_at), q.citation}

  defp unix(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)
  defp unix(_none), do: 0

  defp q_answerer(query, nil), do: query

  defp q_answerer(query, who) when is_list(who),
    do: from([q, _t] in query, where: q.answerer in ^who)

  defp q_answerer(query, who), do: from([q, _t] in query, where: q.answerer == ^who)

  defp q_task(query, n) when is_integer(n), do: from([q, _t] in query, where: q.task == ^n)
  defp q_task(query, _any), do: query

  defp q_status(query, [_ | _] = statuses),
    do: from([q, _t] in query, where: q.status in ^statuses)

  defp q_status(query, _all), do: query

  @doc """
  Who holds a standing waiver on a task (sunna#181, #184), read off its
  history oldest first: each standing waiver's reviewer, less each one
  withdrawn after it.
  """
  def waivers(history) do
    Enum.reduce(history, [], fn
      %{what: "standing waiver", outcome: by}, acc when is_binary(by) ->
        if by in acc, do: acc, else: acc ++ [by]

      %{what: "standing waiver withdrawn", outcome: by}, acc ->
        List.delete(acc, by)

      _other, acc ->
        acc
    end)
  end

  @doc """
  The frozen proposal of a task with a decision transfer (sunna#152): the
  approval nearest before the transfer's layer, its review, the document
  it approved and the pin, which is the proposal frozen. Nil when the
  task has no transfer, or no approval before it yet.
  """
  def frozen(acts) do
    with %{layer: l} <- Enum.find(acts, &(&1.type == "decision-transfer")),
         %{} = r <-
           acts
           |> Enum.filter(
             &(&1.layer < l and &1.type == "review" and &1.status == "done" and
                 is_binary(&1.approved_pin))
           )
           |> Enum.max_by(&{&1.layer, &1.position}, fn -> nil end) do
      %{act: r.act_id, artifact: r.artifact, pin: r.approved_pin}
    else
      _none -> nil
    end
  end

  @doc """
  A task's lineage in words, for its page's readers (the tools, its index
  document): the frozen proposal and the successor documents (sunna#152)
  and where an adjacent task was found (sunna#156). One line each, none
  when there is nothing to say.
  """
  def lineage(%{task: t} = page) do
    Enum.reject(
      [
        frozen_line(page[:frozen]),
        successors_line(page[:successors]),
        source_line(Map.get(t, :source_task), Map.get(t, :source_act))
      ],
      &is_nil/1
    )
  end

  defp frozen_line(%{artifact: a, pin: pin, act: act}),
    do: "Frozen proposal: #{a} at #{String.slice(pin, 0, 12)}, approved by #{act} (sunna#152)"

  defp frozen_line(_none), do: nil

  defp successors_line(%{act: act, note: note, pr: pr}),
    do:
      "Successor documents (#{act}, #{pr || "no pull request"}): #{note || "its finish named none"}"

  defp successors_line(_none), do: nil

  defp source_line(nil, _act), do: nil
  defp source_line(n, nil), do: "Found while working on task ##{n} (sunna#156)"
  defp source_line(n, act), do: "Found while working on task ##{n}, #{act} (sunna#156)"

  @doc """
  The successor documents of a task's decision transfer (sunna#152): its
  finish note naming them and the pull request it finished with. Nil
  until the transfer is done.
  """
  def successors(acts) do
    case Enum.find(acts, &(&1.type == "decision-transfer" and &1.status == "done")) do
      nil -> nil
      t -> %{act: t.act_id, note: t.note, pr: t.result || t.artifact}
    end
  end

  @doc """
  The activities matching a filter (§2.1): `who` an assignee, "anyone" or
  "unknown"; `views` a list of views (ready, waiting, active, blocked,
  failed, done, skipped); `project` a slug; `type` an activity type and
  `task` a task's number (client#34's Questions: `type: "question"`).
  Each with its task's title, project and number, grouped by task, layer
  and position (a list grouped by task makes no claim of order), except
  a list of questions alone, oldest ready first (client#34); each
  carrying its place in the one order and the words for it (sunna#265),
  what its task waits on (sunna#144), when it was taken (sunna#148), when
  a question was answered, its holder's line and, for her Claude Code's
  step past its class's cap, its slot wait (sunna#215).
  """
  def activities(household_id, filter \\ %{}),
    do: household_id |> cards(filter) |> slotted(household_id)

  @doc false
  def activity_surface_additions(household_id, act) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where: a.household_id == ^household_id and a.act_id == ^act,
          select: a.surface_additions
        )
      ) || []
    end)
  end

  # The cards before any slot wait (sunna#215): what the holdings read.
  defp cards(household_id, filter) do
    Scope.platform(fn ->
      query =
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where: a.household_id == ^household_id and t.status == "open",
          order_by: [a.task, a.layer, a.position],
          select: {a, t}
        )

      query =
        query
        |> by_who(filter[:who])
        |> by_views(filter[:views])
        |> by_project(filter[:project])
        |> by_type(filter[:type])
        |> by_task(filter[:task])

      rows = Repo.all(query)
      lines = lines(rows)
      tasks = rows |> Enum.map(&elem(&1, 0).task) |> Enum.uniq()
      labels = Backlog.board_labels(Repo.get(S.State, household_id))
      places = places(household_id)
      waits = if tasks == [], do: %{}, else: task_waits(household_id, tasks)
      taken = taken_at(household_id, tasks)
      answered = answered_at(household_id, rows)
      listens = open_listens(household_id, rows)
      rests = rests(household_id, rows)
      names = Map.new(members(household_id), &{&1.assignee, &1.name})

      rows
      |> Enum.map(fn {a, t} ->
        a
        |> card(Backlog.board_classified(t, labels), Map.get(waits, a.task, []), taken[a.act_id])
        |> Map.update(:mark, nil, &marker_named(&1, names))
        |> Map.put(:answered_at, answered[a.act_id])
        |> Map.put(:listen, listens[a.act_id])
        |> Map.put(:rest, rests[a.act_id])
        |> Map.put(:line, line_of(a, lines))
        |> placed(places)
      end)
      |> oldest_first(filter[:type])
    end)
  end

  # Questions are listed oldest first (client#34): the longest open
  # leads; one never ready, last.
  defp oldest_first(cards, "question"), do: Enum.sort_by(cards, &{ready_key(&1.ready_at), &1.act})
  defp oldest_first(cards, _type), do: cards

  # ---- her Claude Code's slots (sunna#215) ----

  # Each card's slot wait: nil, or for a step of a resident's Claude
  # Code past its class's cap, the class, count, cap and words; its place
  # in the order said in those words, since no line offers it.
  defp slotted(cards, household_id) do
    ids =
      for %{view: "ready"} = c <- cards,
          c.handed_off != true,
          id = coder_id(c.assignee),
          uniq: true,
          do: id

    waits =
      Enum.reduce(ids, %{}, fn id, acc ->
        Map.merge(acc, id |> coder_holdings() |> Rules.slots_waits())
      end)

    Enum.map(cards, fn c ->
      case Map.get(waits, {household_id, c.act}) do
        nil -> Map.put(c, :slot_wait, nil)
        wait when c.rest != nil -> Map.put(c, :slot_wait, wait)
        wait -> Map.merge(c, %{slot_wait: wait, explanation: wait.words})
      end
    end)
  end

  defp coder_id(assignee) do
    case Rules.assignee_parse(assignee) do
      {:ok, %{kind: :coder, id: id}} -> id
      _other -> nil
    end
  end

  @doc """
  What a resident's Claude Code holds against each cap (sunna#215), in
  every queue it works in: per class (`:code`, `:docs`) its cap, its
  count and the steps counted (handed off and still in progress, read
  from their statuses), and the steps competing for its slots split into
  those ready and those waiting, in the one order (sunna#265), her
  household's queue first, then any other by its key, each queue's
  scheduled steps before any queue's unscheduled ones. Each step carries
  `queue`, its queue's key.
  """
  def coder_holdings(resident_id) do
    cc = Rules.assignee_print(Rules.assignee_coder(resident_id))

    home =
      case Gaia.resident_household(resident_id) do
        %{id: h} -> h
        _none -> nil
      end

    {keys, line} =
      Scope.platform(fn ->
        {Repo.all(
           from(a in S.Activity,
             join: t in S.Task,
             on: t.household_id == a.household_id and t.number == a.task,
             where: a.assignee == ^cc and a.view in ["ready", "active"] and t.status == "open",
             distinct: true,
             select: a.household_id
           )
         ),
         Repo.one(from(q in Oneiroi.Sunna.Store.WorkLine, where: q.resident_id == ^resident_id))}
      end)

    orders =
      for key <- Enum.sort_by(keys, &{&1 != home, &1}) do
        key
        |> cards(%{who: cc, views: ["ready", "active"]})
        |> Enum.map(&Map.put(&1, :queue, key))
        |> queue_order()
      end

    # Closing a backlog entry frees its slots even when its handoffs survive.
    held =
      orders
      |> Enum.flat_map(&(&1.scheduled ++ &1.waiting))
      |> Enum.filter(& &1.order.open)

    # Only what a line can be offered competes for a slot: a step whose
    # backlog entry is closed is not scheduled, and says so, never a
    # slot wait with the slots free.
    candidates = Enum.flat_map(orders, & &1.scheduled)

    Rules.slots_allocate(
      held,
      Enum.filter(candidates, &Rules.slots_candidate?/1),
      Rules.slots_caps(line)
    )
  end

  @doc """
  Waiting on input (sunna/queue#48): for each open task of these numbers
  (every open task when nil) that waits on someone's input, its entries
  (`Oneiroi.Sunna.Rules.Input`): its steps resting on their own open
  questions, each question with its answerer; its steps whose finish is
  recorded and held by a filing in triage; its questionable mark, with its
  answerer; and its own spin-offs it waits on while they are in triage.
  A task waiting on none is left out. The one read every surface takes:
  the overview's tasks (the Backlog's cards and Work's count), the task
  page, and through the same `Input.step/1` her coder's slot count.
  """
  def waiting_on_input(household_id, numbers \\ nil) do
    Scope.platform(fn ->
      tasks =
        Repo.all(
          from(t in S.Task,
            where: t.household_id == ^household_id and t.status == "open",
            select: {t.number, t.mark}
          )
          |> input_numbers(numbers)
        )

      open = Enum.map(tasks, &elem(&1, 0))

      rows =
        if open == [],
          do: [],
          else:
            Repo.all(
              from(a in S.Activity,
                where:
                  a.household_id == ^household_id and a.task in ^open and
                    a.view in ["ready", "active"] and
                    (not is_nil(a.rested_at) or not is_nil(a.held_close)),
                order_by: [a.task, a.layer, a.position]
              )
            )

      rests = rests(household_id, Enum.map(rows, &{&1, nil}))

      steps =
        Enum.group_by(
          rows,
          & &1.task,
          &%{
            act: &1.act_id,
            view: &1.view,
            rest: rests[&1.act_id],
            held_close: &1.held_close,
            held_by: &1.held_by
          }
        )

      spun = spin_offs_in_triage(household_id, open)

      for {n, mark} <- tasks,
          entries = Rules.input_task(Map.get(steps, n, []), mark, Map.get(spun, n, [])),
          entries != [],
          into: %{},
          do: {n, entries}
    end)
  end

  @doc """
  What each waiting task's wait is doing (client#90, sunna/queue#55 to
  #58): for each open task of these numbers (every open task when nil)
  that waits on another, `%{state, words, waits, steps, stuck}`; a task
  waiting on none is left out. `waits` names each task waited on and
  whether it is a spin-off; `state`, in the order it is read, is
  `completion_held` (every step done, the completion recorded only when
  the last wait clears), `release_held` (its release step waits to be
  opened), `close_held` (a close recorded and held), `settled_outside`
  (a step settled by an outside merge since the wait was set),
  `started` (a step under way, which carries on) or `unstarted`;
  `steps` the steps the words name; `stuck` each blocked or failed step
  with its reason, shown beside the banner and never merged into it. The
  one read the Backlog's card, the task page and each activity page take.
  """
  def wait_banners(household_id, numbers \\ nil) do
    waits = task_waits(household_id, numbers)

    if waits == %{} do
      %{}
    else
      waiting = Map.keys(waits)

      {tasks, rows, merged} =
        Scope.platform(fn ->
          {Repo.all(
             from(t in S.Task,
               where:
                 t.household_id == ^household_id and t.number in ^waiting and t.status == "open",
               select: t.number
             )
           ),
           Repo.all(
             from(a in S.Activity,
               where: a.household_id == ^household_id and a.task in ^waiting,
               order_by: [a.task, a.layer, a.position],
               select: %{
                 task: a.task,
                 act: a.act_id,
                 type: a.type,
                 status: a.status,
                 view: a.view,
                 reason: a.reason,
                 held_close: a.held_close
               }
             )
           ),
           Repo.all(
             from(h in S.History,
               where:
                 h.household_id == ^household_id and h.task in ^waiting and h.what == "merged",
               select: {h.task, h.act_id, h.at}
             )
           )}
        end)

      acts = Enum.group_by(rows, & &1.task)
      merges = Enum.group_by(merged, &elem(&1, 0), &Tuple.delete_at(&1, 0))

      for n <- tasks, into: %{} do
        {n, banner(Map.fetch!(waits, n), Map.get(acts, n, []), Map.get(merges, n, []))}
      end
    end
  end

  defp banner(waits, acts, merges) do
    names =
      Enum.map_join(waits, ", ", fn w ->
        if w.spin_off == true, do: "its spin-off ##{w.number}", else: "##{w.number}"
      end)

    since =
      waits
      |> Enum.map(& &1.set_at)
      |> Enum.reject(&is_nil/1)
      |> Enum.max(DateTime, fn -> nil end)

    {state, steps} = banner_state(acts, merges, since)

    %{
      state: state,
      words: banner_words(state, names, steps),
      waits:
        Enum.map(waits, &%{number: &1.number, title: &1.title, spin_off: &1.spin_off == true}),
      steps: steps,
      stuck:
        for(
          a <- acts,
          a.status in ["blocked", "failed"],
          do: %{act: a.act, words: "Stuck: #{a.reason || a.status} (#{a.act})"}
        )
    }
  end

  # The first that holds, in this order: every step done, a release held,
  # a close held, a fact settled from outside, a step started.
  defp banner_state(acts, merges, since) do
    if acts != [] and Enum.all?(acts, &(&1.status in ["done", "skipped"])) do
      {"completion_held", []}
    else
      [
        {"release_held", held_releases(acts)},
        {"close_held", for(a <- acts, held_by_wait?(a.held_close), do: a.act)},
        {"settled_outside", settled_since(merges, since)},
        {"started",
         for(a <- acts, a.status in ["active", "listening", "blocked", "failed"], do: a.act)}
      ]
      |> Enum.find({"unstarted", []}, fn {_state, steps} -> steps != [] end)
    end
  end

  defp held_releases(acts) do
    if Enum.any?(acts, &(&1.type == "release" and &1.status == "pending" and &1.view == "ready")),
      do: for(a <- acts, a.type == "release", a.status == "pending", do: a.act),
      else: []
  end

  defp settled_since(_merges, nil), do: []

  defp settled_since(merges, since),
    do: Enum.uniq(for {act, at} <- merges, DateTime.compare(at, since) != :lt, do: act)

  defp held_by_wait?(%{} = hc), do: (hc["why"] || hc[:why]) in ["wait", "spin_off"]
  defp held_by_wait?(_none), do: false

  defp banner_words("completion_held", names, _),
    do: "Blocked by #{names}. Everything here is done; the task completes when #{names} clears."

  defp banner_words("release_held", names, _), do: "release held: waits on #{names}"

  defp banner_words("close_held", names, steps),
    do:
      "Blocked by #{names}. #{and_words(steps)} is finished; it takes effect when #{names} clears."

  defp banner_words("settled_outside", names, steps),
    do:
      "Blocked by #{names}. #{and_words(steps)} settled by an outside merge; what follows waits until #{names} clears."

  defp banner_words("started", names, [_one] = steps),
    do:
      "Blocked by #{names}. #{and_words(steps)} keeps going; what follows it waits until #{names} clears. Nothing was cancelled."

  defp banner_words("started", names, steps),
    do:
      "Blocked by #{names}. #{and_words(steps)} keep going; what follows them waits until #{names} clears. Nothing was cancelled."

  defp banner_words("unstarted", names, _), do: "Blocked by #{names}. Unstarted steps wait."

  defp and_words([one]), do: one
  defp and_words(many), do: Enum.join(Enum.drop(many, -1), ", ") <> " and " <> List.last(many)

  defp input_numbers(query, nil), do: query
  defp input_numbers(query, numbers), do: from(t in query, where: t.number in ^numbers)

  # Each task's own spin-offs it waits on (sunna/queue#11) that are still
  # in triage (sunna/queue#6).
  defp spin_offs_in_triage(_household_id, []), do: %{}

  defp spin_offs_in_triage(household_id, tasks) do
    Repo.all(
      from(w in S.TaskWait,
        join: t in S.Task,
        on: t.household_id == w.household_id and t.number == w.waits_on,
        where:
          w.household_id == ^household_id and w.task in ^tasks and w.spin_off == true and
            t.triage == "open",
        select: {w.task, w.waits_on}
      )
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # When each answered question was answered (client#34): its latest
  # finish, the answer (sunna#157). Nil for any other card.
  defp answered_at(household_id, rows) do
    done = for {%{type: "question", status: "done"} = a, _t} <- rows, do: a.act_id

    if done == [] do
      %{}
    else
      Repo.all(
        from(h in S.History,
          where: h.household_id == ^household_id and h.act_id in ^done and h.what == "done",
          order_by: [h.at, h.id],
          select: {h.act_id, h.at}
        )
      )
      |> Map.new()
    end
  end

  # Each resting step's rest (sunna#225): since when, and the open
  # questions it waits on, by citation in asking order, and with each its
  # answerer (`asked`, sunna/queue#48). A step whose questions have all
  # closed does not rest, whatever its row says.
  defp rests(household_id, rows) do
    resting = for {%{rested_at: %DateTime{} = at} = a, _t} <- rows, into: %{}, do: {a.act_id, at}

    if resting == %{} do
      %{}
    else
      acts = Map.keys(resting)

      asked =
        Repo.all(
          from(q in S.Question,
            where: q.household_id == ^household_id and q.asks in ^acts and q.status == "open",
            order_by: [q.asks, q.n],
            select: {q.asks, %{citation: q.citation, answerer: q.answerer}}
          )
        )
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Map.new(fn {act, open} ->
          {act, %{since: resting[act], questions: Enum.map(open, & &1.citation), asked: open}}
        end)

      Map.merge(wait_rests(household_id, rows, resting), asked)
    end
  end

  # A step resting on its task's wait on another task, of either kind
  # (sunna/queue#55), no question of its open: until the last wait clears.
  defp wait_rests(household_id, rows, resting) do
    tasks = for {a, _t} <- rows, Map.has_key?(resting, a.act_id), uniq: true, do: a.task

    spun =
      Repo.all(
        from(w in S.TaskWait,
          where: w.household_id == ^household_id and w.task in ^tasks,
          order_by: w.waits_on,
          select: {w.task, w.waits_on}
        )
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for {a, _t} <- rows,
        Map.has_key?(resting, a.act_id),
        [_ | _] = on <- [Map.get(spun, a.task, [])],
        into: %{},
        do: {a.act_id, %{since: resting[a.act_id], questions: [], waits_on: on}}
  end

  # Each listening step's open listen (sunna#216): what it waits for, when
  # it began and its deadline. Nil for every other card.
  defp open_listens(household_id, rows) do
    listening = for {%{status: "listening"} = a, _t} <- rows, do: a.act_id

    if listening == [] do
      %{}
    else
      Repo.all(
        from(l in S.Listen,
          where: l.household_id == ^household_id and l.act_id in ^listening and is_nil(l.ended_at)
        )
      )
      |> Map.new(&{&1.act_id, listen_view(&1)})
    end
  end

  @doc "A listen as a card carries it (sunna#216): its id, events, start and deadline."
  def listen_view(%S.Listen{} = l),
    do: %{
      id: l.listen_id,
      events: l.events,
      started_at: l.started_at,
      deadline_at: l.deadline_at
    }

  @doc """
  The open listens (sunna#216): a resident's (`resident:`), or those past
  their deadline at `due:` an instant, oldest first; under the platform
  scope, as the queue's rows are.
  """
  def listens(opts) do
    Scope.platform(fn ->
      query = from(l in S.Listen, where: is_nil(l.ended_at), order_by: [l.started_at])

      query =
        case Keyword.get(opts, :resident) do
          nil -> query
          id -> from(l in query, where: l.resident_id == ^id)
        end

      query =
        case Keyword.get(opts, :due) do
          nil -> query
          %DateTime{} = at -> from(l in query, where: l.deadline_at <= ^at)
        end

      Repo.all(query)
    end)
  end

  @doc "Whether letter `number` of hers ended a listen as its arrival (sunna#216)."
  def arrived?(resident_id, number),
    do:
      Scope.platform(fn ->
        Repo.exists?(
          from(l in S.Listen,
            where: l.resident_id == ^resident_id and l.cause == "arrival" and l.letter == ^number
          )
        )
      end)

  @doc "One listen by its household and id, open or ended; nil when none."
  def listen(household_id, listen_id),
    do:
      Scope.platform(fn ->
        Repo.one(
          from(l in S.Listen,
            where: l.household_id == ^household_id and l.listen_id == ^listen_id
          )
        )
      end)

  defp by_who(query, nil), do: query
  defp by_who(query, "anyone"), do: query
  defp by_who(query, who) when is_list(who), do: from([a, _t] in query, where: a.assignee in ^who)
  defp by_who(query, who), do: from([a, _t] in query, where: a.assignee == ^who)

  defp by_views(query, views) when is_list(views) and views != [],
    do: from([a, _t] in query, where: a.view in ^views)

  defp by_views(query, _all), do: query

  defp by_project(query, nil), do: query
  defp by_project(query, slug), do: from([_a, t] in query, where: t.project == ^slug)

  defp by_type(query, nil), do: query
  defp by_type(query, type), do: from([a, _t] in query, where: a.type == ^type)

  defp by_task(query, n) when is_integer(n), do: from([a, _t] in query, where: a.task == ^n)
  defp by_task(query, _any), do: query

  # ---- the one order (sunna#265) ----

  @doc """
  The one order of these cards (sunna#265), as `activities/2` gives them:
  the ready and active ones a line may be offered, by backlog position,
  place in the batch, layer, position, oldest ready (none last) and
  activity id, an active one whose entry is closed after every open entry
  by the same keys (it drains); the ready ones whose entry is closed,
  `not_scheduled`, after; and the ready ones whose task waits on another
  (sunna#144) or whose Claude Code's class has no free slot (sunna#215),
  `waiting`, offered to nobody, with every ready or active one resting on
  its own open questions (sunna#225). Cards in no other view are left out. The
  filters that choose the cards are the caller's; the order is this
  alone.
  """
  def queue_order(cards) when is_list(cards) do
    live = Enum.filter(cards, &(&1.view in ["ready", "active"]))
    {scheduled, held} = Enum.split_with(live, &is_nil(Rules.work_decision_step_hold(&1)))

    {not_scheduled, waiting} =
      Enum.split_with(held, &match?({:closed, _}, Rules.work_decision_step_hold(&1)))

    %{
      scheduled: Enum.sort_by(scheduled, &order_key/1),
      not_scheduled: Enum.sort_by(not_scheduled, &order_key/1),
      waiting: Enum.sort_by(waiting, &order_key/1)
    }
  end

  @doc "Whether a card rests on its own open questions (sunna#225): offered to no line, ready or active."
  def resting?(%{rest: %{questions: [_ | _]}}), do: true
  def resting?(%{rest: %{waits_on: [_ | _]}}), do: true
  def resting?(_card), do: false

  @doc "`queue_order/1` of the activities a filter gives (`activities/2`)."
  def queue_order(household_id, filter), do: queue_order(activities(household_id, filter))

  # A ready delegated session's step first, by when it became ready (its
  # fire or its reopen) across the household (sunna#265). Then open
  # entries; then, draining, the closed ones' active work; by the
  # backlog's own position over the whole backlog, a task in no entry
  # (never seen) last.
  defp order_key(%{view: "ready", session: true} = c),
    do: {0, 0, 0, 0, 0, 0, ready_key(c.ready_at), act_key(c.act)}

  defp order_key(%{order: o} = c) do
    {1, if(o.open, do: 0, else: 1), o.entry || 1_000_000, o.batch_place || 0, c.layer, c.position,
     ready_key(c.ready_at), act_key(c.act)}
  end

  defp ready_key(nil), do: {1, 0}
  defp ready_key(%DateTime{} = at), do: {0, DateTime.to_unix(at, :microsecond)}

  defp act_key(act) do
    case act |> to_string() |> String.split(".") |> Enum.map(&Integer.parse/1) do
      [{t, ""}, {k, ""}] -> {t, k}
      _other -> {0, act}
    end
  end

  @doc """
  The residents whose line a backlog change could move (sunna/backlog#14),
  by id: each holding, herself or through her coder, a ready or active
  step on a task whose order among her own such tasks, or whose entry's
  open state, differs between the two backlogs' entries. Her next step
  is the first of those in the one order (sunna#265), so a resident
  outside this list has the same next step after the change as before.
  """
  def lines_moved(household_id, before, later) do
    if before == later do
      []
    else
      holders =
        Scope.platform(fn ->
          Repo.all(
            from(a in S.Activity,
              where: a.household_id == ^household_id and a.view in ["ready", "active"],
              select: {a.task, a.assignee}
            )
          )
        end)

      moved_holders(holders, before, later)
    end
  end

  @doc false
  # Pure: `holders` the `{task, assignee}` of every ready or active step.
  def moved_holders(holders, before, later) do
    was = sequence(before)
    now = sequence(later)

    holders
    |> Enum.flat_map(fn {task, assignee} ->
      case Rules.assignee_parse(assignee) do
        {:ok, %{kind: kind, id: id}} when kind in [:resident, :coder] -> [{id, task}]
        _other -> []
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.filter(fn {_id, tasks} ->
      mine = MapSet.new(tasks)

      Enum.filter(was, &MapSet.member?(mine, elem(&1, 0))) !=
        Enum.filter(now, &MapSet.member?(mine, elem(&1, 0)))
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  # The backlog's tasks in order, each with whether its entry is open.
  defp sequence(entries) do
    for e <- entries,
        t <- if(e.kind == "batch", do: e.tasks, else: [e.number]),
        do: {t, e.open == true}
  end

  # Every task's place in the backlog (sunna#264): its entry's index over
  # the whole backlog, open or closed, its place in its batch (nil when
  # loose), and whether the entry is open.
  defp places(household_id) do
    for {e, i} <- Enum.with_index(backlog_entries(household_id).entries),
        {t, j} <- Enum.with_index(if(e.kind == "batch", do: e.tasks, else: [e.number])),
        into: %{},
        do: {t, %{entry: i, batch_place: if(e.kind == "batch", do: j), open: e.open}}
  end

  # The mark's marker by her name beside her id, for the words a hold
  # says (`WorkDecision.step_hold/1`), as a refusal says them.
  defp marker_named(%{"marker" => marker} = m, names) when is_binary(marker),
    do: Map.put(m, "marker_name", Map.get(names, marker, marker))

  defp marker_named(m, _names), do: m

  defp placed(c, places) do
    o = Map.get(places, c.task, %{entry: nil, batch_place: nil, open: false})
    order = Map.merge(o, %{layer: c.layer, position: c.position})
    Map.merge(c, %{order: order, explanation: explanation(c, order)})
  end

  @doc false
  def explanation(card, order) do
    case Rules.work_decision_step_hold(Map.put(card, :order, order)) do
      {:closed, :schedule} ->
        "started by its schedule"

      {:questionable, words} ->
        words

      {:questions, open} ->
        "waits on " <> Enum.join(open, ", ")

      {:task_waits, _, _} ->
        "waits on " <> Enum.map_join(card.task_waits, ", ", &"task ##{&1.number}")

      nil ->
        position_words(order)

      held ->
        triage_words(held)
    end
  end

  defp triage_words({:slot, words, _}), do: words
  defp triage_words({:closed, _}), do: "not scheduled — its backlog entry is closed"
  defp triage_words(:not_ready), do: nil
  defp triage_words({:triage, _}), do: "in triage: accepted first"
  defp triage_words({:held_close, _, "spin_off"}), do: "its close waits on the spin-off"

  defp triage_words({:held_close, _, "wait"}),
    do: "its close is recorded and takes effect when its task's waits clear"

  defp triage_words({:held_close, _, _}), do: "its close waits for triage"

  defp position_words(%{entry: i} = o) do
    entry = if is_integer(i), do: "backlog ##{i + 1}", else: "not in the backlog"
    closed = if o.open, do: "", else: " (closed, finishing what is taken)"
    batch = if is_integer(o.batch_place), do: " · batch place #{o.batch_place + 1}", else: ""
    "#{entry}#{closed}#{batch} · layer #{o.layer + 1}"
  end

  # When each act was last taken (sunna#148): its latest take row, for
  # this household and these tasks, unless a reopen, a release or a
  # return came after it (the take it records is over).
  defp taken_at(_household_id, []), do: %{}

  defp taken_at(household_id, tasks) do
    rows =
      Repo.all(
        from(h in S.History,
          where:
            h.household_id == ^household_id and h.task in ^tasks and not is_nil(h.act_id) and
              h.what in ["taken", "reopened", "released", "returned to waiting"],
          order_by: [h.at, h.id],
          select: {h.act_id, h.what, h.at}
        )
      )

    Enum.reduce(rows, %{}, fn
      {act, "taken", at}, acc -> Map.put(acc, act, at)
      {act, _over, _at}, acc -> Map.delete(acc, act)
    end)
  end

  @doc """
  **Waiting on me** (§2.2, sunna#191): `now`, what needs the member's
  decision or action now (`waiting_now/2`), and with it `questions`, the
  open questions they answer (sunna#197), and `later`, what will come
  to them later (`waiting_later/2`), each `until` what opens it; and,
  kept for the screens still reading them, the member's own ready and
  active activities in the one order (sunna#265), the ready ones whose
  backlog entry is closed, not scheduled, and the tasks the member owns
  with their next action.
  """
  def waiting_on(household_id, who) do
    mine = activities(household_id, %{who: who})
    order = queue_order(mine)

    owned =
      for t <- tasks(household_id), t.status == "open", t.owner == who do
        %{task: t, next: next_action(household_id, t)}
      end

    %{
      marks: marks(household_id, who),
      now: waiting_now(household_id, who),
      # The open questions who answers (sunna#191, #197): in the first
      # group, counted once each, beside the steps in `now`; read for her
      # Claude Code, hers.
      questions: questions(household_id, %{answerer: holders(who), status: ["open"]}),
      later: waiting_later(household_id, who),
      ready: order.scheduled,
      not_scheduled: order.not_scheduled,
      owned: owned
    }
  end

  @doc """
  The steps in what needs a member's decision or action now (sunna#191's
  first group, the one group counted as waiting on them): the activities
  they hold, ready or active in an open layer, in the one order
  (sunna#265). The group's other half, the open questions they answer, is
  `open_questions/2` (sunna#197). A resident's Claude Code's count as hers.
  Left to `waiting_later/2`: a ready step of a task waiting on another
  (sunna#144), and an approved review waiting on its pull request's merge
  or a release on main, neither of which can be decided or done now.
  """
  def waiting_now(household_id, who) do
    order =
      household_id
      |> activities(%{who: holders(who), views: ["ready", "active"]})
      |> Enum.filter(&now?/1)
      |> queue_order()

    order.scheduled ++ order.not_scheduled
  end

  @doc """
  What will come to a member later (sunna#191's second group), never
  counted: their activities in later layers, those of a task waiting on
  another (sunna#144), and (a reading) the blocked and failed ones and
  those waiting on a merge or a release; each with `until`, the words
  for what has to open or end first. A resident's Claude Code's count as
  hers. Never in `waiting_now/2` too.
  """
  def waiting_later(household_id, who) do
    for c <- activities(household_id, %{who: holders(who)}),
        c.view in ["ready", "active", "waiting", "blocked", "failed", "listening"],
        not now?(c),
        do: Map.put(c, :until, until(c))
  end

  @doc "Whether a card is in sunna#191's first group: the one test the waiting view, the bell and a post's wake all read."
  def now?(%{mark: %{}}), do: false
  def now?(%{awaiting_merge: true}), do: false
  def now?(%{awaiting_release: true}), do: false
  def now?(%{rest: %{questions: [_ | _]}}), do: false
  def now?(%{rest: %{waits_on: [_ | _]}}), do: false
  def now?(%{view: "ready", task_waits: [_ | _]}), do: false
  def now?(%{view: "ready", slot_wait: %{}}), do: false
  def now?(%{view: view}), do: view in ["ready", "active"]

  # Her Claude Code's step waits for a slot (sunna#215): its words, the
  # count and the cap.
  defp until(%{mark: m}) when is_map(m), do: "questionable — #{m["question"]}"

  defp until(%{view: "ready", task_waits: [], slot_wait: %{class: class, words: words}}),
    do: "a #{class} slot frees: #{words}"

  defp until(%{task_waits: [_ | _] = on, view: view}) when view in ["ready", "waiting"],
    do: Enum.map_join(on, " and ", &"task ##{&1.number} is complete") <> " (sunna#144)"

  # Its own open questions (sunna#225): until they close, or something
  # else arrives for it.
  defp until(%{view: view, rest: %{questions: [_ | _] = open}}) when view in ["ready", "active"],
    do:
      Enum.join(open, " and ") <>
        " is answered or withdrawn, or something else arrives for it (sunna#225)"

  # Its task's waits on other tasks (sunna/queue#55): until the last clears.
  defp until(%{view: view, rest: %{waits_on: [_ | _] = on}}) when view in ["ready", "active"],
    do:
      Enum.map_join(on, " and ", &"task ##{&1}") <>
        " is done, or something else arrives for it (sunna/queue#55)"

  defp until(%{view: "waiting", task: n, layer: l}), do: "task ##{n}'s layer #{l + 1} opens"
  defp until(%{awaiting_merge: true}), do: "its pull request merges"
  defp until(%{awaiting_release: true}), do: "its release reaches main"
  defp until(%{view: "blocked", reason: r}), do: "it is unblocked: #{r || "blocked"}"

  # What it listens for and its deadline (sunna#191, #216).
  defp until(%{view: "listening", listen: %{events: events, deadline_at: at}}),
    do:
      "#{Rules.listen_words(events)} arrives, or its deadline passes at " <>
        Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  defp until(%{view: "failed", reason: r}), do: "it is reopened after failing: #{r || "failed"}"
  defp until(%{view: view}), do: view

  @doc """
  The assignees that are a member's work (sunna#188, #191): a resident's
  own and her Claude Code's, a witness's own.
  """
  def holders(who) do
    case Rules.assignee_parse(who) do
      {:ok, %{kind: kind, id: id}} when kind in [:resident, :coder] ->
        [
          Rules.assignee_print(Rules.assignee_resident(id)),
          Rules.assignee_print(Rules.assignee_coder(id))
        ]

      _other ->
        [who]
    end
  end

  @doc "The member an assignee's work is (sunna#191): a resident's Claude Code is her."
  def member_of(assignee), do: Rules.assignee_coder_of(assignee) || assignee

  @doc "A task's next action: the first ready or active activity of its open layer, with whose it is; nil when none."
  def next_action(household_id, %S.Task{} = t) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where:
            a.household_id == ^household_id and a.task == ^t.number and
              a.view in ["ready", "active", "blocked", "failed", "listening"],
          order_by: [a.layer, a.position],
          limit: 1
        )
      )
    end)
  end

  # ---- the closed line (sunna#147) ----

  @doc """
  A closed task's line (sunna#147), nil while it is open: its outcome,
  then its archive, each note read from the history row its own event
  wrote, never the task's latest note (which an archive overwrites).
  """
  def closed_line(%{status: "open", archived_at: nil}, _history), do: nil

  def closed_line(%{} = t, history) do
    latest = fn what -> history |> Enum.filter(&(&1.what == what)) |> List.last() end
    archived = latest.("archived")
    outcome = outcome(t.status, latest.("dropped"), archived)

    if archived && t.archived_at,
      do: "#{outcome} · archived: #{archived.note}",
      else: outcome
  end

  defp outcome("complete", _dropped, _archived), do: "complete: every layer done or skipped"
  defp outcome("dropped", nil, _archived), do: "dropped"

  defp outcome("dropped", dropped, archived) do
    # One archive of an open task wrote both, with one note at one
    # instant (sunna#120).
    if archived && dropped.at == archived.at && dropped.note == archived.note,
      do: "dropped at archiving: #{dropped.note}",
      else: "dropped: #{dropped.note}"
  end

  defp outcome(_open, _dropped, _archived), do: "open"

  @doc "The closed lines of these tasks (sunna#147), by number; none for an open one."
  def closed_lines(household_id, tasks) do
    closed = Enum.reject(tasks, &(&1.status == "open" and is_nil(&1.archived_at)))

    if closed == [] do
      %{}
    else
      numbers = Enum.map(closed, & &1.number)

      history =
        Scope.platform(fn ->
          Repo.all(
            from(h in S.History,
              where:
                h.household_id == ^household_id and h.task in ^numbers and is_nil(h.act_id) and
                  h.what in ["dropped", "archived", "completed"],
              order_by: [h.at, h.id]
            )
          )
        end)
        |> Enum.group_by(& &1.task)

      for t <- closed, into: %{}, do: {t.number, closed_line(t, Map.get(history, t.number, []))}
    end
  end

  @doc """
  A question its resident answerer passed to a witness (sunna#178): who
  passed it, her note and when; nil for any other activity.
  """
  def routed(%{routed_from: from} = a) when is_binary(from),
    do: %{from: from, note: a.routed_note, at: a.routed_at}

  def routed(_activity), do: nil

  def marks(h, who) do
    for t <- tasks(h),
        t.mark && t.mark["answerer"] == who,
        do: Map.take(t, [:number, :mark, :title, :owner, :labels, :priority, :project])
  end

  defp card(a, t, waits, taken_at) do
    %{
      scheduled_checkin: not is_nil(t.checkin),
      # A delegated session's step (sunna#264, #265).
      session: not is_nil(t.session) and a.type == "session",
      act: a.act_id,
      task: a.task,
      layer: a.layer,
      position: a.position,
      name: a.name,
      type: a.type,
      plugin: a.plugin,
      assignee: a.assignee,
      status: a.status,
      view: a.view,
      gated: Rules.plugins_gated?(a),
      artifact: a.artifact,
      destination: a.destination,
      surface_additions: a.surface_additions,
      surface_additions_by: a.surface_additions_by,
      action: a.action,
      optional: a.optional,
      throwback: a.throwback,
      task_waits: Enum.map(waits, &Map.take(&1, [:number, :title])),
      reason: a.reason,
      pin: a.pin,
      approved_pin: a.approved_pin,
      handed_off: a.handed_off,
      awaiting_merge: a.awaiting_merge,
      awaiting_release: a.awaiting_release,
      waived_by: a.waived_by,
      waived_from: a.waived_from,
      merge_gate: a.merge_gate,
      # Its close held for triage or a spin-off (sunna/queue#7, #11), and
      # its task's triage (sunna/queue#6): both hold it from every line.
      held_close: a.held_close,
      held_by: a.held_by,
      triage: t.triage,
      asks: a.asks,
      decision: a.decision,
      routed: routed(a),
      note: a.note,
      ready_at: a.ready_at,
      taken_at: if(a.status == "active", do: taken_at),
      updated_at: a.updated_at,
      task_title: t.title,
      labels: t.labels,
      retired_labels: t.retired_labels,
      priority: t.priority,
      mark: t.mark,
      batch_rule: t.batch_rule,
      batch: t.batch,
      project: t.project,
      owner: t.owner
    }
  end

  # The work lines of the residents holding these activities (the witness,
  # 2026-11-23: a card should say where its step stands): what each runs,
  # since when, or why it rests. Under the caller's platform scope.
  defp lines(rows) do
    ids =
      for {a, _t} <- rows,
          id = resident_of(a.assignee),
          is_binary(id),
          match?({:ok, _}, Ecto.UUID.cast(id)),
          uniq: true,
          do: id

    if ids == [] do
      %{}
    else
      runs =
        Repo.all(from(r in Oneiroi.Sunna.Store.WorkRun, where: r.resident_id in ^ids))
        |> Enum.group_by(& &1.resident_id)

      Repo.all(from(q in Oneiroi.Sunna.Store.WorkLine, where: q.resident_id in ^ids))
      |> Map.new(
        &{&1.resident_id,
         {&1, Enum.sort_by(Map.get(runs, &1.resident_id, []), fn r -> r.seq end)}}
      )
    end
  end

  defp resident_of(assignee), do: Rules.assignee_resident_id(assignee)

  # A card's line: running this step (and since when, by its run,
  # sunna#169), running others, or resting with its reason; nil for a
  # witness's step.
  defp line_of(a, lines) do
    case lines[resident_of(a.assignee)] do
      nil ->
        nil

      {q, runs} ->
        case Enum.find(runs, &(&1.household == a.household_id and &1.act == a.act_id)) do
          %{} = run ->
            %{state: "running", since: run.since, run_id: run.run_id}

          nil when runs != [] ->
            %{state: "busy", other: hd(runs).act}

          nil ->
            %{state: "resting", reason: q.rested_reason, since: q.rested_at}
        end
    end
  end
end
