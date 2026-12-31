defmodule Oneiroi.Brain.QueueToolsTest do
  @moduledoc """
  A resident's house queue tools (sunna#80): she opens a task from a
  template, reads what waits on her, moves and decides through the same
  queue her witness's Work screen reads; a resident with no agreement in
  force is held from them with the house; and a promotion's activity is
  never finished by a plain move.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.LegacyDocToPr
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    Fixtures.agreed!(lily.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    {:ok, key} = Kumbukumbu.main_session(lily.id, witness.id, andrew)

    turn = %{
      resident_id: lily.id,
      session_key: key,
      turn_ref: "t-queue",
      started_at: Clock.now(),
      resident: Actor.new(:resident, lily.id, "fake/model")
    }

    :ok =
      Sunna.queue_define_template(
        witness.id,
        "doc-to-pr",
        LegacyDocToPr.attrs(),
        andrew
      )

    %{h: witness.id, andrew: andrew, lily: lily, scarlett: scarlett, turn: turn}
  end

  # brain/tools#18 under the noun spelling: a question named with the
  # verbs' address prefix is refused with the call naming it by its
  # citation, and one the task has none of shows how one is named.
  test "a question named question/<citation> is refused with the call that names it; an unknown one shows the shape",
       ctx do
    assert run("queue_project_open", %{slug: "q", name: "Q"}, ctx.turn) =~ "Opened project q"

    assert run(
             "queue_task_open",
             %{
               project: "q",
               slug: "q1",
               title: "Q",
               outcome: "asked",
               template: "doc-to-pr",
               slots: %{"design" => "lily:design/q"}
             },
             ctx.turn
           ) =~ "Opened task #1."

    named = run("queue_answer", %{task: 1, question: "question/1.1/q1", answer: "yes"}, ctx.turn)

    assert named ==
             ~s{Not done: question is "question/1.1/q1", which names no question: a question is named by its citation alone. The call is queue (action: "answer", task: 1, question: "1.1/q1", answer: "…").}

    withdrawn =
      run("queue_question_withdraw", %{task: 1, question: "question/1.1/q1", note: "x"}, ctx.turn)

    assert withdrawn =~
             ~s{queue (action: "question_withdraw", task: 1, question: "1.1/q1", note: "…")}

    absent = run("queue_answer", %{task: 1, question: "q1", answer: "yes"}, ctx.turn)
    assert absent =~ "q1 is not a question of this task"

    assert absent =~
             ~s{as in queue (action: "answer", task: 54, question: "54.8/q1", answer: "…")}
  end

  test "labels and previews are canonical actions, unknown arguments name the bad field", ctx do
    call = fn args -> elem(Tools.execute("queue", Jason.encode!(args), ctx.turn), 0) end
    assert call.(%{action: "labels"}) =~ "future-work"
    assert call.(%{action: "labels", space: "hous"}) =~ "space"
    assert call.(%{action: "labels", resident: "who"}) =~ "resident"
    assert call.(%{action: "batch_preview", rule: "label = bug"}) =~ "preview"
    assert call.(%{action: "batch", number: 1}) =~ "number"
    # A resident deletes a batch with no live task (sunna/backlog#8).
    assert call.(%{action: "batch_delete", batch: 1, note: "empty"}) =~
             "Unknown or deleted batch 1"

    assert call.(%{action: "task_priority", task: 1, priority: "6"}) =~ "Priority is 1 (Now)"
    assert call.(%{action: "batch_preview", rule: "label = My_Label"}) =~ "my-label"
    assert is_nil(Action.previous("queue_mark"))
  end

  defp run(name, args, turn), do: Tools.run(name, Jason.encode!(args), turn)

  # A task she files opens in triage (sunna/queue#6); these tests work its
  # steps, so it is recorded accepted where it stands.
  defp accepted!(ctx, n),
    do: {:ok, _} = Sunna.queue_triage_accept_standing(ctx.h, n, "for the test")

  # sunna/queue#12, #15 examples 44 and 45: the conversation that filed a
  # task never decides it, over the tool as over the service; her main
  # conversation decides another conversation's filing, the record naming
  # her and that conversation.
  test "44, 45: triage over the tools, refused from the filing conversation", ctx do
    ctx = %{ctx | turn: Map.put(ctx.turn, :surface_kind, :chat)}
    run("queue_project_open", %{slug: "tr", name: "Tr"}, ctx.turn)
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, "twelve", ctx.andrew)
    draft = [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
    task = %{project: "tr", title: "Found", outcome: "the find", layers: draft}

    "Opened task #" <> rest = run("queue_task_open", Map.put(task, :slug, "a"), ctx.turn)
    {n, _} = Integer.parse(rest)
    assert %{triage: "open"} = Sunna.queue_task(ctx.h, n).task

    said =
      run("queue_triage_accept", %{task: n, batch: batch, labels: ["bug"]}, ctx.turn)

    assert said =~ "was filed from this conversation"
    assert %{triage: "open"} = Sunna.queue_task(ctx.h, n).task

    # Bulk accept is refused the same way, task by task.
    said =
      run("queue_triage_accept", %{tasks: [n], batch: batch, labels: ["bug"]}, ctx.turn)

    assert said =~ "##{n} not accepted"

    # Another conversation's filing (her work run's), accepted here.
    {:ok, m} =
      Sunna.queue_open_task(
        ctx.h,
        Map.merge(task, %{slug: "b", filing: %{conversation: "k-work-run", surface: "work"}}),
        Actor.new(:resident, ctx.lily.id)
      )

    said =
      run("queue_triage_accept", %{task: m, batch: batch, labels: ["bug"]}, ctx.turn)

    assert said =~ "##{m} accepted"

    assert %{triage: "accepted", triage_decision: %{"by" => by, "conversation" => conv}} =
             Sunna.queue_task(ctx.h, m).task

    assert by == "resident:#{ctx.lily.id}"
    assert conv == ctx.turn.session_key

    list = run("queue_triage", %{}, ctx.turn)
    assert list =~ ~s("number":#{n})
  end

  # sunna/queue#12, #15 examples 46 to 48: no way round by firing, not
  # from a work run, and a fold only into a source she owns.
  test "47: a work run is not offered the triage decisions, and a call from one is refused",
       ctx do
    chat = Map.put(ctx.turn, :surface_kind, :chat)
    work = Map.put(ctx.turn, :surface_kind, :work_run)
    assert "queue_triage_accept" in Tools.offered_keys(chat)
    assert "queue_triage" in Tools.offered_keys(work)

    for key <- ~w(queue_triage_accept queue_triage_fold queue_triage_drop),
        do: refute(key in Tools.offered_keys(work))

    run("queue_project_open", %{slug: "tr", name: "Tr"}, chat)
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, "twelve", ctx.andrew)
    draft = [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]

    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "tr",
          slug: "f",
          title: "Found",
          outcome: "the find",
          layers: draft,
          filing: %{conversation: "k-other", surface: "work"}
        },
        Actor.new(:resident, ctx.lily.id)
      )

    said = run("queue_triage_accept", %{task: n, batch: batch, labels: ["bug"]}, work)
    assert said =~ "Not done"
    assert %{triage: "open"} = Sunna.queue_task(ctx.h, n).task
  end

  test "7 (sunna/queue#7): she withdraws her step's waiting finish with queue_move", ctx do
    chat = Map.put(ctx.turn, :surface_kind, :chat)
    run("queue_project_open", %{slug: "wc", name: "Wc"}, chat)
    lily = Actor.new(:resident, ctx.lily.id)
    draft = [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]

    {:ok, s} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "wc", slug: "src", title: "Source", outcome: "hers", layers: draft},
        lily
      )

    :ok = Sunna.queue_take(ctx.h, s, "#{s}.1", lily)

    {:ok, _f} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "wc",
          slug: "f",
          title: "Found",
          outcome: "the find",
          layers: draft,
          source: %{task: s, act: "#{s}.1"},
          filing: %{conversation: "k-run", surface: "work"}
        },
        lily
      )

    :ok = Sunna.queue_finish(ctx.h, s, "#{s}.1", %{note: "drafted"}, lily)
    move = %{task: s, act: "#{s}.1", move: "withdraw_close"}
    assert run("queue_move", move, chat) =~ "note"
    refute run("queue_move", Map.put(move, :note, "more to do"), chat) =~ "Not done"

    step = Enum.find(List.flatten(Sunna.queue_task(ctx.h, s).layers), &(&1.act_id == "#{s}.1"))
    assert %{held_close: nil, status: "active"} = step
  end

  test "48: she folds only into a source she owns; she may still accept or drop", ctx do
    chat = Map.put(ctx.turn, :surface_kind, :chat)
    run("queue_project_open", %{slug: "tr", name: "Tr"}, chat)
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, "twelve", ctx.andrew)
    scarlett = Actor.new(:resident, ctx.scarlett.id)
    draft = [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.scarlett.id}"}]]

    {:ok, s} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "tr", slug: "src", title: "Source", outcome: "hers", layers: draft},
        scarlett
      )

    :ok = Sunna.queue_take(ctx.h, s, "#{s}.1", scarlett)

    filing = fn slug ->
      {:ok, f} =
        Sunna.queue_open_task(
          ctx.h,
          %{
            project: "tr",
            slug: slug,
            title: "Found",
            outcome: "the find",
            layers: draft,
            source: %{task: s, act: "#{s}.1"},
            filing: %{conversation: "k-scarlett-run", surface: "work"}
          },
          scarlett
        )

      f
    end

    f = filing.("f")
    said = run("queue_triage_fold", %{task: f, read: "hers"}, chat)
    assert said =~ "Not done"
    assert %{triage: "open"} = Sunna.queue_task(ctx.h, f).task

    assert run("queue_triage_accept", %{task: f, batch: batch, labels: ["bug"]}, chat) =~
             "##{f} accepted"

    g = filing.("g")
    assert run("queue_triage_drop", %{task: g, note: "a duplicate"}, chat) =~ "##{g} dropped"
  end

  # sunna#135 (the witness, 2026-12-01): blocking her own activity is
  # always hers, ready or taken, with a reason.
  test "she blocks her own activity, ready or taken, with a reason", ctx do
    run("queue_project_open", %{slug: "b", name: "B"}, ctx.turn)

    run(
      "queue_task_open",
      %{
        project: "b",
        slug: "t",
        title: "T",
        outcome: "done",
        layers: [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
      },
      ctx.turn
    )

    accepted!(ctx, 1)
    block = %{task: 1, act: "1.1", move: "block", reason: "waiting on a source"}
    assert run("queue_move", block, ctx.turn) =~ "block recorded"

    assert run("queue_move", %{task: 1, act: "1.1", move: "reopen", note: "came"}, ctx.turn) =~
             "reopen recorded"

    assert run("queue_move", %{task: 1, act: "1.1", move: "take"}, ctx.turn) =~ "take recorded"
    assert run("queue_move", block, ctx.turn) =~ "block recorded"
  end

  # sunna#131: own_layer takes a note, and its refusal names the check.
  test "she moves an activity of a task she owns to its own layer, with a note", ctx do
    run("queue_project_open", %{slug: "p", name: "P"}, ctx.turn)

    run(
      "queue_task_open",
      %{
        project: "p",
        slug: "t",
        title: "T",
        outcome: "done",
        layers: [
          [
            %{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"},
            %{name: "Notes", type: "notes", assignee: "resident:#{ctx.lily.id}"}
          ]
        ]
      },
      ctx.turn
    )

    accepted!(ctx, 1)

    assert run("queue_move", %{task: 1, act: "1.2", move: "own_layer"}, ctx.turn) =~
             "own_layer takes a note"

    assert run(
             "queue_move",
             %{task: 1, act: "1.2", move: "own_layer", note: "after the draft"},
             ctx.turn
           ) =~ "own_layer recorded"

    assert run(
             "queue_move",
             %{task: 1, act: "1.2", move: "own_layer", note: "again"},
             ctx.turn
           ) =~ "1.2 is alone in its layer already"
  end

  test "she opens a task, reads what waits on her, and moves it", ctx do
    assert run("queue_project_open", %{slug: "queue", name: "The queue"}, ctx.turn) =~
             "Opened project queue"

    opened =
      run(
        "queue_task_open",
        %{
          project: "queue",
          slug: "ia",
          title: "The queue IA",
          outcome: "the queue built",
          template: "doc-to-pr",
          slots: %{"design" => "lily:design/queue-ia"}
        },
        ctx.turn
      )

    assert opened =~ "Opened task #1."
    assert opened =~ "Layer 1 (open): 1.1 Draft the design (draft) on lily:design/queue-ia"
    assert opened =~ "from doc-to-pr"
    assert opened =~ "Documents: design lily:design/queue-ia; pr (not yet filled)"
    accepted!(ctx, 1)

    listed = run("queue_list", %{}, ctx.turn)
    assert listed =~ "Waiting on you:\n1.1 draft"

    assert run("queue_move", %{task: 1, act: "1.1", move: "take"}, ctx.turn) =~ "take recorded"

    finished =
      run("queue_move", %{task: 1, act: "1.1", move: "finish", note: "drafted"}, ctx.turn)

    assert finished =~ "finish recorded"
    assert finished =~ "Next: review (1.2)"

    # His review: not hers to decide.
    assert run(
             "queue_decide",
             %{task: 1, act: "1.2", outcome: "approved", note: "mine?"},
             ctx.turn
           ) =~ "not yours"

    # A decision without its note is refused at the command's edge, named
    # as that, never the store's fault asking for a retry (task #54,
    # platform reports #58 and #59).
    assert {:error, %{kind: :sunna_queue_command_refused, details: details}} =
             Sunna.queue_decide(ctx.h, 1, "1.2", %{outcome: "changes"}, ctx.andrew)

    assert details[:problems] == [:note_required]

    unnoted = run("queue_decide", %{task: 1, act: "1.2", outcome: "changes"}, ctx.turn)
    assert unnoted =~ "Not done: This decision carries your note, and none was given."
    refute unnoted =~ "not recorded"
    refute unnoted =~ "Try again"

    :ok =
      Sunna.queue_decide(
        ctx.h,
        1,
        "1.2",
        %{outcome: "approved", pin: "abc1234", note: "promote it"},
        ctx.andrew
      )

    # The promotion is finished by promoting, never by a move.
    assert run("queue_move", %{task: 1, act: "1.3", move: "finish"}, ctx.turn) =~
             "finished by promoting"

    assert run("queue_task", %{task: 1}, ctx.turn) =~
             "1.2 Witness review (review) on lily:design/queue-ia@abc1234"
  end

  test "she writes a template whole, the shape rule held, and a task opens from it", ctx do
    layers = [
      [%{name: "Draft", type: "draft", role: "author", artifact: "piece"}],
      [
        %{
          name: "Review",
          type: "review",
          role: "witness",
          artifact: "piece",
          destination: "substack",
          action: "publish",
          throwback: "1.1"
        }
      ],
      [
        %{
          name: "Publish",
          type: "publish",
          role: "author",
          artifact: "piece",
          destination: "substack"
        }
      ]
    ]

    # A publish with no review in front of it is refused.
    assert run(
             "queue_template_define",
             %{
               name: "essay",
               title: "An essay, read, posted",
               layers: [hd(layers), List.last(layers)]
             },
             ctx.turn
           ) =~ "gated activity"

    assert run(
             "queue_template_define",
             %{name: "essay", title: "An essay, read, posted", layers: layers},
             ctx.turn
           ) =~ "Template essay is saved"

    assert run("queue_templates", %{}, ctx.turn) =~ "essay: An essay, read, posted"
    run("queue_project_open", %{slug: "writing", name: "Writing"}, ctx.turn)

    assert run(
             "queue_task_open",
             %{
               project: "writing",
               slug: "drawer",
               title: "The drawer",
               outcome: "posted",
               template: "essay"
             },
             ctx.turn
           ) =~ "Layer 3: 1.3 Publish (publish)"
  end

  test "held with the house: no agreement, no queue", ctx do
    turn = %{
      ctx.turn
      | resident_id: ctx.scarlett.id,
        resident: Actor.new(:resident, ctx.scarlett.id)
    }

    refute run("queue_list", %{}, turn) =~ "Waiting on you"
  end

  # sunna#121: the refusal names its step first; an edit says how many
  # layers it gave.
  test "a refusal names its step, and an edit counts its layers", ctx do
    run("queue_project_open", %{slug: "q", name: "Q"}, ctx.turn)
    me = "resident:#{ctx.lily.id}"

    refused =
      run(
        "queue_task_open",
        %{
          project: "q",
          slug: "p",
          title: "T",
          outcome: "done",
          layers: [
            [%{name: "Draft", type: "draft", assignee: me}],
            [%{name: "Deliver", type: "promote-to-house", assignee: me, destination: "house"}]
          ]
        },
        ctx.turn
      )

    assert refused =~
             ~s(Not done: 1.2 "Deliver" (promote-to-house\) names no artifact. An activity)

    refute refused =~ "Put the review"

    opened =
      run(
        "queue_task_open",
        %{
          project: "q",
          slug: "e",
          title: "T",
          outcome: "done",
          layers: [[%{name: "Draft", type: "draft", assignee: me}]]
        },
        ctx.turn
      )

    assert opened =~ "Opened task #"
    [_, n] = Regex.run(~r/Opened task #(\d+)/, opened)

    flat =
      run(
        "queue_task_edit",
        %{
          task: String.to_integer(n),
          note: "two at once",
          layers: [[%{id: "#{n}.1"}, %{name: "Notes", type: "notes", assignee: me}]]
        },
        ctx.turn
      )

    assert flat =~ "layers edited: 1 layer, every activity in it running in parallel"

    ordered =
      run(
        "queue_task_edit",
        %{
          task: String.to_integer(n),
          note: "in order",
          layers: [[%{id: "#{n}.1"}], [%{id: "#{n}.2"}]]
        },
        ctx.turn
      )

    assert ordered =~ "layers edited: 2 layers, each opening when the one before it is done"
  end
end
