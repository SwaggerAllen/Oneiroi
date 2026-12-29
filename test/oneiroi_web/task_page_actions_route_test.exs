defmodule OneiroiWeb.TaskPageActionsRouteTest do
  @moduledoc """
  The action list through the routes that read it (sunna/queue#22,
  client#52, client#53): the task page's \`actions\` and the document
  context's \`review_actions\`, held to their schemas, give one review's
  decisions held by its open question in the same words, and the decide
  route refuses with exactly those words (screen:next-house's task page,
  examples 7 and 13). The queue tool's task read lists the same moves.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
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
      Fixtures.queue_open_task(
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

    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)

    {:ok, conn: login(account), andrew: andrew, lily: lily, h: h, n: n, house: house}
  end

  defp decisions(list),
    do:
      list
      |> Enum.filter(&(&1["action"] in ~w(approve changes declined waive)))
      |> Enum.map(&{&1["action"], &1["enabled"], Enum.map(&1["reasons"], fn r -> r["words"] end)})

  test "examples 7 and 13: the page, the document screen and the decide route say one thing",
       ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    act = "#{ctx.n}.1"
    page = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", spec)
    assert {"approve", true, []} in decisions(page["actions"]["steps"][act])

    {:ok, q} =
      Service.add_question(
        ctx.h,
        ctx.n,
        %{asks: act, answerer: "resident:#{ctx.lily.id}", decision: "Which?", lean: "This"},
        ctx.andrew
      )

    page = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", spec)
    held = decisions(page["actions"]["steps"][act])
    assert [_, _, _, _] = held

    for {_action, enabled, [words | _]} <- held do
      refute enabled
      assert words =~ q
    end

    context =
      ctx.conn
      |> get("/v1/documents/context", %{citation: "house/#{ctx.house}:doc/#{@plan}"})
      |> json_response(200)

    assert_schema(context, "DocumentContext", spec)
    assert decisions(context["review_actions"]) == held

    {_, _, [words | _]} = List.keyfind(held, "approve", 0)

    assert %{"error" => %{"meaning" => ^words}} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{ctx.n}/activities/#{act}/decide", %{
               outcome: "approved",
               pin: "abc1234",
               note: "fine"
             })
             |> json_response(422)

    # Her tool's read of the task names the same hold among her moves.
    {:ok, key} = Kumbukumbu.main_session(ctx.lily.id, ctx.h, ctx.andrew)

    turn = %{
      resident_id: ctx.lily.id,
      session_key: key,
      turn_ref: "t-actions",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.lily.id, "fake/model")
    }

    said = Tools.run("queue_task", Jason.encode!(%{task: ctx.n}), turn)
    assert said =~ "Your moves now:"
    assert said =~ "#{q}: answer"
  end

  test "a page read with no list says none: a stranger reads no task", ctx do
    stranger = Fixtures.account!()
    assert login(stranger) |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(404)
  end
end
