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
  alias Oneiroi.Brain.MergeWatchWorker
  alias Oneiroi.Fixtures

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

  defp signed_in(account) do
    login(account)
  end

  # design/document-threads.md §5, sunna#91: around one document, its
  # tasks and the review of it open for the caller; a task's documents,
  # attached by route.
  test "a document's context: its tasks, the review open for him, its documents", ctx do
    conn = ctx.conn
    citation = "#{ctx.lily.slug}:design/plan.md"
    post(conn, "/v1/household/queue/templates", %{name: "doc-to-pr", from: "doc-to-pr"})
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

    assert %{
             "tasks" => [%{"number" => ^n, "title" => "The plan"}],
             "review" => nil,
             "mine" => nil
           } =
             conn
             |> get("/v1/documents/context", %{citation: citation <> "@abc123"})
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
    alias Oneiroi.Brain.Pulls.Fake, as: Pulls

    Pulls.put(132, %{"number" => 132, "head" => %{"sha" => "feedface0123"}}, [])
    on_exit(fn -> Pulls.clear() end)

    context = fn citation ->
      ctx.conn |> get("/v1/documents/context", %{citation: citation}) |> json_response(200)
    end

    assert %{"revision" => "abc123"} = context.("lily:notes/x.md@abc123")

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
    alias Oneiroi.Brain.Pulls.Fake, as: Pulls

    conn = ctx.conn
    h = ctx.account.id
    scarlett = Actor.new(:resident, ctx.scarlett.id)
    pr = "https://github.com/SwaggerAllen/Oneiroi/pull/77"
    Pulls.put(77, %{"number" => 77, "head" => %{"sha" => "aaaa1111bbbb"}}, [])
    on_exit(fn -> Pulls.clear() end)

    post(conn, "/v1/household/queue/templates", %{name: "doc-to-pr", from: "doc-to-pr"})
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
    assert build.assignee == "claude-code:#{ctx.lily.id}"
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
      Oneiroi.Sunna.queue_open_task(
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

  test "set up, a task opened from doc-to-pr, its review decided, and his bell", ctx do
    conn = ctx.conn
    lily = "resident:#{ctx.lily.id}"

    assert %{"paused" => false, "members" => members, "starters" => [%{"name" => "doc-to-pr"}]} =
             conn |> get("/v1/household/queue") |> json_response(200)

    assert length(members) == 3

    assert %{"ok" => true} =
             conn
             |> post("/v1/household/queue/templates", %{name: "doc-to-pr", from: "doc-to-pr"})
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

    # Her redraft puts the review back on his bell, on her own (she owns the task).
    :ok = Oneiroi.Sunna.queue_finish(ctx.account.id, n, "#{n}.1", %{}, ctx.lily_actor)

    assert [%{"kind" => "activity", "ref" => ^review, "screen" => "queue"}] =
             conn
             |> get("/v1/residents/#{ctx.lily.id}/needs_you")
             |> json_response(200)
             |> Enum.filter(&(&1["kind"] == "activity"))

    assert [] =
             conn
             |> get("/v1/residents/#{ctx.scarlett.id}/needs_you")
             |> json_response(200)
             |> Enum.filter(&(&1["kind"] == "activity"))
  end

  # apsu#49: every read answers in the shape its schema names, the
  # client's types generated from them; a blocked card names its blocker,
  # a batch and a dropped task stand in the backlog.
  test "the queue's reads answer in their schemas", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    conn = ctx.conn
    h = ctx.account.id
    lily = "resident:#{ctx.lily.id}"
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "s", name: "S"}, ctx.lily_actor)
    post(conn, "/v1/household/queue/templates", %{name: "doc-to-pr", from: "doc-to-pr"})

    open = fn slug ->
      {:ok, n} =
        Oneiroi.Sunna.queue_open_task(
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
    :ok = Oneiroi.Sunna.queue_block(h, b, "#{b}.1", "after a", a, ctx.lily_actor)
    :ok = Oneiroi.Sunna.queue_drop(h, c, "not now", Oneiroi.Actor.new(:witness, h))

    assert %{"number" => batch} =
             conn |> post("/v1/household/queue/batches", %{name: "B"}) |> json_response(200)

    assert %{"ok" => true} =
             conn
             |> put("/v1/household/queue/backlog", %{
               entries: [%{batch: batch, tasks: [a, b], open: true}]
             })
             |> json_response(200)

    get_json = fn path, params -> conn |> get(path, params) |> json_response(200) end

    overview = get_json.("/v1/household/queue", %{})
    assert_schema(overview, "QueueOverview", spec)
    assert [_ | _] = overview["templates"]

    waiting = get_json.("/v1/household/queue/waiting", %{who: lily})
    assert_schema(waiting, "QueueWaiting", spec)

    assert %{"later" => [%{"blocker" => %{"number" => ^a, "next" => %{"gated" => false}}}]} =
             waiting

    assert [_ | _] = waiting["owned"]

    cards = get_json.("/v1/household/queue/activities", %{who: "anyone"})
    assert [_ | _] = cards
    Enum.each(cards, &assert_schema(&1, "QueueCard", spec))

    assert_schema(get_json.("/v1/household/queue/tasks/#{b}", %{}), "QueueTaskPage", spec)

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
  end
end
