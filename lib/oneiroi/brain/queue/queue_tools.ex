defmodule Oneiroi.Brain.Queue.QueueTools do
  @moduledoc """
  A resident's tools for the house queue (sunna#80, lily:design/queue-ia
  §2.1: her view is the same query with her as the viewer). Words she
  writes here reach every member, so the tools are the house's: held
  with the house and checked against the household audience before they
  run (`Oneiroi.Brain.Tools`).

  Except for a house-only project move (brain/queue#10), each takes `space` the way the house's tools do (brain#144,
  brain#146): `succession`, with `resident` naming whose for a judge on
  her panel, works the queue of a succession's workspace instead, keyed
  on the workspace (sunna#135), its roster the members it reaches and the
  only ones who act in it.
  """

  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.QueueDocs
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools

  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  import Oneiroi.Brain.Toolkit

  @board ~w(queue_labels queue_label_define queue_label_retire queue_task_labels queue_mark queue_mark_concern queue_mark_answer queue_mark_refer queue_mark_withdraw queue_batch queue_batch_make queue_batch_edit queue_batch_open queue_batch_close queue_batch_delete queue_batch_preview queue_backlog queue_task_priority queue_task_list queue_batch_place queue_batch_unplace queue_backlog_move queue_bulk queue_restore queue_task_reset)

  @check_space ["queue_task_project" | @board]

  @doc "The words a call carries, for the house audience's check."
  def candidate(args),
    do:
      [
        args["meaning"],
        args["concern"],
        args["rule"],
        args["question"],
        args["recommendation"],
        args["name"],
        args["title"],
        args["outcome"],
        args["note"],
        args["reason"],
        args["decision"],
        args["lean"],
        args["answer"]
        | for(%{"drop" => note} <- List.wrap(args["groups"]), do: note)
      ]
      |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
      |> Enum.join("\n\n")

  @doc "The specs (brain#136): every one held with the house, the writes carrying her words to it."
  def specs do
    act = %{task: %{type: "integer"}, act: %{type: "string"}}

    [
      spec("queue_labels", "Read the label set including retired names.", %{}, [],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_label_define",
        "Witness only. Define a unique lowercase slug and its one-line meaning.",
        %{name: %{type: "string"}, meaning: %{type: "string"}, note: %{type: "string"}},
        [:name, :meaning, :note],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_label_retire",
        "Witness only. Retire a label without removing it from tasks.",
        %{name: %{type: "string"}, note: %{type: "string"}},
        [:name, :note],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_task_project",
        "House queue only. Move a task you own to another open project by its slug, with an optional note. The task keeps its number. For an unfinished index move, repeat the same request to resume.",
        %{task: %{type: "integer"}, project: %{type: "string"}, note: %{type: "string"}},
        [:task, :project],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_task_labels",
        "Add or remove label names on a task: its owner, a holder of one of its activities, a witness, or on the house queue any resident on a live task, never closing a task that is open (sunna/backlog#5).",
        %{
          task: %{type: "integer"},
          add: %{type: "array", items: %{type: "string"}},
          remove: %{type: "array", items: %{type: "string"}}
        },
        [:task],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_mark",
        "Mark a live task questionable. Work pauses until answered or withdrawn. Defaults to the first witness.",
        %{task: %{type: "integer"}, question: %{type: "string"}, answerer: %{type: "string"}},
        [:task, :question],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_mark_concern",
        "Add a concern to the open mark.",
        %{task: %{type: "integer"}, concern: %{type: "string"}},
        [:task, :concern],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_mark_answer",
        "Answer as proceed, proceed_revised (outcome and class clarification or change), or drop. Only owner or witness revises or drops. A change restarts work and cancels active steps.",
        %{
          task: %{type: "integer"},
          answer: %{type: "string"},
          note: %{type: "string"},
          outcome: %{type: "string"},
          class: %{type: "string"}
        },
        [:task, :answer, :note],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_mark_refer",
        "Refer to a witness with recommendation revise (include outcome), drop or fold_back.",
        %{
          task: %{type: "integer"},
          recommendation: %{type: "string"},
          note: %{type: "string"},
          outcome: %{type: "string"}
        },
        [:task, :recommendation, :note],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_mark_withdraw",
        "Withdraw your own mark with a reason.",
        %{task: %{type: "integer"}, reason: %{type: "string"}},
        [:task, :reason],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch",
        "Read a batch by number, including finished members or its deletion.",
        %{batch: %{type: "integer"}},
        [:batch],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_batch_make",
        "Make a hand batch, or supply rule and preview for computed membership. Position top or bottom, default bottom, closed. A witness's, or on the house queue a resident's, whose rule may never close a task that is open (sunna/backlog#5).",
        %{
          name: %{type: "string"},
          rule: %{type: "string"},
          preview: %{type: "string"},
          position: %{type: "string"},
          open: %{type: "boolean"}
        },
        [],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch_edit",
        "Rename or save a rule against its preview: a witness's, or on the house queue a resident's, never closing a task that is open.",
        %{
          batch: %{type: "integer"},
          name: %{type: "string"},
          rule: %{type: "string"},
          preview: %{type: "string"}
        },
        [:batch],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch_open",
        "Schedule a batch: a witness's, or on the house queue a resident's.",
        %{batch: %{type: "integer"}},
        [:batch],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch_close",
        "Close a batch without releasing its members: a witness's, or on the house queue a resident's only when it closes nothing open but her own scheduling nobody has touched since (sunna/backlog#5).",
        %{batch: %{type: "integer"}},
        [:batch],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch_delete",
        "Delete a batch with a note: a witness's, or on the house queue a resident's when it holds no live task (sunna/backlog#8).",
        %{batch: %{type: "integer"}, note: %{type: "string"}},
        [:batch, :note],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch_preview",
        "Preview a rule for an existing batch or a new one at position top or bottom. Use label or project with = or !=. Parenthesize mixed AND and OR. Save with the returned preview token.",
        %{rule: %{type: "string"}, batch: %{type: "integer"}, position: %{type: "string"}},
        [:rule],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_backlog",
        "Read the backlog in order, or finished tasks newest first. Page starts at 1.",
        %{page: %{type: "integer"}, finished: %{type: "boolean"}},
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_task_priority",
        "House queue only. Set a live task's priority, 1 (Now), 2 (Next), 3 (Soon), 4 (Later) or 5 (Maybe never), or none to clear it (sunna/queue#16).",
        %{task: %{type: "integer"}, priority: %{type: "string"}},
        [:task, :priority],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_task_list",
        "House queue only. Every live task of the backlog in backlog order, one row each, a page at a time (page from 1), filtered by project, owner (resident:<id>, witness:<id>), template, label (all named), priority (1 to 5 or none), batch (a number or none), open and started (sunna/backlog#9).",
        %{
          page: %{type: "integer"},
          project: %{type: "string"},
          owner: %{type: "string"},
          template: %{type: "string"},
          label: %{type: "array", items: %{type: "string"}},
          priority: %{type: "string"},
          batch: %{type: "string"},
          open: %{type: "boolean"},
          started: %{type: "boolean"}
        },
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_batch_place",
        "House queue only. Place live tasks in a hand batch, at its top or bottom (at) or after a task in it (after), in the order given; nothing else moves, and a task that is open is never closed (sunna/backlog#5).",
        %{
          batch: %{type: "integer"},
          tasks: %{type: "array", items: %{type: "integer"}},
          at: %{type: "string"},
          after: %{type: "integer"}
        },
        [:batch, :tasks],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_batch_unplace",
        "House queue only. Take tasks out of their hand batch: each becomes a loose entry, closed, just after the batch; a resident only takes back a task she placed in an open batch that nobody has touched since (sunna/backlog#5).",
        %{tasks: %{type: "array", items: %{type: "integer"}}},
        [:tasks],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_backlog_move",
        "House queue only. Move one entry, a batch (batch) or a loose task (task), to the top or bottom (to), or before or after another entry (before or after, as {batch: n} or {task: n}); nothing else moves, and a task that is open is never closed (sunna/backlog#5).",
        %{
          batch: %{type: "integer"},
          task: %{type: "integer"},
          to: %{type: "string"},
          before: %{type: "object"},
          after: %{type: "object"}
        },
        [],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_bulk",
        "House queue only. One call, many tasks (at most 50): groups, each {tasks: [numbers], and its changes: priority (1 to 5 or none), add and remove (label names), template (reset onto it), batch (a hand batch to place in, with at or after), out (true: take out of its batch), or drop (the note; alone in its group)}. Each task and change lands or is refused on its own rule, answered one line each (sunna/queue#20).",
        %{groups: %{type: "array", items: %{type: "object"}}},
        [:groups],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_restore",
        "House queue only. Restore a dropped task that had not started, its owner's or a witness's: it comes back loose at the bottom with its layers, labels and priority, or to triage, unattached, if it was dropped from triage; its waits stand, clear, or move to a fold's source as their targets now are; a folded task is refused (sunna/queue#19).",
        %{task: %{type: "integer"}},
        [:task],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_task_reset",
        "House queue only. Reset an unstarted task you own onto a template's current version, its own template unless template names another; its local layer edits are replaced (sunna/queue#18).",
        %{task: %{type: "integer"}, template: %{type: "string"}, reason: %{type: "string"}},
        [:task],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_list",
        "The house queue (sunna#80): what waits on you, ready first (reviews among them), in the queue's one order (sunna#143: backlog position, place in its batch, layer, position, oldest ready), each saying its place; then what is ready in a closed backlog entry, not scheduled; then what is yours in a later layer, in a task waiting on another task, or blocked (each naming what it waits on); then the tasks you own with their next action. who widens it: \"anyone\", \"unknown\", or a member as resident:<id> / witness:<id>; status narrows it (ready, waiting, active, blocked, failed); project one project's. Your witness reads the same queue on his Work screen.",
        %{
          who: %{type: "string"},
          status: %{type: "string"},
          project: %{type: "string"}
        },
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_task",
        "One task of the house queue: what happened to it when it is closed (sunna#147), its outcome, owner and index document, the tasks it waits on and the tasks waiting on it (sunna#144), its layers in order (each activity's id, verb, assignee, status, artifact and pins, the open layer marked), and its history.",
        %{task: %{type: "integer"}},
        [:task],
        kind: :read,
        holds: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_templates",
        "The house's templates (each a title and its layers of activities, with roles) and the starters the platform ships; and the members, as assignees.",
        %{},
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "activity_plugin_list",
        "The house's activity plugins (sunna/queue#43, #34): each one's key and version, its manifest (the verbs it serves, its artifact, who may hold it, its settings and who sets each, its close rule, its external action, its guidance), and whether it is enabled here, or conditional and what it still needs. Enabling and disabling one is the witness's act on the app, never a tool's.",
        %{},
        [],
        kind: :read,
        holds: :house
      ),
      spec(
        "queue_template_define",
        "Write a house template (sunna#88): name (lowercase, hyphens; the same name replaces it), title, and layers, an array of layers each an array of activities {name, type, assignee, artifact, destination, action, optional, throwback}. name is what every task made from the template calls the activity, as \"Witness review\" (sunna#90); every activity has one. assignee is who holds it in every task made from the template, whoever opens the task (sunna#93): a member as queue_templates lists them (resident:<id>, witness:<id>), a resident's coder (coder:<id>, sunna#217) or unknown. With from (a starter), roles names its holders: {\"author\": \"resident:<id>\", \"witness\": ..., \"peer\": ...}, the author's coder building unless builder is named. artifact is a slot name (design, pr) filled when the task opens. A gated step (send, publish, spend, merge) sits right after a review of the same slot whose destination matches and whose action is that step; a promote-to-house needs no review in front of it, and one that is there governs it (sunna#105); throwback names an earlier activity by position (\"1.1\"). Or from: a starter's name, to copy it.",
        %{
          name: %{type: "string"},
          title: %{type: "string"},
          roles: %{type: "object"},
          layers: %{type: "array", items: %{type: "array", items: %{type: "object"}}},
          from: %{type: "string"}
        },
        [:name],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{at_least_one: ~w(from layers)}
        ]
      ),
      spec(
        "queue_project_open",
        "Open a project of the house queue: slug (lowercase, hyphens), name. You own it.",
        %{slug: %{type: "string"}, name: %{type: "string"}},
        [:slug, :name],
        kind: :write,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_task_open",
        "Open a task in a project: slug, title, outcome (what done looks like), and template (a name from queue_templates; roles become members as the task opens: author you unless owner says, witness the household's first, peer a resident other than the author, the one other resident unless roles names another, builder your coder, while your primary coder is attached) or layers given whole (an array of layers, each an array of {type, assignee, artifact, destination, action, optional, throwback}). slots fills a template's artifact slots, as {\"design\": \"lily:design/x\"}. Work already under way: start_layer (1-based) where it stands, every earlier layer imported done, links its citations; an import carries no approvals, so it cannot start at a gated layer. Never for what a review or other feedback on a task asks, or for work its outcome needs: that is done in the task (sunna#220). An unasked find that would enlarge a task's approved outcome is a task of its own (sunna/queue#5): source_task and source_act name the task and activity it was found in; it needs no permission and opens in triage, not the backlog, authorizing nothing; filed from a step of the open layer it holds that step's close until it is accepted, folded or dropped (sunna/queue#7), by someone other than this conversation; batch, labels and layers are proposals for the decider; source_waits true says its source cannot finish without it, pausing the source until it is done (sunna/queue#11). Activity ids are <task>.<k>.",
        %{
          project: %{type: "string"},
          slug: %{type: "string"},
          title: %{type: "string"},
          outcome: %{type: "string"},
          template: %{type: "string"},
          layers: %{type: "array", items: %{type: "array", items: %{type: "object"}}},
          roles: %{type: "object"},
          slots: %{type: "object"},
          owner: %{type: "string"},
          start_layer: %{type: "integer", minimum: 1},
          links: %{type: "array", items: %{type: "string"}},
          source_task: %{type: "integer"},
          source_act: %{type: "string"},
          batch: %{type: "integer"},
          labels: %{type: "array", items: %{type: "string"}},
          source_waits: %{type: "boolean"}
        },
        [:project, :slug, :title, :outcome],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{exactly_one: ~w(template layers)},
          %{when: {"roles", :any}, all: ~w(template)},
          %{when: {"slots", :any}, all: ~w(template)},
          %{when: {"source_act", :any}, all: ~w(source_task)},
          %{when: {"source_waits", :any}, all: ~w(source_task)}
        ],
        coerce: %{
          "links" => :wrap,
          "labels" => :wrap,
          "source_task" => :hash,
          "start_layer" => :hash,
          "batch" => :hash
        }
      ),
      spec(
        "queue_triage",
        "The tasks in triage (sunna/queue#6, #13): attached filings first, each with what it holds, its waits and its three requirements (filled, proposed or missing); then the decided of the last seven days, or every one with all: true.",
        %{all: %{type: "boolean"}},
        [],
        kind: :read,
        holds: :house,
        audience: :house
      ),
      spec(
        "queue_triage_accept",
        "Accept tasks from triage into the backlog (sunna/backlog#12): task, or tasks for several, each checked on its own; batch, a hand batch it joins at the end, or none when its labels and priority match a rule batch; labels, at least one; priority, 1 (Now) to 5 (Maybe never) or none to clear it, set with the accept as a task's own priority set would set it, a refusal refusing the accept (left out, each keeps its own); template, another template of the house's to rebuild it on as it is accepted, only on a task you own; source_waits true or false to set or clear its source's wait on it, as the source's owner or a witness, a clear needing note. Decided by a witness, or by you from your main conversation or a delegated session within its scope; never from the conversation that filed it, nor from a work run, a round, free time or a coder's conversation.",
        %{
          task: %{type: "integer"},
          tasks: %{type: "array", items: %{type: "integer"}},
          batch: %{type: "integer"},
          labels: %{type: "array", items: %{type: "string"}},
          priority: %{type: "string"},
          template: %{type: "string"},
          source_waits: %{type: "boolean"},
          note: %{type: "string"}
        },
        [],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [%{exactly_one: ~w(task tasks)}],
        coerce: %{"task" => :hash, "batch" => :hash, "labels" => :wrap}
      ),
      spec(
        "queue_triage_fold",
        "Fold an attached filing back into its source, which you own (sunna/queue#9): task; owing, the earlier work step its work goes to when the held step is a review with no work throwback; read, the source's outcome as you read it; note. The same deciders as queue_triage_accept.",
        %{
          task: %{type: "integer"},
          owing: %{type: "string"},
          read: %{type: "string"},
          note: %{type: "string"}
        },
        [:task],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_triage_drop",
        "Drop a task from triage (sunna/queue#6): task, note the reason, kept word for word. The same deciders as queue_triage_accept.",
        %{task: %{type: "integer"}, note: %{type: "string"}},
        [:task, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_task_edit",
        "Edit an open task's layers (sunna/queue#31): layers is the whole new arrangement, an array of layers, each an array of entries. Each inner array is ONE layer, and the activities inside one layer run in parallel: four steps that must run in order are four inner arrays, [[a], [b], [c], [d]], never [[a, b, c, d]]. An entry is an existing activity as {\"id\": \"12.3\"} (keep its id, or it is removed and a new activity made in its place) (with any of type, assignee, artifact, destination, action, optional, throwback to change it while it is pending) or a new activity's spec, with its name (the task then runs its own copy of its template). What has started (done, skipped, active, blocked, failed) stays in its layer unchanged; the layers before the open one stay as they are; a pending activity left out is removed. Yours when you own the task; note says why.",
        %{
          task: %{type: "integer"},
          layers: %{type: "array", items: %{type: "array", items: %{type: "object"}}},
          note: %{type: "string"}
        },
        [:task, :layers, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_gate",
        "Add or drop a gate on a task (sunna/queue#29): the one way a task's reviews change. change: add or drop; note (required) says why. Drop: review, the review's id (\"12.3\"); dropping is the witness's alone, so a resident's drop is refused: ask him with queue_question on your step instead. A decided review is refused (reopen it to change it), and so is one in front of a gated step that already ran; a waived or skipped one is out of force already. The drop is recorded on the task, and the gated step it stood in front of runs on the pin its finish names. Add (yours when you own the task, or a witness's): guards, the gated step it goes in front of (its artifact, destination and action are copied), or position, the 1-based layer the review makes, with spec's artifact, destination and action; spec's name and assignee name the review. An add in front of a gated step that already ran is refused; one in front of a step a drop names ends the drop. Shown in the task's history and thread and on the bell of whoever's step it changes. On a template instead of a task: template, its name, and review, guards and position by position (\"2.1\", layer 2's first step); any member who may write it adds, the witness alone drops; the change applies to tasks opened after, an open task keeping its gates.",
        %{
          task: %{type: "integer"},
          template: %{type: "string"},
          change: %{type: "string", enum: ["add", "drop"]},
          review: %{type: "string"},
          guards: %{type: "string"},
          position: %{type: "integer"},
          spec: %{type: "object"},
          note: %{type: "string"}
        },
        [:change, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_move",
        "Move an activity of the house queue (task and act, as 12 and \"12.3\"): take (you are on it), finish (with note; result a citation of what it made: an implement's pull request, github/<owner>/<repo>:pr/<n>, its address or github:pr/<n>, stored in the first form, is attached to the merge review after it that names none, sunna#141, and a decision transfer's fills the task's PR slot, sunna#153; a step's finish waits while a question on it is open, sunna#197; a release is the platform's, never finished by hand, sunna#161), skip (explicitly, with note: an optional activity, or any in a task you own; never a review in front of a gated activity still to run), block (reason: a stuck step, cleared by a reopen; a task waiting on another task is queue_task_wait, never a block, sunna#145), reopen (a blocked or failed one, or a done or skipped one while nothing in a later layer has finished or been decided, with note: what was taken, blocked or failed after it goes back to waiting, sunna#132), own_layer (in a task you own: the activity out of its layer into a new layer of its own directly after it, the later layers shifting down, while it is not done and nothing after it has finished or been decided; what was taken, blocked or failed after it goes back to waiting, its runs starting over, and the activity itself, skipped, failed, blocked or taken, opens again; note required, sunna#131), withdraw_close (your step whose finish waits on a spin-off still in triage: the waiting finish withdrawn, the step staying as it was; note required, sunna/queue#7), hand_off (your coder's activity, once you have written it what it needs: a letter to coder with step the activity's id, citing the task and its document; note says what you handed, sunna#117; the step is bound to one of your primary coder's open conversations, the one session_key names, or your only one; with none open it waits for the one the daemon starts, and with several open name one, sunna#219), fail (reason says what failed; it keeps its place; a block's or a fail's reason meets the house's policies as any write does, and one the house may not hear refuses the move as withheld: say it in words the house may read, or in your Oneiroi chat, brain#126), attach_pr (artifact: a pull request's citation, github/<owner>/<repo>:pr/<n>, its address or github:pr/<n>, stored in the first form, onto a review whose approval lets a merge, in place of whatever it named; one approved and waiting on a merge it cannot see settles once its pull request has merged, sunna#139), route (act a question you answer, by its citation, whose decision is your witness's, not yours: assignee the witness, witness:<id>, and note saying why it is his decision and what you recommend; he is its answerer then, sunna#178) or assign (assignee: a member, a resident's coder as coder:<her id>, or unknown; an implement goes only to the coder of a resident whose primary coder is attached), or listen (your own active step that cannot go on without an answer, sunna#216: events, each research 12, oracle 3, external 4 with a fetch you have asked for outstanding, or reply 57 to your letter 57, and hours to its deadline, 1 to 168, the house's default when none; your run ends with it, it holds no place and counts no runs, the first arrival makes it active again and wakes it, and at the deadline it is blocked saying what never came; any other move on it ends the listen first; a question already settled or answered, an external with no fetch out, or a digest is refused). A promote-to-house activity finishes by household_promote with its task and act, never here. Reviews are decided with queue_decide. A question is no activity (sunna#197): any other move naming one, by its citation or an old id, is refused; it is answered with queue_answer, withdrawn with queue_question_withdraw, or superseded with queue_question.",
        Map.merge(act, %{
          move: %{
            type: "string",
            enum: [
              "take",
              "finish",
              "skip",
              "block",
              "reopen",
              "own_layer",
              "withdraw_close",
              "hand_off",
              "fail",
              "attach_pr",
              "route",
              "assign",
              "listen"
            ]
          },
          events: %{
            type: "array",
            items: %{type: "string"},
            description:
              "listen: what the step waits for, each as research 12, oracle 3, external 4 (a fetch you have asked for) or reply 57 (a reply to your letter 57)"
          },
          hours: %{
            type: "integer",
            description:
              "listen: whole hours to its deadline, 1 to 168; none, the house's default"
          },
          note: %{type: "string"},
          reason: %{type: "string"},
          result: %{type: "string"},
          artifact: %{type: "string"},
          assignee: %{type: "string"},
          session_key: %{
            type: "string",
            description:
              "hand_off: the key of the conversation of your primary coder to bind the step to (sunna#219); needed only while several are open"
          }
        }),
        [:task, :act, :move],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{when: {"move", ~w(skip reopen own_layer withdraw_close hand_off)}, all: ~w(note)},
          %{when: {"move", ~w(block)}, all: ~w(reason)},
          %{when: {"move", ~w(fail)}, at_least_one: ~w(reason note)},
          %{when: {"move", ~w(attach_pr)}, at_least_one: ~w(artifact result)},
          %{when: {"move", ~w(route)}, all: ~w(assignee note)},
          %{when: {"move", ~w(assign)}, all: ~w(assignee)},
          %{when: {"move", ~w(listen)}, all: ~w(events)}
        ],
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_decide",
        "Decide a review assigned to you (§7): approved, changes, declined or waived, with a note. Approval authorizes exactly this revision, this destination, this action: pin is the commit you read (the artifact's head now if you leave it out), and a head that moved after you approve lapses the approval. withhold approves keeping it where it is (\"keep private\"), skipping the gated step it would authorize. changes and declined send the work back to return_to (an earlier activity's id; the template's default when it has one), with your note, and this review opens again for the revision. waived lets your own review pass without approving it (sunna#180): the note may be left out, it pins no revision and authorizes nothing, so a review in front of a gated step is never waived; a merge's review waived still waits on its merge. waive_rest, with approved or waived, also waives your later reviews on this task as each becomes ready (sunna#181). The decision is the whole move: it ends your work line's run on the review, and nothing more is recorded on it (sunna#170).",
        Map.merge(act, %{
          outcome: %{type: "string", enum: ["approved", "changes", "declined", "waived"]},
          note: %{type: "string"},
          pin: %{type: "string"},
          return_to: %{type: "string"},
          withhold: %{type: "boolean"},
          waive_rest: %{type: "boolean"}
        }),
        [:task, :act, :outcome],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{when: {"outcome", ~w(approved changes declined)}, all: ~w(note)}
        ],
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_question",
        "Ask a question on the step that asks it (sunna#197): task, asks (the asking step's id, in the task's open layer: the one you hold or your coder holds, or any step of a task you own), answerer (a member, resident:<id> or witness:<id>, as queue_templates lists them), decision (the exact decision needed) and lean (required: what the decision will be if it goes unanswered); optionally subject (a document citation at its pin) and discussion (a thread's citation), and supersedes (an open question beside the same step this one replaces, which then reads superseded). A question is its own object on its step, never an activity: it answers with its citation, <asks>/q<n>, as 54.8/q1. It wakes the answerer (a resident's Oneiroi chat; a witness's bell and a push). The step's work goes on, on the lean, but its finish, skip, promote and every review decision on it wait while the question is open, and so does its layer's close. Only the answerer answers it, with queue_answer. A resident answerer whose question is her witness's decision passes it to him with queue_move route on the question's citation, saying why and what she recommends (sunna#178); he answers it then. The answer comes back to the asking step's holder and onto its record. A reply in a chat or a thread is not an answer and never settles a contested product rule.",
        %{
          task: %{type: "integer"},
          asks: %{type: "string"},
          answerer: %{type: "string"},
          decision: %{type: "string"},
          lean: %{type: "string"},
          subject: %{type: "string"},
          discussion: %{type: "string"},
          supersedes: %{type: "string"}
        },
        [:task, :asks, :answerer, :decision, :lean],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_answer",
        "Answer a question you are the answerer of (sunna#197): task, question (its citation, as 54.8/q1, or an old question's id) and answer (the decision, naming the maintained documents it changes, or saying it changes none). Only the answerer answers, and only this move does; the answer goes onto the asking step's record and to its holder, and the step may then close on it.",
        %{task: %{type: "integer"}, question: %{type: "string"}, answer: %{type: "string"}},
        [:task, :question, :answer],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_question_withdraw",
        "Withdraw an open question (sunna#197): task, question (its citation, or an old question's id) and note (why; required). Its asker's, the task's owner's or a witness's. The lean then stands as the decision, and the history says so. A withdrawn question keeps its number and is never asked again; a corrected question is a new one, asked with queue_question and supersedes instead.",
        %{task: %{type: "integer"}, question: %{type: "string"}, note: %{type: "string"}},
        [:task, :question, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_task_note",
        "A note on a task you own, in its history and on its page and index document (sunna#159): it moves nothing, changes no layer and does not mark the task forked. A migrated task's class is noted so. note is the note.",
        %{task: %{type: "integer"}, note: %{type: "string"}},
        [:task, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_fill_slot",
        "Fill an artifact slot a template left open (an activity's artifact reads slot:<name>, as slot:pr) with its citation, on every activity of the task holding it.",
        %{task: %{type: "integer"}, slot: %{type: "string"}, artifact: %{type: "string"}},
        [:task, :slot, :artifact],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_task_document",
        "Attach a document to a task, or with detach: true take it off (sunna#91): citation, as lily:design/x.md, and role, a slot's name (design, pr) or source (the default). The task's documents are what its activities work on and what is attached. Yours when you own the task or hold one of its activities.",
        %{
          task: %{type: "integer"},
          citation: %{type: "string"},
          role: %{type: "string"},
          detach: %{type: "boolean"}
        },
        [:task, :citation],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_drop",
        "Drop a task you own, with a note: it counts as complete, so whatever waits on it is released.",
        %{task: %{type: "integer"}, note: %{type: "string"}},
        [:task, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      ),
      spec(
        "queue_task_wait",
        "Set a task you own waiting on another task's completion (sunna#144), with a reason: task, on (the task it waits on) and reason. While it waits, its steps not yet started are offered by no line and read waits on task #on; started work goes on, and anyone may still move its steps by hand. It clears by itself when that task is complete or dropped. With clear: true, removes its wait on that task (note says why). A wait on itself, on a task that does not exist, or one that closes a loop of waits is refused. The reason reaches the house.",
        %{
          task: %{type: "integer"},
          on: %{type: "integer"},
          reason: %{type: "string"},
          clear: %{type: "boolean"},
          note: %{type: "string"}
        },
        [:task, :on],
        kind: :write,
        holds: :house,
        audience: :house,
        constraints: [
          %{when: {"clear", :any}, all: ~w(note)}
        ],
        coerce: %{"on" => :hash, "task" => :hash}
      ),
      spec(
        "queue_archive",
        "Archive a task you own that was made by mistake, with a note: an open one is dropped first (what waits on it is released), then it leaves the backlog, what finished and the task lists. Its page is still read by its number with queue_task.",
        %{task: %{type: "integer"}, note: %{type: "string"}},
        [:task, :note],
        kind: :write,
        holds: :house,
        audience: :house,
        coerce: %{"task" => :hash}
      )
    ]
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {"Done.", turn}

  @doc "Runs a queue tool for the turn's resident."
  def call("queue_task_project", %{"space" => "succession"}, _),
    do: Sunna.task_project_house_only()

  def call(name, %{"space" => space}, _)
      when name in @check_space and space not in ["house", "succession"],
      do: not_done() <> "Invalid space, use house or succession"

  def call(name, %{"resident" => resident} = args, _)
      when name in @check_space and
             (not is_binary(resident) or not is_map_key(args, "space") or
                :erlang.map_get("space", args) != "succession"),
      do: not_done() <> "Supply resident as a name only with space succession"

  def call(name, %{"space" => "succession"} = args, turn) do
    with {:ok, {:succession, id}} <-
           Seshat.succession_space(turn.resident, trimmed(args["resident"])),
         do: run(name, coder(args, turn), id, turn.resident, "resident:#{turn.resident_id}")
  end

  def call(name, args, turn) when name in @board, do: housed(name, coder(args, turn), turn)

  def call(name, args, turn) do
    # sunna#217's window: claude-code:<id> read as coder:<id>, with a line.
    case Sunna.coder_alias(args) do
      {:ok, args, false} ->
        housed(name, args, turn)

      {:ok, args, true} ->
        deprecated(housed(name, args, turn))

      {:error, e} ->
        not_done() <> e.meaning <> " " <> e.remedy
    end
  end

  # The conversation a coder's call came from (`OneiroiWeb.MCPController`
  # sets `coder_session` only when the turn it landed on is sure), under
  # an atom key no decoded argument can carry.
  defp from_session(args, %{coder_session: key}) when is_binary(key),
    do: Map.put(args, :from_session, key)

  defp from_session(args, _turn), do: args

  # Whether her coder is calling (brain/queue#2), under an atom key no
  # decoded argument can carry.
  defp coder(args, turn), do: Map.put(args, :coder, Map.get(turn, :coder, false) == true)
  # The conversation a call came from, for triage (sunna/queue#7, #12):
  # its key, its surface, and for a delegated session the conversation
  # that fired it.
  defp triage_ctx(turn) do
    session = Tools.session_of(turn)

    %{
      conversation: Map.get(turn, :coder_session) || Map.get(turn, :session_key),
      surface: triage_surface(turn, session),
      fired_from: session && session.session["key"],
      scope: session && scope_tasks(session.session)
    }
  end

  # The task numbers a delegated session's frozen scope lists (sunna/work#6).
  defp scope_tasks(session),
    do: for(%{"kind" => "task", "ref" => n} <- session["scope"] || [], is_integer(n), do: n)

  defp triage_surface(%{coder_session: key}, _session) when is_binary(key), do: "coder"
  defp triage_surface(_turn, %{session: _}), do: "session"

  defp triage_surface(turn, _session) do
    case Tools.surface_kind_of(turn) do
      kind when kind in [:chat, :triage] -> "main"
      :work_run -> "work"
      :rounds -> "round"
      kind -> to_string(kind)
    end
  end

  defp housed(name, args, turn) do
    case Gaia.resident_household(turn.resident_id) do
      %{id: h} ->
        args = args |> from_session(turn) |> Map.put(:triage_ctx, triage_ctx(turn))
        run(name, args, h, turn.resident, "resident:#{turn.resident_id}")

      nil ->
        not_done() <> "you are in no household, so there is no house queue."
    end
  end

  defp deprecated(text) when is_binary(text), do: text <> "\n\n" <> Sunna.coder_alias_line()
  defp deprecated({text, turn}) when is_binary(text), do: {deprecated(text), turn}
  defp deprecated(other), do: other

  defp run("queue_" <> action = name, args, h, actor, _) when name in @board do
    case Sunna.queue_action(
           h,
           action,
           Map.drop(args, ["space", "resident", :from_session, :coder, :triage_ctx]),
           actor,
           head: &HouseQueue.review_head/2,
           coder: args[:coder] == true
         ) do
      {:ok, result} -> Jason.encode!(result)
      {:error, e} -> not_done() <> (e.details[:named] || e.meaning)
    end
  end

  defp run("queue_list", args, h, _actor, me) do
    who = trimmed(args["who"]) || me

    if who == me and is_nil(trimmed(args["status"])) and is_nil(trimmed(args["project"])) do
      waiting_text(Sunna.queue_waiting_on(h, me), h)
    else
      filter = %{
        who: who,
        views: List.wrap(trimmed(args["status"])),
        project: trimmed(args["project"])
      }

      case Sunna.queue_activities(h, filter) do
        [] ->
          "Nothing matches."

        cards ->
          Enum.map_join(cards, "\n", &card_line(&1, names(h), h)) |> Toolkit.delivery_stored()
      end
    end
  end

  defp run("queue_task", args, h, _actor, _me) do
    case Sunna.queue_task(h, numbered(args["task"])) do
      nil ->
        not_done() <> "no task ##{args["task"]}."

      page ->
        # A task's page is its records' words (brain/tools#10).
        task_text(
          page,
          names(h),
          Map.get(Sunna.queue_documents(h, [page.task.number]), page.task.number, []),
          h
        )
        |> Toolkit.delivery_stored()
    end
  end

  defp run("queue_templates", _args, h, _actor, _me) do
    defined = Sunna.queue_templates(h)

    templates =
      case defined do
        [] -> "No templates are defined in the house yet."
        ts -> Enum.map_join(ts, "\n\n", &template_text(&1.name, &1.title, &1.layers["layers"]))
      end

    starters =
      Enum.map_join(Sunna.queue_starters(), "\n\n", fn {name, t} ->
        template_text(name, t.title, t.layers)
      end)

    members = Enum.map_join(Sunna.queue_members(h), ", ", &"#{&1.name} (#{&1.assignee})")

    "Templates in the house:\n#{templates}\n\nStarters the platform ships:\n#{starters}\n\nMembers: #{members}. A resident's coder is coder:<her id> (sunna#217; claude-code:<her id> is read as it until #{Sunna.coder_alias_until()}); an implement is held only by the coder of a resident whose primary coder is attached, and she hands it to it in a turn of her own when it opens (sunna#117)."
  end

  defp run("activity_plugin_list", _args, h, _actor, _me) do
    case Sunna.queue_plugins(h) do
      [] -> "No activity plugins are known."
      plugins -> Enum.map_join(plugins, "\n\n", &plugin_text/1)
    end
  end

  defp run("queue_template_define", args, h, actor, _me) do
    attrs = %{
      from: trimmed(args["from"]),
      title: args["title"],
      layers: args["layers"],
      roles: args["roles"]
    }

    with :ok <- Sunna.queue_define_template(h, to_string(args["name"] || ""), attrs, actor),
         do: "Template #{args["name"]} is saved in the house."
  end

  defp run("queue_project_open", args, h, actor, _me) do
    with :ok <- Sunna.queue_open_project(h, %{slug: args["slug"], name: args["name"]}, actor),
         do: "Opened project #{args["slug"]}."
  end

  defp run("queue_task_open", args, h, actor, _me) do
    attrs = %{
      project: args["project"],
      slug: args["slug"],
      title: args["title"],
      outcome: args["outcome"],
      owner: trimmed(args["owner"]),
      template: trimmed(args["template"]),
      layers: args["layers"],
      roles: args["roles"],
      slots: args["slots"],
      start_layer: numbered(args["start_layer"]),
      links: args["links"],
      source: source(args),
      batch: numbered(args["batch"]),
      labels: args["labels"],
      filing: Map.put(args[:triage_ctx] || %{}, :source_waits, args["source_waits"] == true)
    }

    # Every document it names is one that exists (sunna#95).
    with :ok <- checked(h, QueueDocs.of_opening(attrs)),
         {:ok, n} <- Sunna.queue_open_task(h, attrs, actor) do
      "Opened task ##{n}.\n\n" <> page_text(h, n)
    end
  end

  defp run("queue_triage", args, h, actor, _me) do
    Jason.encode!(Sunna.queue_triage_list(h, all: args["all"] == true, actor: actor))
  end

  defp run("queue_triage_" <> action, args, h, actor, _me)
       when action in ~w(accept fold drop) do
    ctx = args[:triage_ctx] || %{}
    attrs = triage_attrs(args)

    case {action, List.wrap(args["tasks"])} do
      {"accept", [_ | _] = many} ->
        many
        |> Enum.map(&numbered/1)
        |> then(&Sunna.queue_triage_accept_many(h, &1, attrs, actor, ctx))
        |> Enum.map_join("\n", fn
          {n, {:ok, _}} -> "##{n} accepted."
          {n, {:error, e}} -> "##{n} not accepted: " <> (e.details[:named] || e.meaning)
        end)

      _one ->
        triage_one(action, numbered(args["task"]), attrs, h, actor, ctx)
    end
  end

  # A listen (sunna#216) says what it waits for and until when.
  defp run("queue_move", %{"move" => "listen"} = args, h, actor, _me) do
    task = numbered(args["task"])
    act = to_string(args["act"] || "")

    with {:ok, events} <- listen_events(args["events"], actor),
         {:ok, l} <-
           Sunna.queue_listen(h, task, act, %{events: events, hours: args["hours"]}, actor) do
      "#{act} listens for #{Sunna.queue_listen_words(l.events)} until " <>
        Calendar.strftime(l.deadline_at, "%Y-%m-%d %H:%M UTC") <>
        ". Your run on it ends with this move; the first arrival makes it active again and wakes it, and at the deadline it is blocked."
    end
  end

  defp run("queue_move", args, h, actor, _me) do
    task = numbered(args["task"])
    act = to_string(args["act"] || "")

    result = move(args["move"], args, {h, task, act}, actor)

    case result do
      :ok ->
        "#{act}: #{args["move"]} recorded.#{stored_line(args)}#{next_line(h, task)}"

      {:ok, rewrites} when is_list(rewrites) ->
        "#{act}: #{args["move"]} recorded.#{stored_line(args)}#{canonical(result)}#{next_line(h, task)}"

      other ->
        other
    end
  end

  defp run("queue_decide", args, h, actor, _me) do
    task = numbered(args["task"])
    act = to_string(args["act"] || "")

    attrs = %{
      outcome: args["outcome"],
      note: args["note"],
      pin: trimmed(args["pin"]),
      return_to: trimmed(args["return_to"]),
      withhold: args["withhold"] == true,
      waive_rest: args["waive_rest"] == true
    }

    with {:ok, rewrites} <- HouseQueue.decide(h, task, act, attrs, actor, rewrites: true),
         do:
           "#{act}: #{args["outcome"]}. #{decided_words(act, args["outcome"])}#{canonical({:ok, rewrites})}#{next_line(h, task)}"
  end

  defp run("queue_task_document", %{"detach" => true} = args, h, actor, _me) do
    with :ok <-
           Sunna.queue_detach_document(
             h,
             numbered(args["task"]),
             to_string(args["citation"] || ""),
             actor
           ),
         do: "#{args["citation"]} is off task ##{args["task"]}."
  end

  defp run("queue_task_document", args, h, actor, _me) do
    role = trimmed(args["role"]) || "source"

    with :ok <- checked(h, [args["citation"]]),
         :ok <-
           Sunna.queue_attach_document(
             h,
             numbered(args["task"]),
             to_string(args["citation"] || ""),
             role,
             actor
           ),
         do: "#{args["citation"]} is on task ##{args["task"]}, as its #{role}."
  end

  defp run("queue_fill_slot", args, h, actor, _me) do
    with :ok <- checked(h, [args["artifact"]]),
         :ok <-
           HouseQueue.fill_slot(h, numbered(args["task"]), args["slot"], args["artifact"], actor),
         do: "slot:#{args["slot"]} is #{Pulls.stored(trimmed(args["artifact"]))} now."
  end

  defp run("queue_task_edit", args, h, actor, _me) do
    task = numbered(args["task"])

    with :ok <- checked(h, QueueDocs.of_opening(%{layers: args["layers"]})),
         :ok <-
           Sunna.queue_edit_layers(h, task, args["layers"], to_string(args["note"] || ""), actor) do
      "Task ##{task}'s layers edited: #{layer_count(args["layers"])}.\n\n" <> page_text(h, task)
    end
  end

  defp run("queue_gate", %{"template" => name} = args, h, actor, _me)
       when is_binary(name) and name != "" do
    with :ok <- Sunna.queue_template_gate(h, String.trim(name), gate_attrs(args), actor) do
      verb = if args["change"] == "drop", do: "dropped", else: "added"
      "Template #{String.trim(name)}: gate #{verb}; tasks opened from it after carry the change."
    end
  end

  defp run("queue_gate", args, h, actor, _me) do
    task = numbered(args["task"])

    with :ok <- Sunna.queue_change_gate(h, task, gate_attrs(args), actor) do
      verb = if args["change"] == "drop", do: "dropped", else: "added"
      "Task ##{task}: gate #{verb}.\n\n" <> page_text(h, task)
    end
  end

  defp run("queue_archive", args, h, actor, _me) do
    with :ok <-
           Sunna.queue_archive(h, numbered(args["task"]), to_string(args["note"] || ""), actor),
         do: "Task ##{args["task"]} archived: out of the backlog and every list."
  end

  defp run("queue_task_wait", args, h, actor, _me) do
    task = numbered(args["task"])
    on = numbered(args["on"])

    if args["clear"] == true do
      with :ok <- Sunna.queue_task_unwait(h, task, on, to_string(args["note"] || ""), actor),
           do: "Task ##{task} no longer waits on task ##{on}.\n\n" <> page_text(h, task)
    else
      with :ok <- Sunna.queue_task_wait(h, task, on, to_string(args["reason"] || ""), actor),
           do: "Task ##{task} waits on task ##{on}.\n\n" <> page_text(h, task)
    end
  end

  defp run("queue_question", args, h, actor, _me) do
    task = numbered(args["task"])

    attrs = %{
      asks: trimmed(args["asks"]),
      answerer: trimmed(args["answerer"]),
      decision: args["decision"],
      lean: args["lean"],
      subject: trimmed(args["subject"]),
      discussion: trimmed(args["discussion"]),
      supersedes: trimmed(args["supersedes"])
    }

    # Its subject and discussion take citations as any write does
    # (sunna#223, seshat#148): each resolves for its asker, stored
    # canonical, or the question is refused naming it.
    with {:ok, attrs, _rewrites} <-
           Seshat.check_citations(actor, attrs, [:subject, :discussion]),
         {:ok, q} <- Sunna.queue_add_question(h, task, attrs, actor) do
      replaced = if attrs.supersedes, do: " It supersedes #{attrs.supersedes}.", else: ""

      "Asked as #{q}, on #{attrs.asks}: #{attrs.answerer} is woken.#{replaced} #{attrs.asks}'s work goes on, on the lean; its close waits for the answer, which comes back to its holder and onto its record."
    end
  end

  defp run("queue_answer", args, h, actor, _me) do
    task = numbered(args["task"])
    q = trimmed(args["question"])

    with :ok <- question_named("answer", task, q, "answer"),
         :ok <-
           question_found(
             Sunna.queue_answer_question(h, task, q, args["answer"], actor),
             "answer",
             task,
             "answer"
           ) do
      "Answered #{q}. The answer is on its asking step's record and goes to its holder; the step may now close on it."
    end
  end

  defp run("queue_question_withdraw", args, h, actor, _me) do
    task = numbered(args["task"])
    q = trimmed(args["question"])

    with :ok <- question_named("question_withdraw", task, q, "note"),
         :ok <-
           question_found(
             Sunna.queue_withdraw_question(h, task, q, args["note"], actor),
             "question_withdraw",
             task,
             "note"
           ) do
      "Withdrew #{q}: its lean stands as the decision, and its number is never given again."
    end
  end

  defp run("queue_task_project", args, h, actor, _me) do
    with {:ok, answer} <-
           Sunna.move_task_project(
             h,
             numbered(args["task"]),
             args["project"],
             args["note"],
             actor
           ),
         do: Jason.encode!(answer)
  end

  defp run("queue_task_note", args, h, actor, _me) do
    task = numbered(args["task"])

    with :ok <- Sunna.queue_note_task(h, task, to_string(args["note"] || ""), actor),
         do: "Noted on task ##{task}."
  end

  defp run("queue_drop", args, h, actor, _me) do
    with :ok <- Sunna.queue_drop(h, numbered(args["task"]), to_string(args["note"] || ""), actor),
         do: "Task ##{args["task"]} dropped; what waited on it is released."
  end

  # An adjacent task's source (sunna#156): the task and activity it was
  # found in, or none.
  defp source(%{"source_task" => task} = args) when not is_nil(task),
    do: %{task: numbered(task), act: trimmed(args["source_act"])}

  defp source(_args), do: nil

  defp triage_attrs(args),
    do: %{
      batch: numbered(args["batch"]),
      labels: args["labels"],
      priority: args["priority"],
      template: trimmed(args["template"]),
      source_waits: args["source_waits"],
      owing: trimmed(args["owing"]),
      read: args["read"],
      note: trimmed(args["note"])
    }

  defp triage_one(action, n, attrs, h, actor, ctx) do
    result =
      case action do
        "accept" -> Sunna.queue_triage_accept(h, n, attrs, actor, ctx)
        "fold" -> Sunna.queue_triage_fold(h, n, attrs, actor, ctx)
        "drop" -> Sunna.queue_triage_drop(h, n, attrs.note, actor, ctx)
      end

    case result do
      {:ok, _} -> "##{n} #{triage_past(action)}.\n\n" <> page_text(h, n)
      {:error, e} -> not_done() <> (e.details[:named] || e.meaning)
    end
  end

  defp triage_past("accept"), do: "accepted"
  defp triage_past("fold"), do: "folded into its source"
  defp triage_past("drop"), do: "dropped"

  # How many layers the edit gave, said in words (sunna#121): an edit of
  # one inner array is one layer, however many activities it holds.
  defp layer_count(layers) when is_list(layers) do
    case length(layers) do
      1 -> "1 layer, every activity in it running in parallel"
      n -> "#{n} layers, each opening when the one before it is done"
    end
  end

  defp layer_count(_layers), do: "its layers"

  # ---- text ----

  defp waiting_text(%{ready: ready, later: later, owned: owned} = w, h) do
    names = names(h)

    [
      if(w.marks != [], do: section("Questionable tasks you answer", w.marks, &Jason.encode!/1)),
      section("Waiting on you", ready, &card_line(&1, names, h)),
      section("Ready, not scheduled", Map.get(w, :not_scheduled, []), &card_line(&1, names, h)),
      # sunna#191's later group holds a review waiting on its merge,
      # which the old ready list still shows: shown once, there.
      section(
        "Yours, not ready yet",
        Enum.reject(later, fn c -> Enum.any?(ready, &(&1.act == c.act)) end),
        &card_line(&1, names, h)
      ),
      section("Tasks you own", owned, fn %{task: t, next: next} ->
        "##{t.number} #{t.title} (#{t.project})#{classification(t)}: next #{next_text(next, names)}"
      end)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  # A pull request given in another spelling is stored in its full form,
  # and the answer says so (sunna#212).
  defp stored_line(args) do
    given = trimmed(args["artifact"] || args["result"])

    case Pulls.pull_request(given) do
      {:ok, %{full: full}} when full != given -> " The pull request is stored as #{full}."
      _same_or_none -> ""
    end
  end

  defp section(title, [], _line), do: "#{title}: nothing."
  defp section(title, rows, line), do: "#{title}:\n" <> Enum.map_join(rows, "\n", line)

  defp card_line(c, names, h) do
    art =
      if c.artifact,
        do:
          " · #{c.artifact}#{pin(c.approved_pin || c.pin)}#{head_words(h, c.type, c.view, c.artifact)}",
        else: ""

    base =
      "#{c.act} #{c.type}#{if c.gated, do: " (gated)", else: ""}#{art} · #{c.task_title} › #{c.project} · #{c.view} · #{name_of(c.assignee, names)}"

    base <> classification(c) <> place(c) <> waits(c)
  end

  defp classification(t) do
    names = Enum.map(t.labels, &if(&1 in t.retired_labels, do: "#{&1} (retired)", else: &1))
    labels = if names == [], do: "", else: " · labels " <> Enum.join(names, ", ")
    rule = if t.batch_rule, do: " · matches #{t.batch_rule}", else: ""
    mark = if t.mark, do: " · questionable " <> Jason.encode!(t.mark), else: ""
    labels <> rule <> mark
  end

  # Its place in the one order, in the order's own words (sunna#265).
  defp place(%{explanation: words}) when is_binary(words), do: "\n    #{words}"
  defp place(_card), do: ""

  defp waits(%{view: "blocked", reason: reason}), do: "\n    blocked: #{reason}"
  defp waits(%{view: "failed", reason: reason}), do: "\n    failed: #{reason}"
  defp waits(_card), do: ""

  defp next_text(nil, _names), do: "nothing open"
  defp next_text(a, names), do: "#{a.type} (#{a.act_id}), #{name_of(a.assignee, names)}"

  # Each short form a move's note or result stored canonical (brain#180).
  defp canonical({:ok, rewrites}), do: Toolkit.stored(rewrites)
  defp canonical(_ok), do: ""

  # Her primary coder's take carries the conversation it came from, set
  # by `call/3` from the turn the call landed on and never from the
  # model's arguments (sunna#219).
  defp move("take", args, {h, task, act}, actor),
    do: HouseQueue.take(h, task, act, actor, from_session: args[:from_session])

  defp move("finish", args, {h, task, act}, actor) do
    HouseQueue.finish(
      h,
      task,
      act,
      %{note: trimmed(args["note"]), result: trimmed(args["result"])},
      actor,
      rewrites: true
    )
  end

  defp move("skip", args, {h, task, act}, actor),
    do: Sunna.queue_skip(h, task, act, to_string(args["note"] || ""), actor)

  defp move("block", args, {h, task, act}, actor),
    do: Sunna.queue_block(h, task, act, args["reason"], numbered(args["waits_on"]), actor)

  defp move("reopen", args, {h, task, act}, actor),
    do: Sunna.queue_reopen(h, task, act, to_string(args["note"] || ""), actor)

  defp move("own_layer", args, {h, task, act}, actor) do
    case trimmed(args["note"]) do
      nil ->
        not_done() <> "own_layer takes a note: say why #{act} moves to a layer of its own."

      note ->
        Sunna.queue_own_layer(h, task, act, note, actor)
    end
  end

  defp move("withdraw_close", args, {h, task, act}, actor) do
    case trimmed(args["note"]) do
      nil ->
        not_done() <> "withdraw_close takes a note: say why #{act}'s waiting finish is withdrawn."

      note ->
        Sunna.queue_withdraw_held_close(h, task, act, note, actor)
    end
  end

  defp move("hand_off", args, {h, task, act}, actor),
    do:
      Sunna.queue_hand_off(h, task, act, trimmed(args["note"]), actor,
        session_key: trimmed(args["session_key"])
      )

  defp move("fail", args, {h, task, act}, actor),
    do: Sunna.queue_fail(h, task, act, args["reason"] || args["note"], actor)

  defp move("attach_pr", args, {h, task, act}, actor),
    do: HouseQueue.attach_pr(h, task, act, trimmed(args["artifact"] || args["result"]), actor)

  defp move("route", args, {h, task, act}, actor),
    do:
      Sunna.queue_route_question(
        h,
        task,
        act,
        trimmed(args["assignee"]),
        trimmed(args["note"]),
        actor
      )

  defp move("assign", args, {h, task, act}, actor),
    do: Sunna.queue_assign(h, task, act, args["assignee"], trimmed(args["note"]), actor)

  defp move(other, _args, _where, _actor) do
    not_done() <>
      "#{inspect(other)} is not a move: take, finish, skip, block, reopen, own_layer, hand_off, fail, attach_pr, route, assign or listen. A question is asked with queue_question and answered with queue_answer."
  end

  # What a listen names (sunna#216), each with its request as Seshat holds
  # it, so the listen can be refused when it could never be satisfied.
  defp listen_events(given, actor) when is_list(given) and given != [] do
    Enum.reduce_while(given, {:ok, []}, fn e, {:ok, acc} ->
      case listen_event(e) do
        {kind, n} ->
          {:cont, {:ok, acc ++ [%{kind: kind, number: n, request: request(kind, n, actor)}]}}

        nil ->
          {:halt,
           not_done() <>
             "#{inspect(e)} is not an event a listen names: research 12, oracle 3, external 4 or reply 57."}
      end
    end)
  end

  defp listen_events(_none, _actor),
    do: not_done() <> "listen names its events: research 12, oracle 3, external 4 or reply 57."

  defp listen_event(%{} = e), do: listen_event("#{e["kind"]} #{e["number"]}")

  defp listen_event(text) when is_binary(text) do
    case Regex.run(
           ~r/\A\s*(research|oracle|external|reply|digest)\s*[:#\s]\s*#?(\d+)\s*\z/i,
           text
         ) do
      [_, kind, n] -> {String.downcase(kind), String.to_integer(n)}
      nil -> nil
    end
  end

  defp listen_event(_other), do: nil

  defp request("research", n, actor), do: Seshat.research(actor.id, n)
  defp request("oracle", n, actor), do: Seshat.oracle(actor.id, n)
  defp request("external", n, actor), do: Seshat.external(actor.id, n)
  defp request(_kind, _n, _actor), do: nil

  defp index_line(h, task) do
    view = Sunna.task_move_view(h, task)
    index = view.index_doc || "location unknown"

    case view.unfinished_move do
      nil -> index
      move -> index <> "\nUnfinished move: " <> Jason.encode!(move)
    end
  end

  defp task_text(%{task: t, layers: layers, history: history} = page, names, docs, h) do
    from =
      cond do
        is_nil(t.template) -> ""
        t.forked -> " · forked from #{t.template}"
        true -> " · from #{t.template}"
      end

    # A closed task says what happened first (sunna#147).
    closed = if page[:closed], do: "#{page.closed}\n", else: ""

    head =
      "#{closed}##{t.number} #{t.title} · #{t.project} · #{t.status}#{classification(t)} · owner #{name_of(t.owner, names)}#{from}\nOutcome: #{t.outcome}\nIndex: #{index_line(h, t)}" <>
        docs_line(docs) <>
        waits_on_line(Map.get(page, :waits_on, [])) <>
        triage_line(t) <>
        held_lines(layers) <>
        Enum.map_join(Sunna.queue_lineage(page), "", &("\n" <> &1))

    questions = Map.get(page, :questions, [])

    layer_lines =
      layers
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {layer, i} -> layer_line(layer, i, t, names, h, questions) end)

    removed_lines = removed_questions(layers, questions, names)

    waiting_line =
      case Map.get(page, :waiting_tasks, []) do
        [] ->
          ""

        ws ->
          "\nTasks waiting on this: " <>
            Enum.map_join(ws, "; ", &"##{&1.number} #{&1.title} (#{&1.reason})")
      end

    history_lines =
      history
      |> Enum.take(-20)
      |> Enum.map_join("\n", &history_line/1)

    "#{head}\n#{layer_lines}#{removed_lines}#{waiting_line}\nHistory:\n#{history_lines}"
  end

  # In triage (sunna/queue#6): nothing works it until it is accepted.
  defp triage_line(%{triage: "open"} = t) do
    holds =
      case t.filing do
        %{"attached" => %{"act" => act}} -> "it holds #{act}'s close"
        _ -> "it holds nothing"
      end

    "\nIn triage: nothing is worked until a witness, or a resident from another conversation, accepts, folds or drops it; #{holds}."
  end

  defp triage_line(%{triage: what, triage_decision: %{"by" => by}}) when is_binary(what),
    do: "\nTriage: #{what} by #{by}."

  defp triage_line(_t), do: ""

  # A step a filing holds, and a close recorded and waiting (sunna/queue#7, #11).
  defp held_lines(layers) do
    layers
    |> List.flatten()
    |> Enum.flat_map(fn a ->
      held = Map.get(a, :held_by) || []
      close = Map.get(a, :held_close)

      cond do
        is_map(close) and close != %{} ->
          ["\n#{a.act_id}: its close waits (#{close["why"]}); held by #{filings(held)}."]

        held != [] ->
          ["\n#{a.act_id}: held by #{filings(held)} in triage; its close will wait."]

        true ->
          []
      end
    end)
    |> Enum.join()
  end

  defp filings([]), do: "its spin-off wait"
  defp filings(ns), do: Enum.map_join(ns, ", ", &"##{&1}")

  defp checked(h, citations) do
    case QueueDocs.check_all(h, citations) do
      :ok -> :ok
      {:error, e} -> QueueDocs.said(e)
    end
  end

  defp page_text(h, n) do
    page = Sunna.queue_task(h, n)
    task_text(page, names(h), Map.get(Sunna.queue_documents(h, [n]), n, []), h)
  end

  # What the task waits on (sunna#144), each with its reason.
  defp waits_on_line([]), do: ""

  defp waits_on_line(on),
    do:
      "\nWaits on: " <> Enum.map_join(on, "; ", &"task ##{&1.number} #{&1.title} (#{&1.reason})")

  # Its documents (sunna#91): each by its role, an unfilled slot said so.
  defp docs_line([]), do: ""

  defp docs_line(docs),
    do:
      "\nDocuments: " <>
        Enum.map_join(docs, "; ", fn d -> "#{d.role} #{d.citation || "(not yet filled)"}" end)

  defp layer_line(layer, i, t, names, h, questions) do
    open = if t.open_layer == i - 1, do: " (open)", else: ""

    "Layer #{i}#{open}: " <>
      Enum.map_join(
        layer,
        "; ",
        &(act_line(&1, names, h) <> on_step(&1.act_id, questions, names))
      )
  end

  # A step's questions under it, by citation (sunna#197): never rows in
  # the layers.
  defp on_step(step, questions, names) do
    case Enum.filter(questions, &(&1.asks == step)) do
      [] -> ""
      qs -> Enum.map_join(qs, "", &("\n    " <> question_line(&1, names)))
    end
  end

  # The questions of steps a layer edit removed (sunna#197, U7 a), still
  # citable.
  defp removed_questions(layers, questions, names) do
    steps = layers |> List.flatten() |> Enum.map(& &1.act_id)

    case Enum.reject(questions, &(&1.asks in steps)) do
      [] ->
        ""

      qs ->
        "\nQuestions on removed steps:" <>
          Enum.map_join(qs, "", &("\n    " <> question_line(&1, names) <> " (removed)"))
    end
  end

  # A question named with the verbs' address prefix is refused with the
  # call that names it by its citation alone (brain/tools#18), never run
  # as it; the call is written in the noun spelling, which a verb turn's
  # words respell (brain/tools#10).
  defp question_named(action, task, "question/" <> rest = q, field)
       when is_binary(rest) do
    if Regex.match?(~r{\A[0-9]+\.[0-9]+(?:/q[0-9]+)?\z}, rest) do
      not_done() <>
        "question is #{inspect(q)}, which names no question: a question is named by its citation alone. The call is " <>
        question_call(action, task || task_of_question(rest), rest, field) <> "."
    else
      :ok
    end
  end

  defp question_named(_action, _task, _q, _field), do: :ok

  # A question the task has none of: the refusal shows how one is named,
  # as a call (brain/tools#18).
  defp question_found({:error, %{site: :sunna_queue_question_absent} = e}, action, _task, field) do
    not_done() <>
      (e.details[:named] || e.meaning) <>
      ": a question is named by its citation, the asking step and its number, as in " <>
      question_call(action, 54, "54.8/q1", field) <> "."
  end

  defp question_found(other, _action, _task, _field), do: other

  defp question_call(action, task, q, field),
    do: ~s{queue (action: "#{action}", task: #{task}, question: "#{q}", #{field}: "…")}

  defp task_of_question(ref), do: ref |> String.split(".") |> hd() |> String.to_integer()

  defp question_line(q, names) do
    known = if q.alias, do: " (was #{q.alias})", else: ""
    lean = q.lean || "not recorded"

    status =
      case q.status do
        "answered" -> "answered by #{name_of(q.answered_by, names)}: #{q.answer} #{q.note}"
        "withdrawn" -> "withdrawn: #{q.note}"
        "superseded" -> "superseded by #{q.superseded_by}"
        _open -> "open"
      end

    "#{q.citation}#{known} to #{name_of(q.answerer, names)}: #{q.decision} (lean: #{lean})" <>
      routed_words(q) <> " — #{status}"
  end

  defp act_line(a, names, h) do
    art = if a.artifact, do: " on #{a.artifact}#{pin(a.approved_pin || a.pin)}", else: ""
    named = if a.name, do: "#{a.name} (#{a.type})", else: a.type

    "#{a.act_id} #{named}#{art}#{head_words(h, a.type, a.view, a.artifact)} · #{name_of(a.assignee, names)} · #{a.view}#{extra(a)}"
  end

  # The head a live review is checked against (brain#141): the commit
  # that last changed what it names, which is the pin to give.
  defp head_words(h, "review", view, artifact) when view in ["ready", "active"] do
    case HouseQueue.review_head(h, artifact) do
      nil -> ""
      sha -> " (its head #{String.slice(sha, 0, 12)}: approve at that pin)"
    end
  end

  defp head_words(_h, _type, _view, _artifact), do: ""

  defp history_line(h) do
    # A question's line names it by citation, which names its step
    # (sunna#197): the step is not said twice.
    act =
      if is_binary(h.act_id) and String.starts_with?(h.what, h.act_id <> "/"),
        do: nil,
        else: h.act_id

    what = Enum.join(Enum.reject([act, h.what, h.outcome], &is_nil/1), " ")
    note = if h.note, do: ": #{h.note}", else: ""
    "  #{Calendar.strftime(h.at, "%Y-%m-%d %H:%MZ")} #{what} (#{h.actor_kind})#{note}"
  end

  defp extra(%{view: "blocked"} = a), do: " (#{a.reason})"

  defp extra(%{awaiting_release: true}),
    do: " (waits on the release: main to contain the commit that merged it into staging)"

  defp extra(%{view: "failed"} = a), do: " (#{a.reason})"
  defp extra(%{imported: true}), do: " (imported)"
  defp extra(%{note: note}) when is_binary(note), do: " — #{note}"
  defp extra(_a), do: ""

  # A question its resident answerer passed to a witness (sunna#178).
  defp routed_words(%{routed: %{from: from, note: note}}),
    do: " — passed on by #{from}: #{note}"

  defp routed_words(_a), do: ""

  defp template_text(name, title, layers) do
    lines =
      layers
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {layer, i} ->
        "  #{i}. " <> Enum.map_join(layer, "; ", &template_spec_text/1)
      end)

    "#{name}: #{title}\n#{lines}"
  end

  defp template_spec_text(s) do
    get = &(Map.get(s, &1) || Map.get(s, Atom.to_string(&1)))
    gated = if get.(:destination), do: " → #{get.(:destination)}", else: ""
    named = if get.(:name), do: "#{get.(:name)}: ", else: ""
    "#{named}#{get.(:type)} (#{get.(:assignee) || "by role: #{get.(:role)}"})#{gated}"
  end

  # The decision is the whole move (sunna#170): it ends a run of her line
  # on the review, and nothing more is recorded on it; a finish or a block
  # after it is what left 29.3 blocked (task #29, 2026-12-06).
  defp decided_words(act, "approved"),
    do:
      "The decision is the whole move: any run of your work line on #{act} has ended with it, and there is nothing more to record on #{act}."

  defp decided_words(act, "waived"),
    do:
      "Waived, never approved: it pins no revision. The decision is the whole move: any run of your work line on #{act} has ended with it, and there is nothing more to record on #{act}."

  defp decided_words(act, _sent_back),
    do:
      "The decision is the whole move: any run of your work line on #{act} has ended with it, and there is nothing more to record on #{act} (no finish, no block). It waits for the revision, and opens for your review again once the work it went back to is done."

  defp next_line(h, task) do
    case Sunna.queue_task(h, task) do
      %{task: %{status: "open"} = t} ->
        case Sunna.queue_next_action(h, t) do
          nil -> ""
          a -> " Next: #{a.type} (#{a.act_id}), #{a.assignee}."
        end

      %{task: %{status: status}} ->
        " Task ##{task} is #{status}."

      nil ->
        ""
    end
  end

  defp names(h), do: Map.new(Sunna.queue_members(h), &{&1.assignee, &1.name})

  # A resident's coder by her name (§3).
  defp name_of("coder:" <> id = a, names), do: coder_name(id, a, names)
  defp name_of("claude-code:" <> id = a, names), do: coder_name(id, a, names)

  defp name_of(a, names), do: Map.get(names, a, a)

  defp pin(nil), do: ""
  defp pin(p), do: "@" <> String.slice(p, 0, 7)

  # The shared space selector (brain#146, brain/queue#10).
  @space %{
    space: %{
      type: "string",
      enum: ["house", "succession"],
      description:
        "house (the default): the house queue. succession: the queue of a succession's workspace, its roster its members"
    },
    resident: %{
      type: "string",
      description:
        "With space: succession, whose succession (her name or slug), for a judge on her panel; your own when you name nobody"
    }
  }

  defp spec("queue_task_project" = name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, Map.merge(params, @space), required, rules)

  defp spec(name, description, params, required, rules),
    do:
      Toolkit.spec_new(
        name,
        description <>
          " With space: succession (resident naming whose), the queue of a succession's workspace instead.",
        Map.merge(params, @space),
        required,
        rules
      )

  # Her coder by her name, never a runtime (sunna#217).
  defp coder_name(id, a, names) do
    case names["resident:" <> id] do
      nil -> a
      hers -> "#{hers}'s coder"
    end
  end

  # One activity plugin as her tools read it (brain/queue#3).
  defp plugin_text(p) do
    m = p.manifest

    "#{p.key}@#{p.version} (#{p.plugin}): #{plugin_state(p)}. Verbs #{Enum.join(m.verbs, ", ")}; artifact #{m.artifact}; held by #{Enum.join(m.holders, ", ")}; close #{m.close}; external action #{action_words(m.external_action)}; settings #{settings_words(m.settings)}."
  end

  defp plugin_state(%{builtin: true}), do: "enabled (built in)"
  defp plugin_state(%{enabled: true}), do: "enabled"

  defp plugin_state(%{conditional: [_ | _] = needs}),
    do: "conditional: still needs #{Enum.join(needs, "; ")}"

  defp plugin_state(_p), do: "not enabled"

  defp settings_words([]), do: "none"

  defp settings_words(ss),
    do: Enum.map_join(ss, ", ", &"#{&1.name} (set by #{Enum.join(&1.set_by, ", ")})")

  defp action_words(%{action: a, destination: nil}), do: a
  defp action_words(%{action: a, destination: d}), do: "#{a} to #{d}"
  defp action_words(_none), do: "none"

  defp gate_attrs(args) do
    %{
      change: args["change"],
      review: trimmed(args["review"]),
      guards: trimmed(args["guards"]),
      position: args["position"],
      spec: args["spec"],
      note: to_string(args["note"] || "")
    }
  end
end
