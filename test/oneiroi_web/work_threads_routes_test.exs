defmodule OneiroiWeb.WorkThreadsRoutesTest do
  @moduledoc """
  Work's threads over the API (seshat#128 to #130, seshat/turns#3): the task list
  held to `WorkThreads` (apsu#49), a post opening a task's work document
  thread, Work's unread and its own mark apart from the house's, the
  reply's note on a mention that reached nobody, and the document context listing each
  thread with its kind, held to `DocumentContext`.
  """
  # Sync: the thread and the queue must see the same log number (sunna/queue#49).
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.ReviewThreadWorker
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

  defp history(ctx) do
    page = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())
    page["history"]
  end

  defp thread(ctx) do
    ctx.conn
    |> get("/v1/household/read", %{path: Seshat.task_thread_path(ctx.n)})
    |> json_response(200)
  end

  test "2: reading both sources leaves the thread commit and the queue record alone", ctx do
    {:ok, _} =
      Seshat.household_reply(ctx.lily, Seshat.task_thread_path(ctx.n), %{"content" => "A post."})

    before = Oneiroi.Sunna.queue_task(ctx.h, ctx.n).history
    commit = Seshat.household_last_changed(ctx.andrew, Seshat.task_thread_path(ctx.n))
    assert is_binary(commit)

    for _ <- 1..2 do
      assert Enum.map(history(ctx), & &1["id"]) == Enum.map(before, & &1.id)
      assert %{"head" => ^commit, "replies" => [%{"body" => "A post." <> _}]} = thread(ctx)
    end

    assert Oneiroi.Sunna.queue_task(ctx.h, ctx.n).history == before
    assert Seshat.household_last_changed(ctx.andrew, Seshat.task_thread_path(ctx.n)) == commit
  end

  test "20: a dispatched review has the same number on the task page and its thread line", ctx do
    attrs = %{outcome: "approved", pin: "4e1c9a2", note: "Reviewed."}
    assert :ok = Service.decide(ctx.h, ctx.n, "#{ctx.n}.1", attrs, ctx.andrew)

    assert_enqueued([worker: ReviewThreadWorker], 2000)
    assert [job] = all_enqueued(worker: ReviewThreadWorker)
    assert :ok = perform_job(ReviewThreadWorker, job.args)

    assert %{"event_number" => number, "ordinal" => 0} =
             Enum.find(history(ctx), &(&1["what"] == "decided"))

    assert is_integer(number)
    key = "review:#{number}"
    assert %{"replies" => [%{"meta" => %{"line" => ^key}}]} = thread(ctx)
  end

  test "5: a repoint shows every step in fold order at a tied instant", ctx do
    alias Oneiroi.Sunna.Events.Queue.ArtifactRepointed
    alias Oneiroi.Sunna.Queue.Projector

    # Insert backwards by log number to distinguish the route's order
    # from the rows' surrogate ids.
    at = Clock.now()

    for n <- [9101, 9100] do
      event = %ArtifactRepointed{
        id: ctx.h,
        actor: Actor.platform(),
        at: at,
        task: ctx.n,
        act: "#{ctx.n}.1",
        acts: ["#{ctx.n}.3", "#{ctx.n}.4"],
        from: "a",
        to: "b"
      }

      :ok =
        Projector.handle(event, %{
          handler_name: "repoint-#{n}",
          event_number: n,
          stream_id: "task-#{ctx.h}-#{ctx.n}"
        })
    end

    assert for(
             %{"what" => "repointed"} = row <- history(ctx),
             do: {row["event_number"], row["ordinal"], row["act_id"]}
           ) ==
             for(n <- [9100, 9101], i <- [0, 1], do: {n, i, "#{ctx.n}.#{3 + i}"})
  end

  test "Work leaves an unopened thread with no unread posts out of seen", ctx do
    thread = Seshat.task_thread_path(ctx.n)
    {:ok, _} = Seshat.household_reply(ctx.lily, thread, %{"content" => "Before the baseline."})
    Clock.Fake.advance(60)
    read_work(ctx)
    Clock.Fake.advance(60)
    assert read_work(ctx) == %{"count" => 0, "threads" => %{}, "seen" => %{}}
  end

  test "Work returns the later baseline for an opened thread after mark-all-read", ctx do
    thread = Seshat.task_thread_path(ctx.n)
    subject = "work:#{ctx.h}"
    read_work(ctx)
    Clock.Fake.advance(60)
    at = DateTime.to_iso8601(Clock.now())

    assert ctx.conn
           |> put("/v1/unread", %{subject: subject, thread: thread, at: at})
           |> response(204)

    Clock.Fake.advance(60)
    later = DateTime.to_iso8601(Clock.now())
    assert ctx.conn |> put("/v1/unread", %{subject: subject, at: later}) |> response(204)

    marks = Gaia.seen(ctx.andrew.id, subject)
    Clock.Fake.advance(60)
    assert read_work(ctx) == %{"count" => 0, "threads" => %{}, "seen" => %{thread => later}}
    assert Gaia.seen(ctx.andrew.id, subject) == marks
  end

  defp read_work(ctx),
    do: ctx.conn |> get("/v1/unread") |> json_response(200) |> Map.fetch!("work")

  test "Work keeps an opened thread's mark with zero unread", ctx do
    thread = Seshat.task_thread_path(ctx.n)
    read_work(ctx)
    Clock.Fake.advance(60)
    at = DateTime.to_iso8601(Clock.now())

    assert ctx.conn
           |> put("/v1/unread", %{subject: "work:#{ctx.h}", thread: thread, at: at})
           |> response(204)

    opened = read_work(ctx)
    assert opened["count"] == 0
    assert opened["threads"] == %{}
    assert opened["seen"] == %{thread => at}

    assert %{"tasks" => [%{"thread" => %{"unread" => 0, "seen" => seen}}]} =
             ctx.conn |> get("/v1/household/work/threads", %{task: ctx.n}) |> json_response(200)

    assert {:ok, mark, _} = DateTime.from_iso8601(seen)
    assert DateTime.compare(mark, Clock.now()) == :eq
  end

  test "Work's threads, its unread and its own mark, apart from the house's", ctx do
    thread = Seshat.task_thread_path(ctx.n)
    spec = OneiroiWeb.ApiSpec.spec()

    # First looks set the baselines.
    baseline = DateTime.to_iso8601(Clock.now())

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

    # An unread post before the first opening counts from the baseline.
    assert %{
             "house" => %{"count" => 0},
             "work" => %{
               "count" => 1,
               "threads" => %{^thread => 1},
               "seen" => %{^thread => ^baseline}
             }
           } = ctx.conn |> get("/v1/unread") |> json_response(200)

    assert {:ok, seen, _} = DateTime.from_iso8601(task["thread"]["seen"])
    assert {:ok, first_look, _} = DateTime.from_iso8601(baseline)
    assert DateTime.compare(seen, first_look) == :eq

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
