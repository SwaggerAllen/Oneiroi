defmodule OneiroiWeb.WaitingOnInputRoutesTest do
  @moduledoc """
  Waiting on input over the witness's routes (sunna/queue#48, client#61):
  the overview's tasks and the task's page carry each task's entries from
  the one read, and the overview counts the tasks waiting, Work's header
  count; answered, both clear.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    h = account.id
    andrew = Actor.new(:witness, h)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, andrew)
    {:ok, conn: login(account), h: h, lily: lily, andrew: andrew}
  end

  defp task(ctx, slug) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.andrew
      )

    n
  end

  test "the overview and the task page say what waits on whom, and the count clears once answered",
       ctx do
    her = Actor.new(:resident, ctx.lily.id)
    rests = task(ctx, "rests")
    marked = task(ctx, "marked")
    plain = task(ctx, "plain")
    act = "#{rests}.1"
    :ok = Sunna.queue_take(ctx.h, rests, act, her)

    {:ok, _q} =
      Sunna.queue_add_question(
        ctx.h,
        rests,
        %{asks: act, decision: "Which?", lean: "This one.", answerer: "witness:#{ctx.h}"},
        her
      )

    assert {:ok, :rested} = Queue.rest_step(ctx.h, rests, act, "run-1")

    assert {:ok, _} =
             Sunna.queue_action(
               ctx.h,
               "mark",
               %{"task" => marked, "question" => "Still?"},
               ctx.andrew
             )

    q = get(ctx.conn, "/v1/household/queue") |> json_response(200)
    assert_schema(q, "QueueOverview", OneiroiWeb.ApiSpec.spec())
    assert %{"waiting_on_input" => %{"count" => 2, "tasks" => waiting}} = q
    assert Enum.sort(waiting) == Enum.sort([rests, marked])
    by = Map.new(q["tasks"], &{&1["number"], &1["input"]})
    who = "witness:#{ctx.h}"
    question = "#{act}/q1"

    assert [%{"kind" => "question", "act" => ^act, "question" => ^question, "who" => ^who}] =
             by[rests]

    assert [%{"kind" => "mark", "who" => ^who}] = by[marked]
    assert by[plain] == []

    page = get(ctx.conn, "/v1/household/queue/tasks/#{rests}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())
    assert [%{"kind" => "question"}] = page["task"]["input"]

    :ok = Sunna.queue_answer_question(ctx.h, rests, question, "This one.", ctx.andrew)

    assert %{"waiting_on_input" => %{"count" => 1, "tasks" => [^marked]}} =
             get(ctx.conn, "/v1/household/queue") |> json_response(200)

    assert [] =
             get(ctx.conn, "/v1/household/queue/tasks/#{rests}")
             |> json_response(200)
             |> get_in(["task", "input"])
  end
end
