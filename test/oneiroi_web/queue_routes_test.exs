defmodule OneiroiWeb.QueueRoutesTest do
  @moduledoc """
  The house queue's routes (sunna#80) as the Work screen uses them: the
  witness sets the queue up (routing, a template from the starters),
  opens a task, decides its review, and turns the queue on after
  committing the old one; a stranger reads nothing. The bell carries the
  witness's ready activity once the house has cut over.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Queue.MergeWatchWorker
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.LegacyDocToPr
  alias Oneiroi.Sunna.Work.Loop

  # A task filed opens in triage (sunna/queue#6); these tests work its
  # steps, so it is recorded accepted where it stands.
  defp accepted!(ctx, n),
    do: {:ok, _} = Oneiroi.Sunna.queue_triage_accept_standing(ctx.account.id, n, "for the test")

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    scarlett = Fixtures.resident!(account)

    # Lily has a Claude Code attached, so hers builds (sunna#117).
    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(
        lily.id,
        "laptop",
        [account.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    {:ok,
     conn: signed_in(account),
     account: account,
     lily: lily,
     scarlett: scarlett,
     lily_actor: Actor.new(:resident, lily.id)}
  end

  test "the queue actions refuse malformed arguments by name and page the same order", ctx do
    path = "/v1/household/queue/actions"

    assert %{"bug" => %{"retired" => false}} =
             post(ctx.conn, path, %{action: "labels"}) |> json_response(200)

    assert %{"error" => %{"meaning" => meaning}} =
             post(ctx.conn, path, %{action: "batch", number: 1}) |> json_response(422)

    assert meaning =~ "number"

    assert %{"batch" => 1} =
             post(ctx.conn, path, %{action: "batch_make", name: "future"}) |> json_response(200)

    assert %{"last" => true, "entries" => [%{"count" => 0}]} =
             post(ctx.conn, path, %{action: "backlog"}) |> json_response(200)
  end

  defp signed_in(account) do
    login(account)
  end

  # design/document-threads.md §5, sunna#91: around one document, its
  # tasks and the review of it open for the caller; a task's documents,
  # attached by route.

  # The six-layer doc-to-pr of before sunna#150, written whole.
  defp legacy,
    do: Map.put(LegacyDocToPr.attrs(), :name, "doc-to-pr")

  test "a document's context: its tasks, the review open for him, its documents", ctx do
    conn = ctx.conn
    citation = "#{ctx.lily.slug}:design/plan.md"
    post(conn, "/v1/household/queue/templates", legacy())
    post(conn, "/v1/household/queue/projects", %{slug: "p", name: "P"})
    {:ok, _} = Oneiroi.Seshat.write(ctx.lily.id, "design/plan.md", "A plan.", ctx.lily_actor)

    # A document that does not exist is refused, said so (sunna#95).
    assert %{"error" => %{"kind" => "brain_queue_document_absent", "remedy" => "Not done: " <> _}} =
             conn
             |> post("/v1/household/queue/tasks", %{
               project: "p",
               slug: "ghost",
               title: "Ghost",
               outcome: "x",
               template: "doc-to-pr",
               slots: %{"design" => "#{ctx.lily.slug}:design/absent.md"}
             })
             |> json_response(422)

    %{"number" => n} =
      conn
      |> post("/v1/household/queue/tasks", %{
        project: "p",
        slug: "plan",
        title: "The plan",
        outcome: "built",
        owner: "resident:#{ctx.lily.id}",
        template: "doc-to-pr",
        slots: %{"design" => citation}
      })
      |> json_response(200)

    accepted!(ctx, n)

    assert %{
             "tasks" => [%{"number" => ^n, "title" => "The plan"}],
             "review" => nil,
             "mine" => nil
           } =
             conn
             |> get("/v1/documents/context", %{citation: citation <> "@abc1234"})
             |> json_response(200)

    :ok = Oneiroi.Sunna.queue_finish(ctx.account.id, n, "#{n}.1", %{}, ctx.lily_actor)

    with_review =
      conn |> get("/v1/documents/context", %{citation: citation}) |> json_response(200)

    assert %{"review" => %{"name" => "Witness review", "task" => ^n}} = with_review
    assert_schema(with_review, "DocumentContext", OneiroiWeb.ApiSpec.spec())

    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/tasks/#{n}/documents", %{citation: "lily:notes/x.md"})
             |> json_response(200)

    assert %{"task" => %{"documents" => docs, "template_version" => 1, "forked" => false}} =
             conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)

    assert Enum.map(docs, & &1["role"]) == ["design", "pr", "source"]
  end

  # The witness, 2026-11-27: approving task #11's review from the screen
  # refused for want of a pin; the context now says what the screen
  # shows, and that is what an approval names (sunna#110).
  test "the document context names the revision the screen shows", ctx do
    alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls

    Pulls.put(132, %{"number" => 132, "head" => %{"sha" => "feedface0123"}}, [])
    on_exit(fn -> Pulls.clear() end)

    context = fn citation ->
      ctx.conn |> get("/v1/documents/context", %{citation: citation}) |> json_response(200)
    end

    assert %{"revision" => "abc1234"} = context.("lily:notes/x.md@abc1234")

    assert %{"revision" => "feedface0123"} =
             context.("https://github.com/SwaggerAllen/Oneiroi/pull/132")

    assert %{"revision" => nil} = context.("https://github.com/someone/else/pull/132")

    # Her document's revision is the commit that last changed it, the head
    # its review's decision is checked against: another file of hers
    # written meanwhile moves nothing (sunna#112, the witness, 2026-11-27:
    # "the pin you read is no longer its head" on task #15).
    {:ok, _} = Oneiroi.Seshat.write(ctx.lily.id, "design/plan.md", "A plan.", ctx.lily_actor)
    cite = "#{ctx.lily.slug}:design/plan.md"
    assert %{"revision" => rev} = context.(cite)
    assert is_binary(rev)

    {:ok, _} =
      Oneiroi.Seshat.write(ctx.lily.id, "design/other.md", "Something else.", ctx.lily_actor)

    assert %{"revision" => ^rev} = context.(cite)
  end

  # sunna#113 (the witness, 2026-11-27: task #11's merge refused "a gated
  # activity is done on the revision its review approved" right after he
  # approved it): the merge's head is read the way the review's was, the
  # pull request's head, so the approved revision merges, and a moved one
  # does not.
  # sunna#118 (the witness, 2026-11-27: "the conclusion of the pr review
  # is the merge"): the PR review waits for the merge on GitHub, and is
  # done when the PR merged at the revision approved.
  test "a pull request's review is its merge: approved, it waits, and the merge settles it",
       ctx do
    alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls

    conn = ctx.conn
    h = ctx.account.id
    scarlett = Actor.new(:resident, ctx.scarlett.id)
    pr = "https://github.com/SwaggerAllen/Oneiroi/pull/77"
    Pulls.put(77, %{"number" => 77, "head" => %{"sha" => "aaaa1111bbbb"}}, [])
    on_exit(fn -> Pulls.clear() end)

    post(conn, "/v1/household/queue/templates", legacy())
    post(conn, "/v1/household/queue/projects", %{slug: "q", name: "Q"})
    {:ok, _} = Oneiroi.Seshat.write(ctx.lily.id, "design/x.md", "X.", ctx.lily_actor)

    assert %{"number" => n} =
             conn
             |> post("/v1/household/queue/tasks", %{
               project: "q",
               slug: "x",
               title: "X",
               outcome: "built",
               owner: "resident:#{ctx.lily.id}",
               template: "doc-to-pr",
               slots: %{"design" => "#{ctx.lily.slug}:design/x.md"}
             })
             |> json_response(200)

    accepted!(ctx, n)

    move = fn act, what, body ->
      conn
      |> post("/v1/household/queue/tasks/#{n}/activities/#{act}/#{what}", body)
      |> json_response(:ok)
    end

    named = fn name ->
      %{layers: layers} = Oneiroi.Sunna.queue_task(h, n)
      Enum.find(List.flatten(layers), &(&1.name == name))
    end

    # No hand-off step and no merge step: the template ends at the PR review.
    refute named.("Hand to Claude Code")
    refute named.("Merge")

    :ok = Oneiroi.Sunna.queue_finish(h, n, named.("Draft the design").act_id, %{}, ctx.lily_actor)

    assert %{"ok" => true} =
             move.(named.("Witness review").act_id, "decide", %{outcome: "approved", note: "good"})

    :ok =
      Oneiroi.Sunna.queue_skip(
        h,
        n,
        named.("Share with the house").act_id,
        "not now",
        ctx.lily_actor
      )

    peer = named.("Peer review")

    reviewer =
      if peer.assignee == "resident:#{ctx.scarlett.id}", do: scarlett, else: ctx.lily_actor

    :ok =
      Oneiroi.Brain.queue_decide(
        h,
        n,
        peer.act_id,
        %{outcome: "approved", note: "fine"},
        reviewer
      )

    # The build is her Claude Code's, handed off by her first.
    build = named.("Build it")
    assert build.assignee == "coder:#{ctx.lily.id}"
    assert %{"ok" => true} = move.(build.act_id, "hand_off", %{note: "letter #1"})
    assert %{handed_off: true} = named.("Build it")

    :ok = Oneiroi.Sunna.queue_fill_slot(h, n, "pr", pr, Actor.new(:witness, h))
    :ok = Oneiroi.Sunna.queue_finish(h, n, build.act_id, %{}, ctx.lily_actor)

    pr_review = named.("PR review").act_id

    assert %{"revision" => "aaaa1111bbbb"} =
             conn |> get("/v1/documents/context", %{citation: pr}) |> json_response(200)

    assert %{"ok" => true} =
             move.(pr_review, "decide", %{outcome: "approved", note: "ship", pin: "aaaa1111bbbb"})

    # Approved, it waits for the merge; the watch finds the PR still open.
    assert %{status: "active", awaiting_merge: true} = named.("PR review")
    MergeWatchWorker.run(%{})
    assert %{status: "active"} = named.("PR review")

    # A push after the approval, then a merge: what merged was never
    # approved, and the review is blocked for a person to settle.
    Pulls.put(77, %{"number" => 77, "merged" => true, "head" => %{"sha" => "cccc2222dddd"}}, [])
    MergeWatchWorker.run(%{})
    assert %{status: "blocked", reason: reason} = named.("PR review")
    assert reason =~ "cccc222"

    # Reopened and approved as it merged, it settles at once.
    assert %{"ok" => true} = move.(pr_review, "reopen", %{note: "approve what merged"})

    assert %{"ok" => true} =
             move.(pr_review, "decide", %{outcome: "approved", note: "fine", pin: "cccc2222dddd"})

    assert %{status: "done", awaiting_merge: false} = named.("PR review")
    assert %{task: %{status: "complete"}} = Oneiroi.Sunna.queue_task(h, n)
  end

  # sunna#131: the move by route, its refusal naming the check first.
  test "an activity moves to its own layer by route; a refusal says which check", ctx do
    h = ctx.account.id
    lily = "resident:#{ctx.lily.id}"
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "o", name: "O"}, ctx.lily_actor)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "o",
          slug: "t",
          title: "T",
          outcome: "done",
          layers: [
            [
              %{name: "Draft", type: "draft", assignee: lily},
              %{name: "Notes", type: "notes", assignee: lily}
            ]
          ]
        },
        ctx.lily_actor
      )

    path = "/v1/household/queue/tasks/#{n}/activities/#{n}.2/own_layer"

    assert %{"ok" => true} =
             ctx.conn |> post(path, %{note: "after the draft"}) |> json_response(200)

    assert %{"error" => %{"site" => "sunna_queue_own_layer_alone", "meaning" => meaning}} =
             ctx.conn |> post(path, %{note: "again"}) |> json_response(422)

    assert meaning =~ "#{n}.2 is alone in its layer already: "
  end

  # sunna/queue#7: a waiting close withdrawn by route, the step's holder's.
  test "a step's close waiting on its filing is withdrawn by route", ctx do
    h = ctx.account.id
    lily = "resident:#{ctx.lily.id}"
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "w", name: "W"}, ctx.lily_actor)
    draft = [[%{name: "Draft", type: "draft", assignee: lily}]]

    {:ok, s} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{project: "w", slug: "s", title: "S", outcome: "done", layers: draft},
        ctx.lily_actor
      )

    :ok = Oneiroi.Sunna.queue_take(h, s, "#{s}.1", ctx.lily_actor)

    {:ok, _f} =
      Oneiroi.Sunna.queue_open_task(
        h,
        %{
          project: "w",
          slug: "f",
          title: "F",
          outcome: "found",
          layers: draft,
          source: %{task: s, act: "#{s}.1"},
          filing: %{conversation: "k-work", surface: "work"}
        },
        ctx.lily_actor
      )

    :ok = Oneiroi.Sunna.queue_finish(h, s, "#{s}.1", %{note: "drafted"}, ctx.lily_actor)
    path = "/v1/household/queue/tasks/#{s}/activities/#{s}.1/withdraw_close"

    assert %{"ok" => true} =
             ctx.conn |> post(path, %{note: "more to do"}) |> json_response(200)

    assert %{"error" => %{"site" => "sunna_triage_not_held"}} =
             ctx.conn |> post(path, %{note: "again"}) |> json_response(422)
  end

  # sunna#178, as sunna#197 amends it: a question passed to a witness, by
  # its own route; its refusal names the check, and the page shows her note.
  test "a question is routed by its resident answerer; the page carries her note", ctx do
    h = ctx.account.id
    lily = "resident:#{ctx.lily.id}"
    witness = "witness:#{ctx.account.id}"
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "r", name: "R"}, ctx.lily_actor)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "r",
          slug: "t",
          title: "T",
          outcome: "done",
          layers: [[%{name: "Draft", type: "draft", assignee: lily}]]
        },
        ctx.lily_actor
      )

    {:ok, q} =
      Oneiroi.Sunna.queue_add_question(
        h,
        n,
        %{asks: "#{n}.1", answerer: lily, decision: "Ship it?", lean: "Yes."},
        ctx.lily_actor
      )

    path = "/v1/household/queue/tasks/#{n}/questions/#{URI.encode_www_form(q)}/route"

    # The move endpoint routes no question any more: it names the route that does.
    assert %{"error" => %{"site" => "sunna_web_queue_route_moved"}} =
             ctx.conn
             |> post(
               "/v1/household/queue/tasks/#{n}/activities/#{URI.encode_www_form(q)}/route",
               %{
                 assignee: witness,
                 note: "mine"
               }
             )
             |> json_response(422)

    # He is not its answerer, so he does not route it.
    assert %{"error" => %{"site" => "sunna_queue_question_route_not_answerer"}} =
             ctx.conn
             |> post(path, %{assignee: witness, note: "mine"})
             |> json_response(422)

    :ok =
      Oneiroi.Sunna.queue_route_question(
        h,
        n,
        q,
        witness,
        "His release; I recommend yes.",
        ctx.lily_actor
      )

    page = ctx.conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())

    refute page["layers"] |> List.flatten() |> Enum.find(&(&1["act_id"] == q))
    routed = Enum.find(page["questions"], &(&1["citation"] == q))

    assert %{
             "answerer" => ^witness,
             "routed" => %{"from" => ^lily, "note" => "His release; I recommend yes."}
           } =
             routed
  end

  # sunna#197: a question asked, read, answered and withdrawn by its own
  # routes, each move's refusal named as every queue move's is.
  test "a question is asked, read by citation, answered and withdrawn by route", ctx do
    h = ctx.account.id
    lily = "resident:#{ctx.lily.id}"
    witness = "witness:#{ctx.account.id}"
    spec = OneiroiWeb.ApiSpec.spec()
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "a", name: "A"}, ctx.lily_actor)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "a",
          slug: "t",
          title: "T",
          outcome: "done",
          layers: [[%{name: "Draft", type: "draft", assignee: lily}]]
        },
        ctx.lily_actor
      )

    base = "/v1/household/queue/tasks/#{n}/questions"
    ask = %{asks: "#{n}.1", answerer: witness, decision: "Ship it?"}

    assert %{"error" => %{"site" => "sunna_queue_question_no_lean"}} =
             ctx.conn |> post(base, ask) |> json_response(422)

    assert %{"citation" => q1} =
             ctx.conn |> post(base, Map.put(ask, :lean, "Yes.")) |> json_response(200)

    assert q1 == "#{n}.1/q1"
    at = "#{base}/#{URI.encode_www_form(q1)}"

    assert %{"question" => question} = ctx.conn |> get(at) |> json_response(200)
    assert_schema(question, "QueueQuestionListed", spec)
    assert %{"citation" => ^q1, "status" => "open", "lean" => "Yes.", "asks" => _} = question

    assert %{"error" => %{"site" => "sunna_web_queue_question_absent"}} =
             ctx.conn |> get("#{base}/#{n}.9") |> json_response(404)

    assert ctx.conn |> post("#{at}/answer", %{answer: "Yes; changes none."}) |> response(204)

    assert %{"question" => %{"status" => "answered", "answer" => "Yes; changes none."}} =
             ctx.conn |> get(at) |> json_response(200)

    # A second, withdrawn by a witness with a note; superseded by a third.
    assert %{"citation" => q2} =
             ctx.conn |> post(base, Map.put(ask, :lean, "No.")) |> json_response(200)

    assert %{"citation" => q3} =
             ctx.conn
             |> post(base, ask |> Map.put(:lean, "No.") |> Map.put(:supersedes, q2))
             |> json_response(200)

    at3 = "#{base}/#{URI.encode_www_form(q3)}"

    assert %{"error" => %{"site" => "sunna_queue_question_withdraw_no_note"}} =
             ctx.conn |> post("#{at3}/withdraw", %{note: " "}) |> json_response(422)

    assert ctx.conn |> post("#{at3}/withdraw", %{note: "Not now."}) |> response(204)

    assert [%{"citation" => ^q2, "status" => "superseded", "superseded_by" => ^q3}] =
             ctx.conn
             |> get("/v1/household/queue/questions", %{task: n, status: "superseded"})
             |> json_response(200)

    assert [%{"citation" => ^q3, "status" => "withdrawn"}] =
             ctx.conn
             |> get("/v1/household/queue/questions", %{answerer: "me", status: "withdrawn"})
             |> json_response(200)
  end

  test "set up, a task opened from doc-to-pr, its review decided, and his bell", ctx do
    conn = ctx.conn
    lily = "resident:#{ctx.lily.id}"

    assert %{"paused" => false, "members" => members, "starters" => starters} =
             conn |> get("/v1/household/queue") |> json_response(200)

    # xenia#26 ships influencer-day as a starter beside doc-to-pr.
    assert starters |> Enum.map(& &1["name"]) |> Enum.sort() == ["doc-to-pr", "influencer-day"]

    assert length(members) == 3

    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/templates", legacy())
             |> json_response(200)

    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/projects", %{slug: "queue", name: "The queue"})
             |> json_response(200)

    # The witness opens it for Lily: the author is Lily, not him.
    assert %{"number" => n} =
             conn
             |> post("/v1/household/queue/tasks", %{
               project: "queue",
               slug: "ia",
               title: "The queue IA",
               outcome: "built",
               owner: lily,
               template: "doc-to-pr",
               slots: %{"design" => "lily:design/queue-ia"}
             })
             |> json_response(200)

    accepted!(ctx, n)

    # She drafts it; then the review waits on him.
    :ok = Oneiroi.Sunna.queue_finish(ctx.account.id, n, "#{n}.1", %{}, ctx.lily_actor)

    assert %{"ready" => [%{"act" => review, "type" => "review", "task_title" => "The queue IA"}]} =
             conn |> get("/v1/household/queue/waiting") |> json_response(200)

    # Refused without a note's return target... no: the template gives it.
    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/tasks/#{n}/activities/#{review}/decide", %{
               outcome: "changes",
               note: "tighten §3"
             })
             |> json_response(200)

    assert %{
             "layers" => [[%{"view" => "ready", "note" => "tighten §3"}] | _],
             "history" => history
           } =
             conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)

    assert Enum.any?(history, &(&1["what"] == "decided" and &1["outcome"] == "changes"))

    # A move the queue refuses says why.
    assert %{"error" => %{"kind" => "sunna_queue_not_ready"}} =
             conn
             |> post("/v1/household/queue/tasks/#{n}/activities/#{n}.3/take", %{})
             |> json_response(422)

    # Her redraft puts the review back on his bell: the house's backlog,
    # on every resident's bell, ringing on her own (she owns the task;
    # brain#112, #161).
    :ok = Oneiroi.Sunna.queue_finish(ctx.account.id, n, "#{n}.1", %{}, ctx.lily_actor)

    assert [
             %{
               "kind" => "activity",
               "ref" => ^review,
               "screen" => "queue",
               "section" => "backlog",
               "about" => %{"rings" => true, "place" => "backlog #1 · layer 2"}
             }
           ] =
             conn
             |> get("/v1/residents/#{ctx.lily.id}/needs_you")
             |> json_response(200)
             |> Enum.filter(&(&1["kind"] == "activity"))

    assert [%{"ref" => ^review, "section" => "backlog", "about" => %{"rings" => false}}] =
             conn
             |> get("/v1/residents/#{ctx.scarlett.id}/needs_you")
             |> json_response(200)
             |> Enum.filter(&(&1["kind"] == "activity"))
  end

  # apsu#49: every read answers in the shape its schema names, the
  # client's types generated from them; a card of a waiting task names
  # what it waits on (sunna#144), a closed task its line (sunna#147), a
  # batch and a dropped task stand in the backlog, and a refusal carries
  # what it names as details (apsu#57).
  test "the queue's reads answer in their schemas", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    conn = ctx.conn
    h = ctx.account.id
    lily = "resident:#{ctx.lily.id}"
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "s", name: "S"}, ctx.lily_actor)
    post(conn, "/v1/household/queue/templates", legacy())

    open = fn slug ->
      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          h,
          %{
            project: "s",
            slug: slug,
            title: slug,
            outcome: "done",
            layers: [
              [%{name: "One", type: "draft", assignee: lily}],
              [%{name: "Two", type: "review", assignee: "witness:#{h}"}]
            ]
          },
          ctx.lily_actor
        )

      n
    end

    [a, b, c] = Enum.map(~w(a b c), open)

    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/tasks/#{b}/wait", %{on: a, reason: "after a"})
             |> json_response(200)

    assert %{"error" => %{"kind" => "sunna_queue_activity_wait_retired", "details" => details}} =
             conn
             |> post("/v1/household/queue/tasks/#{b}/activities/#{b}.1/block", %{
               reason: "after a",
               waits_on: a
             })
             |> json_response(422)

    assert details == %{"waits_on" => a}

    assert %{"error" => %{"site" => "sunna_queue_wait_self", "details" => %{"task" => ^b}}} =
             conn
             |> post("/v1/household/queue/tasks/#{b}/wait", %{on: b, reason: "itself"})
             |> json_response(422)

    :ok = Oneiroi.Sunna.queue_drop(h, c, "not now", Oneiroi.Actor.new(:witness, h))

    assert %{"number" => batch} =
             conn |> post("/v1/household/queue/batches", %{name: "B"}) |> json_response(200)

    assert %{"ok" => true} =
             conn
             |> put("/v1/household/queue/backlog", %{
               entries: [%{batch: batch, tasks: [b, a], open: true}]
             })
             |> json_response(200)

    get_json = fn path, params -> conn |> get(path, params) |> json_response(200) end

    sort = "/v1/household/queue/backlog/sort/#{batch}"
    proposal = get_json.(sort, %{})
    assert_schema(proposal, "QueueSortPreview", spec)
    assert %{"members" => [^b, ^a], "proposed" => [^a, ^b]} = proposal
    inputs = Map.take(proposal, ~w(members waits leftovers))
    assert %{"ok" => true} = conn |> put(sort, inputs) |> json_response(200)
    assert %{"error" => %{"meaning" => message}} = conn |> put(sort, inputs) |> json_response(422)
    assert message =~ "sorted by dependencies"
    assert message =~ h

    overview = get_json.("/v1/household/queue", %{})
    assert_schema(overview, "QueueOverview", spec)
    assert [_ | _] = overview["templates"]

    waiting = get_json.("/v1/household/queue/waiting", %{who: lily})
    assert_schema(waiting, "QueueWaiting", spec)

    assert %{"later" => [%{"task_waits" => [%{"number" => ^a}], "explanation" => words}]} =
             waiting

    assert words == "waits on task ##{a}"
    assert %{"ready" => [%{"explanation" => "backlog #1 · batch place 1 · layer 1"}]} = waiting

    assert [%{"closed" => "dropped: not now"}] =
             Enum.filter(overview["tasks"], &(&1["number"] == c))

    assert [_ | _] = waiting["owned"]

    cards = get_json.("/v1/household/queue/activities", %{who: "anyone"})
    assert [_ | _] = cards
    Enum.each(cards, &assert_schema(&1, "QueueCard", spec))

    page = get_json.("/v1/household/queue/tasks/#{b}", %{})
    assert_schema(page, "QueueTaskPage", spec)
    assert %{"waits_on" => [%{"number" => ^a, "reason" => "after a"}]} = page

    assert %{"waiting_tasks" => [%{"number" => ^b}]} =
             get_json.("/v1/household/queue/tasks/#{a}", %{})

    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/tasks/#{b}/unwait", %{on: a, note: "not after all"})
             |> json_response(200)

    assert %{"waits_on" => []} = get_json.("/v1/household/queue/tasks/#{b}", %{})

    backlog = get_json.("/v1/household/queue/backlog", %{})
    assert_schema(backlog, "QueueBacklog", spec)

    assert %{"entries" => [%{"kind" => "batch"}], "finished" => [%{"kind" => "task"}]} =
             backlog

    {:ok, _} = Oneiroi.Seshat.write(ctx.lily.id, "design/s.md", "S.", ctx.lily_actor)
    citation = "#{ctx.lily.slug}:design/s.md"
    :ok = Oneiroi.Sunna.queue_attach_document(h, a, citation, "source", ctx.lily_actor)

    refs = get_json.("/v1/household/queue/documents/tasks", %{citation: citation})
    assert [_ | _] = refs
    Enum.each(refs, &assert_schema(&1, "QueueTaskRef", spec))
    # Her own thread on it, so the context carries one.
    {:ok, _} =
      Oneiroi.Seshat.thread_post(Actor.new(:witness, h), ctx.lily.id, %{
        "doc" => "design/s.md",
        "title" => "On s",
        "content" => "A word."
      })

    context = get_json.("/v1/documents/context", %{citation: citation})
    assert %{"mine" => %{"replies" => _}} = context
    assert_schema(context, "DocumentContext", spec)
  end

  test "a stranger's household is not this one: they see their own empty queue, never this one's",
       ctx do
    :ok =
      Oneiroi.Sunna.queue_open_project(ctx.account.id, %{slug: "p", name: "P"}, ctx.lily_actor)

    stranger = Fixtures.account!()

    assert %{"projects" => []} =
             stranger |> signed_in() |> get("/v1/household/queue") |> json_response(200)

    # A refusal to someone outside the household names nothing of this
    # one's tasks (sunna#149): their own queue has no such task, and the
    # answer carries no details.
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.account.id,
        %{
          project: "p",
          slug: "secret",
          title: "A secret title",
          outcome: "x",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.lily.id}", artifact: "design"}]]
        },
        ctx.lily_actor
      )

    for {path, body} <- [
          {"/v1/household/queue/tasks/#{n}/wait", %{on: n, reason: "x"}},
          {"/v1/household/queue/tasks/#{n}/activities/#{n}.1/block", %{reason: "x", waits_on: 1}},
          {"/v1/household/queue/tasks/#{n}/activities/#{n}.1/take", %{}}
        ] do
      error = stranger |> signed_in() |> post(path, body) |> json_response(422)
      refute Map.has_key?(error["error"], "details")
      refute inspect(error) =~ "secret"
      refute inspect(error) =~ "design"
    end
  end

  # A doc-to-pr task brought to its build, handed off: `{n, move, named}`,
  # `move` posting a move and answering its JSON and status.
  defp to_the_build(ctx, slug) do
    conn = ctx.conn
    h = ctx.account.id
    scarlett = Actor.new(:resident, ctx.scarlett.id)
    post(conn, "/v1/household/queue/templates", legacy())
    post(conn, "/v1/household/queue/projects", %{slug: "m", name: "M"})
    {:ok, _} = Oneiroi.Seshat.write(ctx.lily.id, "design/#{slug}.md", "X.", ctx.lily_actor)

    %{"number" => n} =
      conn
      |> post("/v1/household/queue/tasks", %{
        project: "m",
        slug: slug,
        title: slug,
        outcome: "built",
        owner: "resident:#{ctx.lily.id}",
        template: "doc-to-pr",
        slots: %{"design" => "#{ctx.lily.slug}:design/#{slug}.md"}
      })
      |> json_response(200)

    accepted!(ctx, n)

    move = fn act, what, body ->
      r = post(conn, "/v1/household/queue/tasks/#{n}/activities/#{act}/#{what}", body)
      {r.status, Jason.decode!(r.resp_body)}
    end

    named = fn name ->
      %{layers: layers} = Oneiroi.Sunna.queue_task(h, n)
      Enum.find(List.flatten(layers), &(&1.name == name))
    end

    :ok = Oneiroi.Sunna.queue_finish(h, n, named.("Draft the design").act_id, %{}, ctx.lily_actor)

    {200, _} =
      move.(named.("Witness review").act_id, "decide", %{outcome: "approved", note: "ok"})

    :ok =
      Oneiroi.Sunna.queue_skip(h, n, named.("Share with the house").act_id, "no", ctx.lily_actor)

    peer = named.("Peer review")

    reviewer =
      if peer.assignee == "resident:#{ctx.scarlett.id}", do: scarlett, else: ctx.lily_actor

    :ok =
      Oneiroi.Brain.queue_decide(h, n, peer.act_id, %{outcome: "approved", note: "ok"}, reviewer)

    {200, _} = move.(named.("Build it").act_id, "hand_off", %{note: "letter"})
    {n, move, named}
  end

  # Task #12, 2026-12-04 (sunna#139, #140): its PR review named a design
  # document, was approved four times, and waited on a merge that never
  # comes. Now the approval is refused, naming the remedy, before anything
  # is recorded; the PR is attached from the activity; and attached to a
  # review approved and waiting, a merged PR settles it at once.
  test "a merge's review is of a pull request: refused without one, attached, settled", ctx do
    alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls

    h = ctx.account.id
    Pulls.put(77, %{"number" => 77, "head" => %{"sha" => "aaaa1111bbbb"}}, [])
    Pulls.put(78, %{"number" => 78, "merged" => true, "head" => %{"sha" => "eeee5555ffff"}}, [])
    on_exit(fn -> Pulls.clear() end)

    {n, move, named} = to_the_build(ctx, "twelve")
    doc = "#{ctx.lily.slug}:design/twelve.md"
    :ok = Oneiroi.Sunna.queue_fill_slot(h, n, "pr", doc, Actor.new(:witness, h))
    {200, _} = move.(named.("Build it").act_id, "finish", %{})
    review = named.("PR review").act_id

    assert {422, %{"error" => e}} =
             move.(review, "decide", %{outcome: "approved", note: "ship", pin: "abc1234"})

    assert %{"kind" => "sunna_queue_pr_required", "site" => "sunna_queue_decide_not_a_pr"} = e
    assert e["meaning"] =~ "#{review} lets a pull request merge, and #{doc} is not one: "
    assert e["remedy"] =~ "attach the PR first"
    assert %{status: "pending", awaiting_merge: false, approved_pin: nil} = named.("PR review")

    refute Enum.any?(
             Oneiroi.Sunna.queue_task(h, n).history,
             &(&1.act_id == review and &1.what == "decided")
           )

    # Something that is not a pull request is refused by name.
    assert {422, %{"error" => %{"site" => "sunna_queue_attach_pr_invalid"}}} =
             move.(review, "attach_pr", %{artifact: "lily:design/other.md"})

    assert {200, _} = move.(review, "attach_pr", %{artifact: "github:pr/77"})
    # The legacy spelling is stored in its full form (sunna#212).
    assert %{artifact: "github/SwaggerAllen/Oneiroi:pr/77"} = named.("PR review")

    expected = %{"scope" => "github/SwaggerAllen/Oneiroi", "kind" => "pr", "ref" => "77"}
    page = ctx.conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)
    step = page["layers"] |> List.flatten() |> Enum.find(&(&1["act_id"] == review))
    assert step["artifact_target"] == expected

    rows = ctx.conn |> get("/v1/household/queue/records", %{task: n}) |> json_response(200)
    assert_schema(rows, "QueueRecords", OneiroiWeb.ApiSpec.spec())

    targets =
      get_in(rows, [
        "tasks",
        Access.all(),
        "groups",
        Access.all(),
        "records",
        Access.all(),
        "target"
      ])

    assert expected in List.flatten(targets)

    # The same pull request in its other spellings is one target: nothing new.
    before = Oneiroi.Sunna.queue_task(h, n)

    for again <- [
          "github/SwaggerAllen/Oneiroi:pr/77",
          "https://github.com/SwaggerAllen/Oneiroi/pull/77"
        ],
        do: assert({200, _} = move.(review, "attach_pr", %{artifact: again}))

    assert Oneiroi.Sunna.queue_task(h, n) == before

    assert {200, _} =
             move.(review, "decide", %{outcome: "approved", note: "ship", pin: "aaaa1111bbbb"})

    assert %{status: "active", awaiting_merge: true, approved_pin: "aaaa1111bbbb"} =
             named.("PR review")

    # The right PR, merged already, attached to the waiting review: done.
    assert {200, _} = move.(review, "attach_pr", %{artifact: "github:pr/78"})

    assert %{status: "done", awaiting_merge: false, artifact: "github/SwaggerAllen/Oneiroi:pr/78"} =
             named.("PR review")

    assert %{task: %{status: "complete"}} = Oneiroi.Sunna.queue_task(h, n)
  end

  # sunna#141: the build's finish carries its PR to the review of its
  # merge; a result that is no PR finishes all the same and fills nothing.
  test "an implement finished with its pull request fills the merge review's slot", ctx do
    {n, move, named} = to_the_build(ctx, "carry")
    pr = "https://github.com/SwaggerAllen/Oneiroi/pull/90"
    stored = "github/SwaggerAllen/Oneiroi:pr/90"
    assert {200, _} = move.(named.("Build it").act_id, "finish", %{result: pr})
    assert %{artifact: ^stored, view: "ready"} = named.("PR review")
    assert %{status: "done", result: ^stored} = named.("Build it")
    _ = n

    {_n, move, named} = to_the_build(ctx, "nocarry")
    assert {200, _} = move.(named.("Build it").act_id, "finish", %{result: "lily:notes/x.md"})
    assert %{artifact: "slot:pr"} = named.("PR review")
    assert %{status: "done"} = named.("Build it")
  end

  # sunna#142: a refusal goes back to the review's throwback, reopening
  # it and resetting the review; a review without one goes back to the
  # activity named, and is refused by name only when none is.
  test "a refusal goes back to its throwback, or to the activity named", ctx do
    h = ctx.account.id
    {_n, move, named} = to_the_build(ctx, "back")
    pr = "https://github.com/SwaggerAllen/Oneiroi/pull/91"
    {200, _} = move.(named.("Build it").act_id, "finish", %{result: pr})
    review = named.("PR review").act_id

    assert {200, _} = move.(review, "decide", %{outcome: "declined", note: "not this"})
    assert %{status: "pending", view: "ready"} = named.("Build it")
    assert %{status: "pending", view: "waiting", approved_pin: nil} = named.("PR review")

    lily = "resident:#{ctx.lily.id}"
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "nb", name: "NB"}, ctx.lily_actor)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "nb",
          slug: "t",
          title: "T",
          outcome: "done",
          layers: [
            [%{name: "One", type: "draft", assignee: lily}],
            [%{name: "Two", type: "review", assignee: "witness:#{h}"}]
          ]
        },
        ctx.lily_actor
      )

    :ok = Oneiroi.Sunna.queue_finish(h, n, "#{n}.1", %{}, ctx.lily_actor)
    path = "/v1/household/queue/tasks/#{n}/activities/#{n}.2/decide"

    assert %{"error" => %{"site" => "sunna_queue_decide_return", "meaning" => meaning}} =
             ctx.conn |> post(path, %{outcome: "changes", note: "redo"}) |> json_response(422)

    assert meaning =~ "#{n}.2 has no throwback and none was named; it can go back to #{n}.1"

    assert %{"ok" => true} =
             ctx.conn
             |> post(path, %{outcome: "changes", note: "redo", return_to: "#{n}.1"})
             |> json_response(200)

    %{layers: [[one], [two]]} = Oneiroi.Sunna.queue_task(h, n)
    assert %{status: "pending", view: "ready"} = one
    assert %{status: "pending", view: "waiting"} = two
  end

  # Task #50: what Work's tabs read. Questions by type and task, oldest
  # first, answered apart (client#34); Records by slot with the picker
  # and the assignee filter (client#35); the waiting view's two groups
  # (sunna#191); a task page's counts (client#85). Each answer held to its
  # schema.
  test "Work's tabs: questions, records, the waiting view's groups and the task's counts",
       ctx do
    h = ctx.account.id
    spec = OneiroiWeb.ApiSpec.spec()
    lily = "resident:#{ctx.lily.id}"
    witness = "witness:#{ctx.account.id}"
    get_json = fn path, params -> ctx.conn |> get(path, params) |> json_response(200) end
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "w", name: "W"}, ctx.lily_actor)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "w",
          slug: "t",
          title: "T",
          outcome: "done",
          owner: lily,
          layers: [
            [%{type: "draft", assignee: lily, artifact: "lily:design/w.md", slot: "design"}],
            [%{type: "review", assignee: witness, artifact: "lily:design/w.md", slot: "design"}]
          ]
        },
        ctx.lily_actor
      )

    {:ok, q} =
      Oneiroi.Sunna.queue_add_question(
        h,
        n,
        %{asks: "#{n}.1", answerer: witness, decision: "Ship it?", lean: "Yes."},
        ctx.lily_actor
      )

    questions = get_json.("/v1/household/queue/questions", %{task: n, status: "open"})

    assert [%{"citation" => ^q, "answered_at" => nil, "open_for" => open_for}] = questions
    assert is_integer(open_for)
    Enum.each(questions, &assert_schema(&1, "QueueQuestionListed", spec))

    assert [] =
             get_json.("/v1/household/queue/activities", %{
               type: "question",
               task: n,
               view: "ready,active"
             })

    waiting = get_json.("/v1/household/queue/waiting", %{who: witness})
    assert_schema(waiting, "QueueWaiting", spec)

    assert %{"now" => [], "questions" => [%{"citation" => ^q}], "later" => [%{"until" => until}]} =
             waiting

    assert until == "task ##{n}'s layer 2 opens"

    page = get_json.("/v1/household/queue/tasks/#{n}", %{})
    assert_schema(page, "QueueTaskPage", spec)
    assert %{"counts" => %{"chat_unread" => 0, "open_questions" => 1}} = page

    records = get_json.("/v1/household/queue/records", %{task: n})
    assert_schema(records, "QueueRecords", spec)

    assert %{
             "tasks" => [
               %{
                 "number" => ^n,
                 "may_move" => true,
                 "groups" => [
                   %{
                     "group" => "proposal",
                     "records" => [
                       %{
                         "key" => "lily:design/w.md",
                         "matched_by" => [^lily],
                         "superseded" => [],
                         "target" => %{"scope" => "lily", "kind" => "design", "ref" => "w.md"}
                       }
                     ]
                   }
                 ]
               }
             ]
           } = records

    assert %{"tasks" => []} =
             get_json.("/v1/household/queue/records", %{task: n, who: witness})

    :ok = Oneiroi.Sunna.queue_answer_question(h, n, q, "Yes.", Actor.new(:witness, h))

    assert [%{"citation" => ^q, "answered_at" => at, "answer" => "Yes."}] =
             get_json.("/v1/household/queue/questions", %{answerer: witness, status: "answered"})

    assert is_binary(at)

    assert %{"counts" => %{"open_questions" => 0}} =
             get_json.("/v1/household/queue/tasks/#{n}", %{})
  end

  # Two signed sessions hold the same read. Deliver the second session's
  # requests only after the first save commits, without a timing dependency.
  test "a stale witness cannot undo a reorder or resume it before rereading", ctx do
    h = ctx.account.id
    resident = ctx.lily.id
    Fixtures.agreed!(resident, h)
    :ok = Oneiroi.Gaia.store_key(h, "sk-or-test", Actor.new(:witness, h))
    [a, b] = rehearsal_tasks(ctx, "draft", "resident:#{resident}", 2)
    other = signed_in(ctx.account)
    queue = "/v1/household/queue"
    backlog = queue <> "/backlog"

    assert %{"ok" => true} =
             ctx.conn |> post(queue <> "/pause", %{note: "editing"}) |> json_response(200)

    %{"revision" => old} = ctx.conn |> get(backlog) |> json_response(200)
    assert %{"revision" => ^old} = other |> get(backlog) |> json_response(200)

    entries = [%{task: b, open: true}, %{task: a, open: false}]
    ctx.conn |> put(backlog, %{entries: entries, revision: old}) |> json_response(200)

    assert %{"error" => %{"site" => "sunna_queue_stale_backlog"}} =
             other
             |> put(backlog, %{entries: Enum.reverse(entries), revision: old})
             |> json_response(422)

    assert %{"error" => %{"site" => "sunna_queue_stale_backlog"}} =
             other
             |> post(queue <> "/resume", %{note: "stale", revision: old})
             |> json_response(422)

    assert %{"paused" => true} = other |> get(queue) |> json_response(200)

    assert %{
             "revision" => current,
             "entries" => [%{"number" => ^b}, %{"number" => ^a, "open" => false}]
           } =
             other |> get(backlog) |> json_response(200)

    refute current == old

    other |> post(queue <> "/resume", %{note: "saved", revision: current}) |> json_response(200)
    assert %{"paused" => false} = ctx.conn |> get(queue) |> json_response(200)
    act = "#{b}.1"
    assert {:started, ^act} = Loop.check(resident)
  end

  test "closing a batch releases the same docs holders on the task page and scheduler", ctx do
    h = ctx.account.id
    resident = ctx.lily.id
    {:ok, _} = Oneiroi.Sunna.work_set_caps(resident, 1, 4, "four docs", Actor.new(:witness, h))
    [waiting | held] = rehearsal_tasks(ctx, "decision-transfer", "coder:#{resident}", 5)

    for n <- held do
      :ok = Oneiroi.Sunna.queue_hand_off(h, n, "#{n}.1", "letter", ctx.lily_actor)
    end

    queue = "/v1/household/queue"

    %{"number" => batch} =
      ctx.conn |> post(queue <> "/batches", %{name: "Docs"}) |> json_response(200)

    arrange = fn open ->
      %{"revision" => revision} = ctx.conn |> get(queue <> "/backlog") |> json_response(200)
      entries = [%{task: waiting, open: true}, %{batch: batch, tasks: held, open: open}]

      ctx.conn
      |> put(queue <> "/backlog", %{entries: entries, revision: revision})
      |> json_response(200)
    end

    step = fn n ->
      %{"layers" => [[activity]]} = ctx.conn |> get(queue <> "/tasks/#{n}") |> json_response(200)
      activity
    end

    holders = Enum.map(held, &"#{&1}.1")
    arrange.(true)
    assert %{"slot_wait" => %{"holders" => ^holders, "count" => 4}} = step.(waiting)
    assert is_nil(Loop.task_card(resident, waiting))
    arrange.(false)
    assert %{"slot_wait" => nil} = step.(waiting)
    act = "#{waiting}.1"
    assert %{act: ^act} = Loop.task_card(resident, waiting)
    assert Enum.all?(held, fn n -> step.(n)["handed_off"] end)
    arrange.(true)
    assert %{"slot_wait" => %{"holders" => ^holders}} = step.(waiting)
    assert is_nil(Loop.task_card(resident, waiting))
  end

  defp rehearsal_tasks(ctx, type, assignee, count) do
    h = ctx.account.id
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "p", name: "P"}, ctx.lily_actor)

    for i <- 1..count do
      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          h,
          %{
            project: "p",
            slug: "task-#{i}",
            title: "Task #{i}",
            outcome: "done",
            layers: [[%{name: "Work", type: type, assignee: assignee}]]
          },
          ctx.lily_actor
        )

      n
    end
  end

  # sunna#215: her Claude Code's step past its class's cap reads its slot
  # wait on the task page, among the cards and in her later group.
  test "a step waiting for a slot of her Claude Code's reads so in the queue's schemas", ctx do
    h = ctx.account.id
    spec = OneiroiWeb.ApiSpec.spec()
    cc = "coder:#{ctx.lily.id}"
    get_json = fn path, params -> ctx.conn |> get(path, params) |> json_response(200) end
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "c", name: "C"}, ctx.lily_actor)

    {:ok, _caps} =
      Oneiroi.Sunna.work_set_caps(ctx.lily.id, 1, 4, "one build", Actor.new(:witness, h))

    [held, n] =
      for slug <- ["held", "waits"] do
        {:ok, n} =
          Oneiroi.Fixtures.queue_open_task(
            h,
            %{
              project: "c",
              slug: slug,
              title: slug,
              outcome: "built",
              layers: [[%{type: "implement", assignee: cc}]]
            },
            ctx.lily_actor
          )

        n
      end

    :ok = Oneiroi.Sunna.queue_hand_off(h, held, "#{held}.1", "letter", ctx.lily_actor)

    # Both entries open: only a scheduled step competes for a slot
    # (sunna#265).
    :ok =
      Oneiroi.Sunna.queue_arrange(
        h,
        [%{"task" => held, "open" => true}, %{"task" => n, "open" => true}],
        Actor.new(:witness, h)
      )

    words = "waiting for a code slot (1 of 1)"

    page = get_json.("/v1/household/queue/tasks/#{n}", %{})
    assert_schema(page, "QueueTaskPage", spec)

    assert %{"layers" => [[%{"slot_wait" => %{"class" => "code", "words" => ^words}}]]} = page

    assert %{"layers" => [[%{"slot_wait" => nil}]]} =
             get_json.("/v1/household/queue/tasks/#{held}", %{})

    cards = get_json.("/v1/household/queue/activities", %{task: n})
    Enum.each(cards, &assert_schema(&1, "QueueCard", spec))
    assert [%{"slot_wait" => %{"count" => 1, "cap" => 1}, "explanation" => ^words}] = cards

    waiting = get_json.("/v1/household/queue/waiting", %{who: "resident:#{ctx.lily.id}"})
    assert_schema(waiting, "QueueWaiting", spec)
    refute Enum.any?(waiting["now"], &(&1["act"] == "#{n}.1"))

    assert %{"until" => "a code slot frees: " <> ^words} =
             Enum.find(waiting["later"], &(&1["act"] == "#{n}.1"))
  end

  test "the template reset's route takes the template to reset onto (sunna#205): a task with none put on one, a malformed name and an unknown one refused by name",
       ctx do
    conn = ctx.conn
    post(conn, "/v1/household/queue/templates", legacy())
    post(conn, "/v1/household/queue/projects", %{slug: "r", name: "R"})

    %{"number" => n} =
      conn
      |> post("/v1/household/queue/tasks", %{
        project: "r",
        slug: "bare",
        title: "Bare",
        outcome: "built",
        owner: "resident:#{ctx.lily.id}",
        layers: [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
      })
      |> json_response(200)

    accepted!(ctx, n)

    reset = fn body ->
      post(conn, "/v1/household/queue/tasks/#{n}/reset/template", body)
    end

    assert %{"error" => %{"kind" => "sunna_queue_reset_no_template"}} =
             reset.(%{}) |> json_response(422)

    for bad <- ["", 7, %{"name" => "doc-to-pr"}] do
      assert %{
               "error" => %{
                 "kind" => "sunna_queue_invalid",
                 "site" => "sunna_queue_reset_template_name",
                 "meaning" => "template must be a template's name" <> _
               }
             } = reset.(%{template: bad}) |> json_response(422)
    end

    assert %{
             "error" => %{
               "kind" => "sunna_queue_no_such_template",
               "site" => "sunna_queue_reset_template_absent",
               "meaning" => "the house has no template named nowhere" <> _
             }
           } = reset.(%{template: "nowhere"}) |> json_response(422)

    # Onto a template whose reviews differ from the task's: refused, naming
    # the gate act (sunna/queue#29).
    assert %{
             "error" => %{
               "kind" => "sunna_queue_gate_act_required",
               "site" => "sunna_queue_reset_gates"
             }
           } =
             reset.(%{template: "doc-to-pr", reason: "into the flow"}) |> json_response(422)

    post(conn, "/v1/household/queue/templates", %{
      name: "one-step",
      title: "One step",
      layers: [[%{name: "Draft", type: "draft", role: "author"}]]
    })

    assert %{"ok" => true} =
             reset.(%{template: "one-step", reason: "into the flow"}) |> json_response(200)

    page = conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())
    assert %{"template" => "one-step", "template_version" => 1} = page["task"]

    assert [%{"template" => "one-step", "template_before" => nil, "reason" => "into the flow"}] =
             page["resets"]
  end
end
