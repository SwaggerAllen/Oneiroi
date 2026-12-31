defmodule OneiroiWeb.TriagePriorityRoutesTest do
  @moduledoc """
  Priority in triage over the witness's routes (sunna/queue#46,
  sunna/backlog#12, client#59, client#60): the triage read carries each
  task's priority and whether he may set it, the task page carries the
  same offer, and the accept route sets the priority with the accept.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    h = account.id
    andrew = Actor.new(:witness, h)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, andrew)
    {:ok, batch} = Sunna.queue_make_batch(h, "twelve", andrew)
    {:ok, conn: login(account), h: h, lily: lily, batch: batch}
  end

  defp file(ctx, slug) do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.lily.id}"}]],
          filing: %{conversation: "k-work", surface: "work"}
        },
        Actor.new(:resident, ctx.lily.id)
      )

    n
  end

  test "Triage's card and the task's page carry the priority and its offer; the accept sets it",
       ctx do
    f = file(ctx, "f")
    g = file(ctx, "g")

    assert %{"open" => open} = get(ctx.conn, "/v1/household/queue/triage") |> json_response(200)

    assert [%{"priority" => nil, "actions" => %{"priority" => nil}}] =
             Enum.filter(open, &(&1["number"] == f))

    page = get(ctx.conn, "/v1/household/queue/tasks/#{f}") |> json_response(200)
    assert %{"priority" => %{"offered" => true, "reason" => nil}} = page
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())

    refused =
      post(ctx.conn, "/v1/household/queue/triage/accept", %{
        tasks: [f],
        batch: ctx.batch,
        labels: ["bug"],
        priority: "9"
      })
      |> json_response(200)

    assert %{"results" => [%{"task" => ^f, "ok" => false, "error" => why}]} = refused
    assert why =~ "Priority is 1 (Now)"

    assert %{"results" => [%{"ok" => true}, %{"ok" => true}]} =
             post(ctx.conn, "/v1/household/queue/triage/accept", %{
               tasks: [f, g],
               batch: ctx.batch,
               labels: ["bug"],
               priority: 2
             })
             |> json_response(200)

    for n <- [f, g] do
      assert %{"task" => %{"priority" => 2, "status" => "open"}} =
               get(ctx.conn, "/v1/household/queue/tasks/#{n}") |> json_response(200)
    end
  end
end
