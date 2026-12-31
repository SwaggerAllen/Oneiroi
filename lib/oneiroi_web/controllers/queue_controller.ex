defmodule OneiroiWeb.QueueController do
  @moduledoc """
  The house queue (sunna#80, lily:design/queue-ia rev 5) as the Work
  screen reads and moves it: one queue a household, every member's. The
  household is the caller's own (`Gaia.household_of/1`); the queue
  refuses anyone not a member. Takes, finishes and decisions read the
  artifact's head at the moment of the move (`Oneiroi.Brain.queue_take/4` and its kin).

  The same actions serve a succession workspace's own queue (sunna#135)
  under `/v1/residents/:id/succession/workspace/queue…`, `:id` the
  resident whose succession it is: the queue is keyed on the workspace,
  found from the caller's own roster rows (`Seshat.succession_space/2`),
  and a caller on no such roster is refused by name, 403, never shown
  that one exists.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Brain
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Error, as: SunnaError
  alias Oneiroi.Truss
  alias OneiroiWeb.Params
  alias OneiroiWeb.QueuePluginJSON
  alias OpenApiSpex.{Reference, Schema}

  tags(["household"])

  plug(:household)

  # sunna#217's window: a write naming her coder claude-code:<id> is read
  # as coder:<id>, answered with a deprecation header; after the window's
  # last day it is refused, naming the new spelling.
  plug(
    :coder_alias
    when action not in [
           :show,
           :board,
           :waiting,
           :activities,
           :records,
           :review_entries,
           :task_page,
           :template_gates,
           :plugins,
           :task_sessions,
           :task_rounds
         ]
  )

  operation(:show,
    summary:
      "The house queue's overview: whether it is paused, the household's M and its bounds (sunna#179; null on a succession workspace's queue), the members as the queue names them, the projects, the templates (and the starters the platform ships), and the tasks open first",
    responses: [
      ok:
        {"the queue", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueOverview"}}
    ]
  )

  # One transaction for the whole read (apsu#69): its two dozen scoped
  # reads each paid a begin, a scope and a commit of their own, three
  # round trips a read, most of the time it took on a busy database.
  def show(conn, params), do: json(conn, Oneiroi.Scope.batch(fn -> overview(conn, params) end))

  defp overview(conn, params) do
    h = conn.assigns.household_id
    state = Sunna.queue_state(h)
    tasks = with_documents(h, tasks_with_lines(h, Sunna.queue_tasks(h)))
    waiting = for %{input: [_ | _]} = t <- tasks, do: t.number

    %{
      # What waits on someone's input (sunna/queue#48): Work's header
      # count, opening the Backlog's Waiting on input filter.
      waiting_on_input: %{count: length(waiting), tasks: waiting},
      labels: elem(Sunna.queue_action(h, "labels", %{}, actor(conn)), 1),
      household_id: h,
      me: me(conn),
      # The house queue's one switch (sunna#94).
      paused: state.paused == true,
      paused_at: state.paused_at,
      # The household's M (sunna#179), set on its Work screen; a succession
      # workspace's queue, under a resident's path, has none.
      parallel: if(Map.has_key?(params, "id"), do: nil, else: Sunna.work_household_parallel(h)),
      members: Sunna.queue_members(h),
      projects: Enum.map(Sunna.queue_projects(h), &project/1),
      templates: Enum.map(Sunna.queue_templates(h), &template/1),
      starters:
        for(
          {name, t} <- Sunna.queue_starters(),
          do: %{name: name, title: t.title, layers: t.layers}
        ),
      tasks: tasks
    }
  end

  # Each task's documents, and what it waits on from a person
  # (sunna/queue#48): the overview's tasks and the task page's alike.
  defp with_documents(h, tasks) do
    numbers = Enum.map(tasks, & &1.number)
    docs = Sunna.queue_documents(h, numbers)
    input = Sunna.queue_waiting_on_input(h, numbers)

    Enum.map(
      tasks,
      &Map.merge(&1, %{
        documents: Map.get(docs, &1.number, []),
        input: Map.get(input, &1.number, [])
      })
    )
  end

  operation(:waiting,
    summary:
      "Waiting on me (§2.2, sunna#191): `now`, what needs who's decision or action now, the only group counted (open questions they answer, their ready or active steps in an open layer, a review only while it can be decided, a resident's Claude Code's counting as hers); `later`, what comes to them later, each `until` what opens it (later layers, a task waiting on another, sunna#144, and the blocked, failed and those waiting on a merge or a release). Kept until the screens move over: who's own ready and active activities in the one order (sunna#143), those ready in a closed backlog entry, not scheduled, and the tasks who owns with their next action. `who` defaults to the caller",
    parameters: [who: [in: :query, type: :string]],
    responses: [
      ok:
        {"the view", "application/json", %Reference{"$ref": "#/components/schemas/QueueWaiting"}}
    ]
  )

  def waiting(conn, params) do
    h = conn.assigns.household_id
    who = blank(params["who"]) || me(conn)
    w = Sunna.queue_waiting_on(h, who)

    json(conn, %{
      who: who,
      marks: w.marks,
      now: w.now,
      questions: w.questions,
      later: w.later,
      ready: w.ready,
      not_scheduled: w.not_scheduled,
      owned:
        Enum.map(w.owned, &%{task: task(&1.task, %{}), next: activity(&1.next, nil, me(conn))})
    })
  end

  operation(:activities,
    summary:
      "Activities by filter (§2.1): `who` (an assignee, anyone, unknown), `view` (comma-separated: ready, waiting, active, blocked, failed, done, skipped, listening), `project`, `type` (an activity type) and `task` (a number); each with its task and, when blocked on a task, that task's title, next action and whose it is. Work's Questions (client#34) is `type=question`: open is `view=ready,active`, answered `view=done`, each with `answered_at`, oldest ready first",
    parameters: [
      who: [in: :query, type: :string],
      view: [in: :query, type: :string],
      project: [in: :query, type: :string],
      type: [in: :query, type: :string],
      task: [in: :query, type: :integer]
    ],
    responses: [
      ok:
        {"the activities", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/QueueCard"}}}
    ]
  )

  def activities(conn, params) do
    views =
      case blank(params["view"]) do
        nil -> []
        v -> String.split(v, ",", trim: true)
      end

    json(
      conn,
      Sunna.queue_activities(conn.assigns.household_id, %{
        who: blank(params["who"]),
        views: views,
        project: blank(params["project"]),
        type: blank(params["type"]),
        task: int(params["task"])
      })
    )
  end

  operation(:records,
    summary:
      "Work's Records (client#35): each task's records grouped (proposal, the `design` slot; review evidence, each review's decisions at the pins they decided on; pr, the `pr` slot; supporting, sources and the rest), each led by its operative pin (an approved proposal's frozen pin, sunna#152; else the pin its open or latest decided step points at; else its current one) with the earlier pins superseded beneath. `task` scopes to one task, `who` to the records a member's ready or active open-layer steps are on (a resident's Claude Code's counting as hers); the two combine. `may_move`: the caller may add, change and detach the task's documents (sunna#91)",
    parameters: [
      task: [in: :query, type: :integer],
      who: [in: :query, type: :string]
    ],
    responses: [
      ok:
        {"the records", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueRecords"}}
    ]
  )

  def records(conn, params) do
    filter = %{task: int(params["task"]), who: blank(params["who"])}
    json(conn, %{tasks: Sunna.queue_records(conn.assigns.household_id, filter, actor(conn))})
  end

  operation(:task_page,
    summary:
      "One task's page (§2.4): the task, its layers of activities in order, what waits on it, its history, and the counts its links carry (client#36)",
    parameters: [number: [in: :path, type: :integer]],
    responses: [
      ok:
        {"the task", "application/json", %Reference{"$ref": "#/components/schemas/QueueTaskPage"}}
    ]
  )

  def task_page(conn, %{"number" => number}) do
    case Sunna.queue_task(conn.assigns.household_id, int(number)) do
      nil ->
        error(conn, 404, SunnaError.new(:sunna_queue_no_such_task, :sunna_web_queue_task_absent))

      page ->
        h = conn.assigns.household_id
        view = Sunna.task_move_view(h, page.task)

        json(conn, %{
          move_projects: Sunna.task_move_projects(h, page.task, actor(conn)),
          unfinished_move: view.unfinished_move,
          index_citation: index_citation(conn, view.index_doc),
          task:
            hd(
              with_documents(conn.assigns.household_id, [
                task(page.task, %{page.task.number => page.closed}, view.index_doc)
              ])
            ),
          layers:
            Enum.map(page.layers, fn l ->
              Enum.map(l, fn a ->
                a
                |> activity(Map.get(page.slot_waits, a.act_id), me(conn))
                |> Map.put(:scheduling_hold, Map.get(page.scheduling_holds, a.act_id))
                |> Map.put(:delegations, delegations(conn.assigns.household_id, a))
              end)
            end),
          waits_on: Enum.map(page.waits_on, &Map.take(&1, [:number, :title, :reason])),
          waiting_tasks: Enum.map(page.waiting_tasks, &Map.take(&1, [:number, :title, :reason])),
          questions: page.questions,
          frozen: page.frozen,
          successors: page.successors,
          history: Enum.map(page.history, &history/1),
          waivers: page.waivers,
          resets: page.resets,
          merge: page.merge,
          restore:
            Sunna.queue_restore_offer(conn.assigns.household_id, page.task.number, actor(conn)),
          priority:
            Sunna.queue_priority_offer(conn.assigns.household_id, page.task.number, actor(conn)),
          counts: %{
            # The viewer's unread in the task's threads (seshat#128, #129)
            # is Seshat's, read here since Sunna cannot call Seshat.
            chat_unread: chat_unread(conn, page.task.number),
            open_questions: page.open_questions
          },
          thread: Seshat.task_thread_path(page.task.number),
          gates: gates(conn, page.task.number),
          folders: Map.get(page, :folders, %{})
        })
    end
  end

  defp index_citation(%{path_params: %{"id" => _}}, _), do: nil
  defp index_citation(_, nil), do: nil

  defp index_citation(conn, path) do
    with slug when is_binary(slug) <- Gaia.household_slug(conn.assigns.household_id),
         do: Oneiroi.Ref.house(slug, "doc", path)
  end

  # A coder's step's runs of her secondary (sunna#218), as the page lists
  # them; nil for a step no coder holds.
  defp delegations(household_id, a) do
    case Sunna.queue_delegations(household_id, a) do
      nil ->
        nil

      runs ->
        Enum.map(runs, fn d ->
          d
          |> Map.take([
            :delegation_id,
            :runtime,
            :model,
            :outcome,
            :reason,
            :started_at,
            :turn_ref,
            :worktree,
            :brief,
            :final_message
          ])
          |> Map.put(:ended_at, d.ended)
        end)
    end
  end

  # The viewer's unread in a task's thread and its work document
  # threads (client#36); 0 where the house has no threads to read.
  defp chat_unread(conn, number) do
    case Seshat.household_work_threads(actor(conn), %{task: number}) do
      {:ok, %{tasks: tasks}} ->
        tasks
        |> Enum.filter(&(&1.number == number))
        |> Enum.flat_map(&[&1.thread | &1.doc_threads])
        |> Enum.map(&(&1.unread || 0))
        |> Enum.sum()

      _ ->
        0
    end
  end

  # The task's gate sheet (sunna/queue#29), nil when the queue has none.
  defp gates(conn, number) do
    case Sunna.queue_gate_sheet(conn.assigns.household_id, number, actor(conn)) do
      %{} = sheet -> QueuePluginJSON.sheet(sheet)
      _none -> nil
    end
  end

  operation(:gate,
    summary:
      "The gate act on a task (sunna/queue#29, #30): one review added or dropped, with a note. A drop is a witness's; an add a witness's or the task's owner's, in front of an activity it guards (ending a drop that names it) or at a position",
    parameters: [number: [in: :path, type: :integer]],
    request_body:
      {"the act", "application/json", %Reference{"$ref": "#/components/schemas/GateAct"}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def gate(conn, %{"number" => number} = p),
    do:
      done(
        conn,
        Sunna.queue_change_gate(
          conn.assigns.household_id,
          int(number),
          gate_attrs(p),
          actor(conn)
        )
      )

  operation(:template_gates,
    summary:
      "A template's gate sheet (sunna/queue#29, #30): its reviews by position, each pending, the one action valid for the caller, and its drops",
    parameters: [name: [in: :path, type: :string]],
    responses: [
      ok: {"the sheet", "application/json", %Reference{"$ref": "#/components/schemas/GateSheet"}}
    ]
  )

  def template_gates(conn, %{"name" => name}) do
    case Sunna.queue_template_gate_sheet(conn.assigns.household_id, name, actor(conn)) do
      %{} = sheet -> json(conn, QueuePluginJSON.sheet(sheet))
      refused -> done(conn, refused)
    end
  end

  operation(:template_gate,
    summary:
      "The gate act on a template (sunna/queue#29): steps named by position (`2.1`); tasks opened afterwards take the change",
    parameters: [name: [in: :path, type: :string]],
    request_body:
      {"the act", "application/json", %Reference{"$ref": "#/components/schemas/GateAct"}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def template_gate(conn, %{"name" => name} = p),
    do:
      done(
        conn,
        Sunna.queue_template_gate(conn.assigns.household_id, name, gate_attrs(p), actor(conn))
      )

  defp gate_attrs(p),
    do: %{
      change: p["change"],
      note: p["note"],
      review: blank(p["review"]),
      guards: blank(p["guards"]),
      position: int(p["position"]),
      spec: if(is_map(p["spec"]), do: p["spec"])
    }

  operation(:plugins,
    summary:
      "The household's activity plugins (sunna/queue#34), by enable unit: each enabled, available or conditional on what it still needs, its activities and what its enable asks",
    responses: [
      ok:
        {"the plugins", "application/json",
         %Schema{
           type: :object,
           required: [:plugins],
           properties: %{
             plugins: %Schema{
               type: :array,
               items: %Reference{"$ref": "#/components/schemas/ActivityPluginListed"}
             }
           }
         }}
    ]
  )

  def plugins(conn, _params),
    do: json(conn, %{plugins: Sunna.queue_plugin_units(conn.assigns.household_id)})

  operation(:enable_plugin,
    summary:
      "Enables an activity plugin's unit (sunna/queue#34), a witness's act with a note and what its enable asks; refused while a requirement is unmet, naming it",
    parameters: [key: [in: :path, type: :string]],
    request_body: {"the note and asks", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def enable_plugin(conn, %{"key" => key} = p) do
    asks = if is_map(p["asks"]), do: p["asks"], else: %{}

    done(
      conn,
      Sunna.queue_enable_plugin(
        conn.assigns.household_id,
        key,
        asks,
        blank(p["note"]),
        actor(conn)
      )
    )
  end

  operation(:disable_plugin,
    summary:
      "Disables an activity plugin's unit (sunna/queue#34), a witness's act; refused while an open task holds one of its activities or a schedule names a template holding one",
    parameters: [key: [in: :path, type: :string]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def disable_plugin(conn, %{"key" => key} = p),
    do:
      done(
        conn,
        Sunna.queue_disable_plugin(conn.assigns.household_id, key, blank(p["note"]), actor(conn))
      )

  operation(:open_project,
    summary: "Opens a project: slug, name, and owner (the caller unless named)",
    request_body: {"the project", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def open_project(conn, params) do
    attrs = %{slug: params["slug"], name: params["name"], owner: blank(params["owner"])}
    done(conn, Sunna.queue_open_project(conn.assigns.household_id, attrs, actor(conn)))
  end

  operation(:close_project,
    summary: "Closes a project, with a note",
    parameters: [slug: [in: :path, type: :string]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def close_project(conn, %{"slug" => slug} = params) do
    done(
      conn,
      Sunna.queue_close_project(conn.assigns.household_id, slug, params["note"], actor(conn))
    )
  end

  operation(:define_template,
    summary:
      "Defines a template (§7): name, and title and layers, or `from` a starter's name to copy it; a later definition of a name replaces it",
    request_body: {"the template", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def define_template(conn, params) do
    attrs = %{
      from: blank(params["from"]),
      title: params["title"],
      layers: params["layers"],
      roles: params["roles"]
    }

    done(
      conn,
      Sunna.queue_define_template(conn.assigns.household_id, params["name"], attrs, actor(conn))
    )
  end

  operation(:open_task,
    summary:
      "Opens a task: project, slug, title, outcome, owner; template (with roles and slots) or layers whole; start_layer (1-based) and links for work moved in part-way. Answers its number",
    request_body: {"the task", "application/json", %Schema{type: :object}},
    responses: [ok: {"its number", "application/json", %Schema{type: :object}}]
  )

  def open_task(conn, params) do
    attrs = %{
      project: params["project"],
      slug: params["slug"],
      title: params["title"],
      outcome: params["outcome"],
      owner: blank(params["owner"]),
      template: blank(params["template"]),
      layers: params["layers"],
      roles: params["roles"],
      slots: params["slots"],
      start_layer: int(params["start_layer"]),
      links: params["links"],
      source: source(params),
      # Proposals for triage, or a witness's complete filing (sunna/queue#6).
      batch: int(params["batch"]),
      labels: params["labels"],
      filing: %{surface: "witness", source_waits: params["source_waits"] == true}
    }

    h = conn.assigns.household_id

    # Every document it names is one that exists (sunna#95).
    with :ok <- Brain.queue_document_check(h, Brain.queue_document_citations(attrs)),
         {:ok, n} <- Sunna.queue_open_task(h, attrs, actor(conn)) do
      json(conn, %{number: n})
    else
      {:error, _} = refused -> done(conn, refused)
    end
  end

  operation(:triage,
    summary:
      "Triage (sunna/queue#13): `open`, the tasks in triage, attached first, each with what it holds, its waits, its three requirements (filled, proposed or missing), its priority and whether the reader may set it (`actions.priority`, sunna/queue#46); `decided`, the last seven days' decisions, or all with `all=true`; `count` and `holding`",
    parameters: [all: [in: :query, type: :boolean]],
    responses: [ok: {"the list", "application/json", %Schema{type: :object}}]
  )

  def triage(conn, params),
    do:
      json(
        conn,
        Sunna.queue_triage_list(conn.assigns.household_id,
          all: params["all"] in [true, "true"],
          actor: actor(conn)
        )
      )

  operation(:triage_accept,
    summary:
      "Accepts tasks from triage (sunna/backlog#12): `tasks` (or `task`), `batch` (a hand batch, or none when the labels and priority match a rule batch), `labels`, `priority` (1 to 5, or none to clear it, set with the accept as task_priority would set it, a refusal refusing the accept; left out, each keeps its own), `template` (another of the house's templates to rebuild it on as it is accepted, a resident's only on a task she owns), `source_waits` (true or false to set or clear the source's wait, its owner's or a witness's; a clear needs `note`); each task checked on its own",
    request_body: {"the accept", "application/json", %Schema{type: :object}},
    responses: [ok: {"each task's result", "application/json", %Schema{type: :object}}]
  )

  def triage_accept(conn, p) do
    numbers = Enum.map(List.wrap(p["tasks"] || p["task"]), &int/1)

    attrs = %{
      batch: int(p["batch"]),
      labels: p["labels"],
      template: blank(p["template"]),
      priority: p["priority"],
      source_waits: p["source_waits"],
      note: blank(p["note"])
    }

    results =
      Sunna.queue_triage_accept_many(
        conn.assigns.household_id,
        numbers,
        attrs,
        actor(conn),
        triage_ctx(conn)
      )

    json(conn, %{
      results:
        Enum.map(results, fn
          {n, {:ok, _}} -> %{task: n, ok: true}
          {n, {:error, e}} -> %{task: n, ok: false, error: e.details[:named] || e.meaning}
        end)
    })
  end

  operation(:triage_fold,
    summary:
      "Folds an attached filing back into its source (sunna/queue#9): `owing` the earlier work step a review's fold goes to when it has no work throwback, `read` the source's outcome as the page showed it, `note`",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the fold", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def triage_fold(conn, %{"number" => number} = p) do
    attrs = %{owing: blank(p["owing"]), read: p["read"], note: blank(p["note"])}

    conn.assigns.household_id
    |> Sunna.queue_triage_fold(int(number), attrs, actor(conn), triage_ctx(conn))
    |> then(&done(conn, triaged(&1)))
  end

  operation(:triage_drop,
    summary: "Drops a task from triage (sunna/queue#6): `note`, the reason, stored word for word",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the drop", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def triage_drop(conn, %{"number" => number} = p) do
    conn.assigns.household_id
    |> Sunna.queue_triage_drop(int(number), p["note"], actor(conn), triage_ctx(conn))
    |> then(&done(conn, triaged(&1)))
  end

  # A witness's page decides from his own surface (sunna/queue#12); a
  # held approval's head is read by the queue as it is taken up
  # (sunna/queue#7).
  defp triage_ctx(_conn), do: %{surface: "witness"}

  defp triaged({:ok, _}), do: :ok
  defp triaged(other), do: other

  operation(:move,
    summary:
      "Moves an activity: take, finish (note, result: an implement's pull request is attached to the merge review after it, sunna#141), skip (note), block (reason: a stuck step; a task waits on a task by its own wait, sunna#145), reopen (note), unwaive (note: the reviewer's waiver taken back, her standing waiver on the task withdrawn and a review she waived open again, sunna#184), own_layer (note: the activity into a new layer of its own directly after it, sunna#131; an asking step takes its questions with it, sunna#197), withdraw_close (note: the step's close waiting on a spin-off in triage withdrawn, the step's holder's, her coder's or a witness's, sunna/queue#7), hand_off (note, session_key: a step held by her coder, `coder:<id>`, handed to it, by her or a witness, sunna#117, and bound to the conversation of her primary coder session_key names, or to her one open conversation, or pending with none open, sunna#219), fail (reason), attach_pr (artifact: a pull request's citation, github:pr/<n> or its address, onto a review whose approval lets a merge, sunna#139), runs_back (note: the witness gives a resident's activity its runs back, sunna#106), assign (assignee, note), or decide a review (outcome approved, changes, declined or waived; a step's finish, skip and every decision on it wait for its own open questions, sunna#197; a move naming a question, by its citation or an old alias, is refused naming the question move that fits, sunna#180, a review still pending waived ahead, sunna#184; pin, return_to, withhold, note, the note optional for a waiver; waive_rest with approved or waived, sunna#181)",
    parameters: [
      number: [in: :path, type: :integer],
      act: [in: :path, type: :string],
      move: [in: :path, type: :string]
    ],
    request_body: {"the move's fields", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def move(conn, %{"number" => number, "act" => act, "move" => move} = p) do
    h = conn.assigns.household_id
    a = actor(conn)
    n = int(number)

    done(conn, apply_move(move, p, {h, n, act}, a))
  end

  operation(:fill_slot,
    summary: "Fills a template's open artifact slot (slot:<name>) with its citation",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"slot and artifact", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def fill_slot(conn, %{"number" => number} = p) do
    h = conn.assigns.household_id

    result =
      with :ok <- Brain.queue_document_check(h, [p["artifact"]]),
           do: Brain.queue_fill_slot(h, int(number), p["slot"], p["artifact"], actor(conn))

    done(conn, result)
  end

  operation(:attach_document,
    summary:
      "Attaches a document to a task (sunna#91): citation, and role, a slot name or source (the default); its owner's, a witness's, or the holder of one of its activities",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"citation and role", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def attach_document(conn, %{"number" => number} = p) do
    h = conn.assigns.household_id

    result =
      with :ok <- Brain.queue_document_check(h, [p["citation"]]),
           do: Sunna.queue_attach_document(h, int(number), p["citation"], p["role"], actor(conn))

    done(conn, result)
  end

  operation(:detach_document,
    summary: "Detaches a document attached to a task (sunna#91)",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"citation", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def detach_document(conn, %{"number" => number} = p) do
    done(
      conn,
      Sunna.queue_detach_document(
        conn.assigns.household_id,
        int(number),
        p["citation"],
        actor(conn)
      )
    )
  end

  operation(:document_tasks,
    summary: "The tasks a document belongs to (sunna#91), by its citation, open first",
    parameters: [citation: [in: :query, type: :string, required: true]],
    responses: [
      ok:
        {"the tasks", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/QueueTaskRef"}}}
    ]
  )

  def document_tasks(conn, p),
    do:
      json(
        conn,
        Sunna.queue_tasks_for_document(conn.assigns.household_id, to_string(p["citation"] || ""))
      )

  operation(:edit_layers,
    summary:
      "Edits an open task's layers (sunna#85): layers, the whole new arrangement, each entry an existing activity by id (with fields to change while it is pending) or a new activity's spec; note, why. What started stays put; the layers before the open one stay as they are",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"layers and note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def edit_layers(conn, %{"number" => number} = p) do
    h = conn.assigns.household_id

    # A document it names is one that exists (sunna#95).
    result =
      with :ok <-
             Brain.queue_document_check(h, Brain.queue_document_citations(%{layers: p["layers"]})),
           do: Sunna.queue_edit_layers(h, int(number), p["layers"], p["note"], actor(conn))

    done(conn, result)
  end

  operation(:questions,
    summary:
      "Work → Questions (sunna#197): the household's questions, each its own object on its asking step, filtered by `answerer` (an assignee, or `me`), `task` (a number) and `status` (comma-separated: open, answered, withdrawn, superseded); each with its task's title and, while open, the seconds it has been open. Open ones first, the longest open leading",
    parameters: [
      answerer: [in: :query, type: :string],
      task: [in: :query, type: :integer],
      status: [in: :query, type: :string]
    ],
    responses: [
      ok:
        {"the questions", "application/json",
         %Schema{
           type: :array,
           items: %Reference{"$ref": "#/components/schemas/QueueQuestionListed"}
         }}
    ]
  )

  def questions(conn, params) do
    answerer =
      case blank(params["answerer"]) do
        "me" -> me(conn)
        other -> other
      end

    statuses =
      case blank(params["status"]) do
        nil -> nil
        v -> String.split(v, ",", trim: true)
      end

    json(
      conn,
      Sunna.queue_questions(conn.assigns.household_id, %{
        answerer: answerer,
        task: int(params["task"]),
        status: statuses
      })
    )
  end

  operation(:question_read,
    summary:
      "One question of a task (sunna#197) by its citation (`50.8%2Fq1`, URL-encoded) or an old question activity's id, its permanent alias (`50.15`); 404 when it names neither",
    parameters: [number: [in: :path, type: :integer], q: [in: :path, type: :string]],
    responses: [
      ok:
        {"the question", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:question],
           properties: %{
             question: %Reference{"$ref": "#/components/schemas/QueueQuestionListed"}
           }
         }}
    ]
  )

  def question_read(conn, %{"number" => number, "q" => q}) do
    case Sunna.queue_question(conn.assigns.household_id, int(number), q) do
      nil ->
        error(
          conn,
          404,
          SunnaError.new(:sunna_queue_no_such_activity, :sunna_web_queue_question_absent)
        )

      question ->
        json(conn, %{question: question})
    end
  end

  operation(:question,
    summary:
      "Asks a question on the step that asks it (sunna#197): `asks` the asking step (in the open layer), `answerer` a member, `decision` the exact decision needed, `lean` what the decision will be if it goes unanswered (required); `subject` a document citation at its pin, `discussion` a thread's citation and `supersedes` an open question beside the same step it replaces, each optional. Its holder's, the owner's or a witness's; the step's work goes on and its close waits for the answer. Answers the question's citation",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the question", "application/json", %Schema{type: :object}},
    responses: [
      ok:
        {"its citation", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:citation],
           properties: %{citation: %Schema{type: :string}}
         }}
    ]
  )

  def question(conn, %{"number" => number} = p) do
    attrs = %{
      asks: blank(p["asks"]),
      answerer: blank(p["answerer"]),
      decision: p["decision"],
      lean: p["lean"],
      subject: blank(p["subject"]),
      discussion: blank(p["discussion"]),
      supersedes: blank(p["supersedes"])
    }

    case Sunna.queue_add_question(conn.assigns.household_id, int(number), attrs, actor(conn)) do
      {:ok, citation} -> json(conn, %{citation: citation})
      refused -> done(conn, refused)
    end
  end

  operation(:question_answer,
    summary:
      "Answers a question (sunna#197), its answerer's alone: `answer` the decision, naming the maintained documents it changes or that it changes none. The asking step may then close on it",
    parameters: [number: [in: :path, type: :integer], q: [in: :path, type: :string]],
    request_body: {"the answer", "application/json", %Schema{type: :object}},
    responses: [no_content: "answered"]
  )

  def question_answer(conn, %{"number" => number, "q" => q} = p) do
    h = conn.assigns.household_id
    no_content(conn, Sunna.queue_answer_question(h, int(number), q, p["answer"], actor(conn)))
  end

  operation(:question_withdraw,
    summary:
      "Withdraws a question (sunna#197): its asker's, the task's owner's or a witness's, with `note` (required); the lean stands as the decision",
    parameters: [number: [in: :path, type: :integer], q: [in: :path, type: :string]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [no_content: "withdrawn"]
  )

  def question_withdraw(conn, %{"number" => number, "q" => q} = p) do
    h = conn.assigns.household_id
    no_content(conn, Sunna.queue_withdraw_question(h, int(number), q, p["note"], actor(conn)))
  end

  operation(:question_route,
    summary:
      "Passes a question to a witness (sunna#178, #197): its resident answerer's alone, while it is open, `assignee` the witness and `note` why it is his decision and what she recommends; he is its answerer then",
    parameters: [number: [in: :path, type: :integer], q: [in: :path, type: :string]],
    request_body: {"the route", "application/json", %Schema{type: :object}},
    responses: [no_content: "routed"]
  )

  def question_route(conn, %{"number" => number, "q" => q} = p) do
    h = conn.assigns.household_id
    a = actor(conn)

    no_content(
      conn,
      Sunna.queue_route_question(h, int(number), q, blank(p["assignee"]), p["note"], a)
    )
  end

  operation(:task_project,
    summary: "Move a task to another open project on the house queue (sunna/queue#100)",
    parameters: [number: [in: :path, type: :integer]],
    request_body:
      {"destination and optional note", "application/json",
       %Schema{
         type: :object,
         required: [:project],
         properties: %{project: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [
      ok:
        {"project change", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueProjectChanged"}}
    ]
  )

  def task_project(%{path_params: %{"id" => _}} = conn, _),
    do: done(conn, Sunna.task_project_house_only())

  def task_project(conn, %{"number" => number} = p) do
    case Sunna.move_task_project(
           conn.assigns.household_id,
           int(number),
           p["project"],
           p["note"],
           actor(conn)
         ) do
      {:ok, answer} -> json(conn, answer)
      other -> done(conn, other)
    end
  end

  operation(:note,
    summary:
      "A note-only move on a task (sunna#159), its owner's or a witness's: in its history, on its page and index document; no layer changes and the task is not forked",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def note(conn, %{"number" => number} = p),
    do:
      done(
        conn,
        Sunna.queue_note_task(conn.assigns.household_id, int(number), p["note"], actor(conn))
      )

  operation(:stand_waiver,
    summary:
      "Waive all my reviews on a task (sunna#184): the caller's standing waiver set from the task, every review of hers live now waived and each later one as it becomes ready; note optional",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def stand_waiver(conn, %{"number" => number} = p),
    do:
      done(
        conn,
        Sunna.queue_stand_waiver(
          conn.assigns.household_id,
          int(number),
          blank(p["note"]),
          actor(conn)
        )
      )

  operation(:withdraw_waiver,
    summary:
      "Unwaive all (sunna#184): the caller's standing waiver on a task withdrawn; reviews already waived stay waived, each unwaived on its own; note optional",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def withdraw_waiver(conn, %{"number" => number} = p),
    do:
      done(
        conn,
        Sunna.queue_withdraw_waiver(
          conn.assigns.household_id,
          int(number),
          nil,
          blank(p["note"]),
          actor(conn)
        )
      )

  operation(:task_sessions,
    summary:
      "A task's sessions as the caller sees them (client#43, sunna/work#3, sunna/work#5): one entry for each resident on the task, whether the caller reads and writes to her session and, when not, the check that says no; and the task's worker, or null. The transcript is read with the conversation routes, which refuse a locked session; a message is sent with the turn route, which refuses each check by its own kind",
    parameters: [number: [in: :path, type: :integer]],
    responses: [
      ok:
        {"the sessions", "application/json",
         %Reference{"$ref": "#/components/schemas/TaskSessions"}}
    ]
  )

  def task_sessions(%{assigns: %{principal: p}} = conn, %{"number" => number}) do
    case Sunna.task_sessions(conn.assigns.household_id, int(number), p.account_id) do
      {:ok, sessions} -> json(conn, sessions)
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:open_task_session,
    summary:
      "Opens a resident's task session for the caller's first message to her (sunna/work#5), or answers her open one's key: refused, each by its own kind, where she has not agreed to her witness reading her work sessions, she is another witness's resident, the task is closed or she is not on it",
    parameters: [
      number: [in: :path, type: :integer],
      resident_id: [in: :path, type: :string]
    ],
    responses: [
      created:
        {"its key", "application/json",
         %Schema{type: :object, properties: %{key: %Schema{type: :string}}}}
    ]
  )

  def open_task_session(%{assigns: %{principal: p}} = conn, %{
        "number" => number,
        "resident_id" => resident_id
      }) do
    case Sunna.task_session_open(
           conn.assigns.household_id,
           int(number),
           p.account_id,
           resident_id
         ) do
      {:ok, key} ->
        conn |> put_status(201) |> json(%{key: key})

      {:error, %{kind: :sunna_queue_no_such_task} = e} ->
        error(conn, 404, e)

      {:error, %{kind: :sunna_work_session_not_on_task} = e} ->
        error(conn, 404, e)

      {:error, %{kind: kind} = e}
      when kind in [
             :sunna_work_session_not_agreed,
             :sunna_work_session_opened_before_consent,
             :sunna_work_session_other_witness,
             :sunna_work_session_closed
           ] ->
        error(conn, 403, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  operation(:drop,
    summary: "Drops a task, with a note; what waits on it is released",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def drop(conn, %{"number" => number} = p) do
    done(conn, Sunna.queue_drop(conn.assigns.household_id, int(number), p["note"], actor(conn)))
  end

  operation(:task_rounds,
    summary:
      "The rounds running in a task's threads (seshat/turns#2): each with its thread, its round id, its pass, the resident whose turn is out now, when it started and who started it. The witness stops one with the stop route",
    parameters: [number: [in: :path, type: :integer]],
    responses: [
      ok:
        {"the rounds", "application/json", %Reference{"$ref": "#/components/schemas/TaskRounds"}}
    ]
  )

  def task_rounds(conn, %{"number" => number}) do
    h = conn.assigns.household_id
    n = int(number)

    case Sunna.queue_task(h, n) do
      nil ->
        error(
          conn,
          404,
          SunnaError.new(:sunna_queue_no_such_task, :sunna_web_queue_rounds_task_absent)
        )

      _task ->
        json(conn, %{rounds: Sunna.task_rounds(h, n)})
    end
  end

  operation(:stop_task_round,
    summary:
      "The witness stops the round running in a task's thread or one of its work document threads (seshat/turns#2): `thread` its path, the task's own thread when none; no turn after the one out now. Refused `sunna_task_round_none` when no round runs there",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the thread", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def stop_task_round(conn, %{"number" => number} = p) do
    n = int(number)
    thread = if is_binary(p["thread"]), do: p["thread"], else: Seshat.task_thread_path(n)
    done(conn, Sunna.task_round_stop(conn.assigns.household_id, n, thread))
  end

  operation(:task_wait,
    summary:
      "Sets the task waiting on another task's completion (sunna#144), its owner's or a witness's: `on` the task and `reason`. While it waits its steps not yet started are offered by no line; it clears by itself when that task is complete or dropped",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the wait", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def task_wait(conn, %{"number" => number} = p),
    do:
      done(
        conn,
        Sunna.queue_task_wait(
          conn.assigns.household_id,
          int(number),
          int(p["on"]),
          p["reason"],
          actor(conn)
        )
      )

  operation(:task_unwait,
    summary:
      "Removes the task's wait on another task (sunna#144), its owner's or a witness's: `on` the task and a `note`",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the wait", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def task_unwait(conn, %{"number" => number} = p),
    do:
      done(
        conn,
        Sunna.queue_task_unwait(
          conn.assigns.household_id,
          int(number),
          int(p["on"]),
          p["note"],
          actor(conn)
        )
      )

  operation(:archive,
    summary:
      "Archives a task made by mistake (sunna#120), with a note: dropped first if open, then out of the backlog, what finished and the task lists",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def archive(conn, %{"number" => number} = p) do
    done(
      conn,
      Sunna.queue_archive(conn.assigns.household_id, int(number), p["note"], actor(conn))
    )
  end

  operation(:reset_template,
    summary:
      "Resets a task that has not started onto its template's current version (sunna#205), a witness's: `template` names a template of the house's to reset it onto in place of its own, which becomes its template (a task opened from no template needs one), left out for its own; refused naming the first fact that shows it started; an optional reason; no dry run",
    parameters: [number: [in: :path, type: :integer]],
    request_body:
      {"the reason, and the template to reset onto", "application/json",
       %Schema{
         type: :object,
         properties: %{
           reason: %Schema{type: :string, nullable: true},
           template: %Schema{
             type: :string,
             nullable: true,
             description:
               "A template of the house's, by name, to reset the task onto in place of its own; left out or null for its own (sunna#205)."
           }
         }
       }},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def reset_template(conn, %{"number" => number} = p) do
    with {:ok, reason} <- reason(p),
         {:ok, template} <- reset_onto(p) do
      done(
        conn,
        Sunna.queue_reset_template(
          conn.assigns.household_id,
          int(number),
          reason,
          template,
          actor(conn)
        )
      )
    else
      {:error, _} = refused -> done(conn, refused)
    end
  end

  operation(:reset_documents,
    summary:
      "Resets a task's documents (sunna#206), a witness's: what it generated detached, a taken step cancelled and its holder told, an open question withdrawn by the platform (sunna#197) and its answerer told, the task rebuilt as not started; an optional reason; no dry run",
    parameters: [number: [in: :path, type: :integer]],
    request_body: {"the reason", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def reset_documents(conn, %{"number" => number} = p) do
    case reason(p) do
      {:ok, reason} ->
        done(
          conn,
          Sunna.queue_reset_documents(conn.assigns.household_id, int(number), reason, actor(conn))
        )

      {:error, _} = refused ->
        done(conn, refused)
    end
  end

  # The template a template reset is onto (sunna#205): absent or null for
  # the task's own, or a name; anything else refused by name, never
  # coerced.
  defp reset_onto(%{"template" => t}) when is_binary(t) and t != "", do: {:ok, t}
  defp reset_onto(%{"template" => nil}), do: {:ok, nil}

  defp reset_onto(%{"template" => _other}),
    do:
      {:error,
       SunnaError.new(:sunna_queue_invalid, :sunna_queue_reset_template_name,
         named: "template must be a template's name, or left out for the task's own"
       )}

  defp reset_onto(_none), do: {:ok, nil}

  # A reset's reason: absent, or text (sunna#206); anything else refused
  # by name, never coerced.
  defp reason(%{"reason" => r}) when is_binary(r) or is_nil(r), do: {:ok, r}

  defp reason(%{"reason" => _other}),
    do:
      {:error,
       SunnaError.new(:sunna_queue_invalid, :sunna_queue_reset_reason,
         named: "reason must be text"
       )}

  defp reason(_none), do: {:ok, nil}

  operation(:pause,
    summary:
      "Pauses the house queue for every resident (sunna#94): nothing starts on anyone's line until it runs again; a witness's, with a note",
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def pause(conn, p),
    do: done(conn, Sunna.queue_pause(conn.assigns.household_id, p["note"], actor(conn)))

  operation(:resume,
    summary: "Lets the house queue run again (sunna#94); every resident's line checks at once",
    request_body: {"the note", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def resume(conn, p),
    do:
      done(
        conn,
        Sunna.queue_resume(conn.assigns.household_id, p["note"], actor(conn), p["revision"])
      )

  operation(:board,
    summary:
      "Read or change labels, priorities, questionable marks and batches, page through the backlog or its flat list, triage in bulk, restore a dropped task or reset one onto its template (brain/queue#2)",
    request_body: {"action and arguments", "application/json", %Schema{type: :object}},
    responses: [ok: {"action result", "application/json", %Schema{type: :object}}]
  )

  def board(conn, _params) do
    {action, args} = Map.pop(conn.body_params, "action")

    case Sunna.queue_action(conn.assigns.household_id, action, args, actor(conn),
           head: &Brain.queue_head/2
         ) do
      {:ok, result} -> json(conn, result)
      other -> done(conn, other)
    end
  end

  operation(:backlog,
    summary:
      "The backlog (sunna#103): the open tasks' entries in priority order, each a batch (number, name, tasks in order) or a task in no batch, open or closed, the top always open; and what finished, newest first",
    responses: [
      ok:
        {"the backlog", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueBacklog"}}
    ]
  )

  def backlog(conn, _params),
    do: json(conn, Oneiroi.Scope.batch(fn -> Sunna.queue_backlog(conn.assigns.household_id) end))

  operation(:review_entries,
    summary:
      "The caller's reviews the backlog's cards carry (sunna/queue#52): each review of hers on an open task that is ready, active, pending behind a layer still to open or blocked, waived or approved and waiting on its merge, in the task's layer order; each with its target at the revision its decision is checked against, whether the document screen can display it, where a tap opens it (the document, a pull request's page, or the activity's), its hold in words, the same holds the document screen reads for it (sunna/queue#3), and whether it is hers to submit now: her approval held by nothing, on a document screen that can display it",
    responses: [
      ok:
        {"the entries", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:entries],
           properties: %{
             entries: %Schema{
               type: :array,
               items: %Reference{"$ref": "#/components/schemas/ReviewEntry"}
             }
           }
         }}
    ]
  )

  def review_entries(conn, _params) do
    readers = Gaia.witnessed_residents(actor(conn).id)
    entries = Brain.queue_review_entries(conn.assigns.household_id, me(conn), readers)
    json(conn, %{entries: entries})
  end

  operation(:sort_preview,
    summary: "Preview dependency order for one batch without writing",
    parameters: [batch: [in: :path, type: :integer, required: true]],
    responses: [
      ok:
        {"the preview", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueSortPreview"}}
    ]
  )

  def sort_preview(conn, %{"batch" => batch}) do
    case Sunna.queue_sort_preview(conn.assigns.household_id, int(batch)) do
      {:ok, preview} -> json(conn, preview)
      refusal -> done(conn, refusal)
    end
  end

  operation(:apply_sort,
    summary: "Recompute and apply dependency order to one batch",
    parameters: [batch: [in: :path, type: :integer, required: true]],
    request_body:
      {"members, waits and leftovers from the preview", "application/json",
       %Schema{type: :object}},
    responses: [
      ok:
        {"the backlog it wrote", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueArranged"}}
    ]
  )

  def apply_sort(conn, %{"batch" => batch}),
    do:
      arranged(
        conn,
        Sunna.queue_apply_sort_answered(
          conn.assigns.household_id,
          int(batch),
          conn.body_params,
          actor(conn)
        )
      )

  operation(:arrange,
    summary:
      "Arranges the backlog (sunna#103), a witness's: entries in order, each {batch, tasks, open} or {task, open}; the lines whose order it moved check at once (sunna/backlog#14), and it answers the backlog it wrote",
    request_body: {"the entries", "application/json", %Schema{type: :object}},
    responses: [
      ok:
        {"the backlog it wrote", "application/json",
         %Reference{"$ref": "#/components/schemas/QueueArranged"}}
    ]
  )

  def arrange(conn, p),
    do:
      arranged(
        conn,
        Sunna.queue_arrange_answered(
          conn.assigns.household_id,
          List.wrap(p["entries"]),
          actor(conn),
          p["revision"]
        )
      )

  # The page sets its backlog from the answer instead of reading it again
  # (sunna/backlog#14).
  defp arranged(conn, {:ok, backlog}), do: json(conn, %{ok: true, backlog: backlog})
  defp arranged(conn, refusal), do: done(conn, refusal)

  operation(:make_batch,
    summary:
      "Makes the next numbered batch of the backlog (sunna#103), a witness's, with an optional name",
    request_body: {"the name", "application/json", %Schema{type: :object}},
    responses: [ok: {"its number", "application/json", %Schema{type: :object}}]
  )

  def make_batch(conn, p) do
    case Sunna.queue_make_batch(conn.assigns.household_id, p["name"], actor(conn)) do
      {:ok, n} -> json(conn, %{number: n})
      other -> done(conn, other)
    end
  end

  # ---- helpers ----

  # A succession workspace's queue, keyed on the workspace (sunna#135).
  defp household(%{path_params: %{"id" => resident_id}} = conn, _opts) do
    case Seshat.succession_space(actor(conn), resident_id) do
      {:ok, {:succession, workspace_id}} ->
        assign(conn, :household_id, workspace_id)

      {:error, e} ->
        conn |> error(403, e) |> halt()
    end
  end

  defp household(conn, _opts) do
    case Gaia.household_of(actor(conn)) do
      id when is_binary(id) ->
        assign(conn, :household_id, id)

      _none ->
        conn
        |> error(404, SunnaError.new(:sunna_queue_not_a_member, :sunna_web_queue_no_household))
        |> halt()
    end
  end

  defp me(conn), do: Sunna.queue_me(actor(conn))

  defp apply_move("take", _p, {h, n, act}, a), do: Brain.queue_take(h, n, act, a)

  defp apply_move("finish", p, {h, n, act}, a),
    do: Brain.queue_finish(h, n, act, %{note: blank(p["note"]), result: blank(p["result"])}, a)

  defp apply_move("skip", p, {h, n, act}, a), do: Sunna.queue_skip(h, n, act, p["note"], a)

  # A `waits_on` sent is passed on to be refused by name (sunna#145).
  defp apply_move("block", p, {h, n, act}, a),
    do: Sunna.queue_block(h, n, act, p["reason"], int(p["waits_on"]), a)

  defp apply_move("reopen", p, {h, n, act}, a), do: Sunna.queue_reopen(h, n, act, p["note"], a)

  # A waiver taken back (sunna#184): her standing waiver withdrawn, and
  # the review open again when she had waived it.
  defp apply_move("unwaive", p, {h, n, act}, a),
    do: Sunna.queue_withdraw_waiver(h, n, act, blank(p["note"]), a)

  defp apply_move("own_layer", p, {h, n, act}, a),
    do: Sunna.queue_own_layer(h, n, act, p["note"], a)

  defp apply_move("withdraw_close", p, {h, n, act}, a),
    do: Sunna.queue_withdraw_held_close(h, n, act, blank(p["note"]), a)

  defp apply_move("hand_off", p, {h, n, act}, a),
    do: Sunna.queue_hand_off(h, n, act, blank(p["note"]), a, session_key: blank(p["session_key"]))

  defp apply_move("fail", p, {h, n, act}, a), do: Sunna.queue_fail(h, n, act, p["reason"], a)

  defp apply_move("runs_back", p, {h, n, act}, a),
    do: Sunna.queue_runs_back(h, n, act, blank(p["note"]) || "runs given back", a)

  defp apply_move("assign", p, {h, n, act}, a),
    do: Sunna.queue_assign(h, n, act, p["assignee"], blank(p["note"]), a)

  # A question is routed on its own route (sunna#178, #197), never as an
  # activity move.
  defp apply_move("route", _p, {_h, _n, act}, _a),
    do:
      {:error,
       SunnaError.new(:sunna_queue_question_refused, :sunna_web_queue_route_moved,
         named:
           "#{act}: only a question is routed, and on its own route (POST …/tasks/:n/questions/:q/route), never as an activity move"
       )}

  defp apply_move("attach_pr", p, {h, n, act}, a),
    do: Brain.queue_attach_pr(h, n, act, blank(p["artifact"]), a)

  defp apply_move("decide", p, {h, n, act}, a) do
    Brain.queue_decide(
      h,
      n,
      act,
      %{
        outcome: p["outcome"],
        pin: blank(p["pin"]),
        return_to: blank(p["return_to"]),
        withhold: p["withhold"] == true,
        waive_rest: p["waive_rest"] == true,
        note: p["note"]
      },
      a
    )
  end

  defp apply_move(_other, _p, _where, _a),
    do: {:error, SunnaError.new(:sunna_queue_invalid, :sunna_web_queue_move_unknown)}

  defp no_content(conn, :ok), do: send_resp(conn, 204, "")
  defp no_content(conn, refused), do: done(conn, refused)

  defp done(conn, :ok), do: json(conn, %{ok: true})
  defp done(conn, {:error, %{kind: :sunna_queue_not_a_member} = e}), do: error(conn, 404, e)

  # The hand-off's refusals about her coder's conversation (sunna#217,
  # #219): a conflict with the state of her machine, its word shown.
  defp done(conn, {:error, %{kind: kind} = e})
       when kind in [
              :sunna_handoff_coder_detached,
              :sunna_handoff_conversation_ambiguous,
              :sunna_handoff_conversation_unknown
            ],
       do: error(conn, 409, e)

  # A document that does not exist (sunna#95): its remedy names what was
  # meant, when the house holds it.
  defp done(conn, {:error, %{kind: :brain_queue_document_absent} = e}),
    do: error(conn, 422, %{e | remedy: Brain.queue_document_said(e)})

  # A refusal that names what failed says it first (sunna#121, #131).
  defp done(conn, {:error, %{details: details, meaning: meaning} = e}) when is_list(details) do
    case Keyword.get(details, :named) do
      named when is_binary(named) -> error(conn, 422, %{e | meaning: "#{named}: #{meaning}"})
      _none -> error(conn, 422, e)
    end
  end

  defp done(conn, {:error, e}), do: error(conn, 422, e)

  defp project(p),
    do: Map.take(p, [:slug, :name, :owner, :status, :opened_at, :closed_at, :note])

  defp template(t),
    do: %{name: t.name, title: t.title, layers: t.layers["layers"], defined_at: t.defined_at}

  # The tasks with their closed lines (sunna#147).
  defp tasks_with_lines(h, tasks) do
    lines = Sunna.queue_closed_lines(h, tasks)
    Enum.map(tasks, &task(&1, lines))
  end

  # Overview and Waiting also expose the index. Their task rows carry
  # the same move record as the page (sunna/queue#103).
  defp task(%{project_move: nil} = t, lines), do: task(t, lines, t.index_doc)
  defp task(t, lines), do: task(t, lines, Sunna.task_move_view(t.household_id, t).index_doc)

  defp task(t, lines, index),
    do:
      t
      |> Map.take([
        :number,
        :project,
        :slug,
        :mark,
        :labels,
        :priority,
        :batch,
        :batch_rule,
        :title,
        :outcome,
        :owner,
        :template,
        :template_version,
        :forked,
        :links,
        :status,
        :open_layer,
        :opened_by,
        :opened_at,
        :completed_at,
        :archived_at,
        :note,
        :source_task,
        :source_act,
        :resolve_conflicts,
        :bounces,
        :escalated,
        :triage,
        :filing,
        :triage_decision,
        :triage_decided_at,
        :owes
      ])
      |> Map.put(:index_doc, index)
      |> Map.put(:closed, Map.get(lines, t.number))
      # What opened it when a schedule did, and its timing (sunna/queue#36).
      |> Map.put(:schedule, QueuePluginJSON.schedule(t))
      |> Map.put(:timing, Sunna.queue_task_timing(t))

  # Its slot wait (sunna#215) as the task page reads it; nil elsewhere.
  defp activity(a, slot_wait, viewer)
  defp activity(nil, _slot_wait, _viewer), do: nil

  defp activity(a, slot_wait, viewer),
    do:
      a
      |> Map.take([
        :act_id,
        :task,
        :layer,
        :position,
        :name,
        :slot,
        :type,
        :assignee,
        :status,
        :view,
        :artifact,
        :destination,
        :surface_additions,
        :surface_additions_by,
        :action,
        :optional,
        :throwback,
        :imported,
        :reason,
        :pin,
        :approved_pin,
        :handed_off,
        :awaiting_merge,
        :awaiting_release,
        :waived_by,
        :waived_from,
        :merge_gate,
        :asks,
        :decision,
        :result,
        :note,
        :ready_at,
        :updated_at,
        :held_by,
        :held_close,
        :fold_lines
      ])
      |> Map.put(:gated, Sunna.queue_gated?(a))
      |> Map.put(:routed, Sunna.queue_routed(a))
      |> Map.put(:slot_wait, slot_wait)
      |> Map.put(:scheduling_hold, nil)
      # Her coder's binding and a limit block's source (sunna#219); the
      # step's runs of her secondary are the task page's alone (sunna#218).
      |> Map.put(:binding, coder_binding(a))
      |> Map.put(:source, Map.get(a, :block_source))
      |> Map.put(:delegations, nil)
      # Its plugin, suggested reviews and settings as the viewer reads them
      # (sunna/queue#27, #29, #36).
      |> Map.merge(Sunna.queue_activity_plugin(a, viewer))

  defp coder_binding(a) do
    case Sunna.queue_binding_view(a) do
      %{attempt_id: attempt, runtime: runtime} = binding when is_binary(attempt) ->
        case a.assignee do
          "coder:" <> id ->
            Map.put(binding, :delivery, Truss.delivery(id, attempt, runtime))

          _ ->
            binding
        end

      binding ->
        binding
    end
  end

  defp coder_alias(%Plug.Conn{params: params} = conn, _opts) do
    case Sunna.coder_alias(params) do
      {:ok, _same, false} ->
        conn

      {:ok, upcast, true} ->
        conn
        |> Map.put(:params, upcast)
        |> put_resp_header("oneiroi-deprecation", Sunna.coder_alias_line())

      {:error, e} ->
        conn |> error(422, e) |> halt()
    end
  end

  defp history(h),
    do: Map.take(h, [:act_id, :what, :outcome, :pin, :note, :actor_kind, :actor_id, :at])

  # An adjacent task's source (sunna#156): the task and activity it was
  # found in.
  defp source(%{"source_task" => task} = p) when not is_nil(task),
    do: %{task: int(task), act: blank(p["source_act"])}

  defp source(_p), do: nil

  defp blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  defp blank(_v), do: nil

  defp int(value), do: Params.integer(value, nil)
end
