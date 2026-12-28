defmodule OneiroiWeb.WorkThreadsRoutesTest do
  @moduledoc """
  Work's threads over the API (seshat#128 to #130, seshat/turns#3): the task list
  held to `WorkThreads` (apsu#49), a post opening a task's work document
  thread, Work's unread and its own mark apart from the house's, the
  reply's note on a mention that reached nobody, and the document context listing each
  thread with its kind, held to `DocumentContext`.
  """
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Queue.Service

  @plan "human/andrew/plan.md"

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    :ok = Gaia.name_witness(account.id, "Andrew", andrew)
    house = "nest#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    h = Gaia.household_of(andrew)
    lily = Fixtures.resident!(account)
    Fixtures.agreed!(lily.id, account.id)

    {:ok, _} =
      Seshat.household_post(andrew, %{
        "kind" => "human",
        "path" => @plan,
        "title" => "The plan",
        "content" => "Draft one."
      })

    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "plan",
          title: "The plan",
          outcome: "read",
          layers: [
            [
              %{
                name: "Read it",
                type: "review",
                assignee: "witness:#{account.id}",
                artifact: "house/#{house}:doc/#{@plan}"
              }
            ]
          ]
        },
        andrew
      )

    :ok = perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => h, "task" => n})
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)

    {:ok,
     conn: login(account),
     andrew: andrew,
     lily: Actor.new(:resident, lily.id),
     h: h,
     n: n,
     house: house}
  end

  test "Work's threads, its unread and its own mark, apart from the house's", ctx do
    thread = Seshat.task_thread_path(ctx.n)
    spec = OneiroiWeb.ApiSpec.spec()

    # First looks set the baselines.
    assert %{"house" => %{"count" => 0}, "work" => %{"count" => 0}} =
             ctx.conn |> get("/v1/unread") |> json_response(200)

    Clock.Fake.advance(60)
    {:ok, _} = Seshat.household_reply(ctx.lily, thread, %{"content" => "Under way."})

    # A post with task opens that task's work document thread.
    assert %{"path" => doc_thread, "thread_kind" => "work_doc", "task" => n} =
             ctx.conn
             |> post("/v1/household/posts", %{doc: @plan, task: ctx.n, content: "On it."})
             |> json_response(201)

    assert n == ctx.n

    assert %{"tasks" => [task]} =
             body =
             ctx.conn |> get("/v1/household/work/threads", %{task: ctx.n}) |> json_response(200)

    assert_schema(body, "WorkThreads", spec)
    assert %{"thread" => %{"path" => ^thread, "unread" => 1}, "doc_threads" => [doc]} = task
    assert %{"path" => ^doc_thread, "thread_kind" => "work_doc", "doc" => @plan} = doc

    assert %{"tasks" => [%{"number" => ^n}]} =
             ctx.conn |> get("/v1/household/work/threads", %{unread: "1"}) |> json_response(200)

    assert %{"tasks" => []} =
             ctx.conn
             |> get("/v1/household/work/threads", %{who: "resident:nobody"})
             |> json_response(200)

    assert %{"house" => %{"count" => 0}, "work" => %{"count" => 1, "threads" => %{^thread => 1}}} =
             ctx.conn |> get("/v1/unread") |> json_response(200)

    # The thread read carries its kind and each reply's.
    assert %{"thread_kind" => "task", "task" => ^n, "replies" => replies} =
             ctx.conn |> get("/v1/household/read", %{path: thread}) |> json_response(200)

    assert [%{"by_kind" => "resident"}, %{"by_kind" => "link", "link" => link}] = replies
    assert %{"thread" => ^doc_thread, "reply" => 0, "doc" => @plan, "author" => "Andrew"} = link

    # Work's mark, its own subject.
    at = DateTime.to_iso8601(Clock.now())

    assert ctx.conn
           |> put("/v1/unread", %{subject: "work:#{ctx.h}", thread: thread, at: at})
           |> response(204)

    assert %{"work" => %{"count" => 0}} = ctx.conn |> get("/v1/unread") |> json_response(200)

    assert ctx.conn
           |> put("/v1/unread", %{subject: "work:someone-else", thread: thread, at: at})
           |> response(422)

    # A mention there that reaches nobody: the reply says why
    # (seshat/turns#3).
    missing = n + 500

    assert %{"note" => "There is no task #" <> _} =
             ctx.conn
             |> post("/v1/household/replies", %{thread: thread, content: "@T#{missing}, see?"})
             |> json_response(201)

    # The document's context lists each thread on it with its kind.
    {:ok, %{path: house_thread}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "content" => "House talk."})

    context =
      ctx.conn
      |> get("/v1/documents/context", %{citation: "house/#{ctx.house}:doc/#{@plan}"})
      |> json_response(200)

    assert_schema(context, "DocumentContext", spec)

    assert Enum.sort_by(context["threads"], & &1["path"]) ==
             Enum.sort_by(
               [
                 %{
                   "path" => doc_thread,
                   "title" => "On The plan",
                   "thread_kind" => "work_doc",
                   "task" => n
                 },
                 %{
                   "path" => house_thread,
                   "title" => "On The plan",
                   "thread_kind" => "house",
                   "task" => nil
                 }
               ],
               & &1["path"]
             )
  end
end
