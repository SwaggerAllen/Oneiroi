defmodule OneiroiWeb.TaskRoundsRouteTest do
  @moduledoc """
  The witness's read of the rounds running in a task's threads
  (seshat/turns#2), held to its named schema, `TaskRounds`, from which
  the client's type is generated (apsu#45): Work's Chat reads it to show
  a running round and its Stop.
  """
  use OneiroiWeb.ConnCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import OpenApiSpex.TestAssertions, only: [assert_schema: 3]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Wakes.TaskWakes

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "done",
          layers: [[%{type: "draft", assignee: "resident:#{id}"}]]
        },
        andrew
      )

    %{h: h, n: n, andrew: andrew, lily: id, conn: login(witness)}
  end

  test "answers the rounds running in the task's threads in the TaskRounds shape", ctx do
    none = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}/rounds") |> json_response(200)
    assert none == %{"rounds" => []}
    assert_schema(none, "TaskRounds", OneiroiWeb.ApiSpec.spec())

    thread = "threads/work-task-#{ctx.n}"

    assert {:ok, %{round: round_id}} =
             TaskWakes.post(ctx.h, ctx.n, %{
               poster: ctx.andrew,
               thread: thread,
               reply: 1,
               origin: "composer",
               text: "How is it going?"
             })

    body = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}/rounds") |> json_response(200)
    assert_schema(body, "TaskRounds", OneiroiWeb.ApiSpec.spec())

    assert %{"rounds" => [%{"thread" => ^thread, "round_id" => ^round_id, "pass" => 1} = r]} =
             body

    assert r["current"] == ctx.lily
    assert is_binary(r["started_at"])
  end

  test "a task that does not exist is refused by name", ctx do
    conn = get(ctx.conn, "/v1/household/queue/tasks/999999/rounds")
    assert json_response(conn, 404)["error"]["kind"] == "sunna_queue_no_such_task"
  end
end
