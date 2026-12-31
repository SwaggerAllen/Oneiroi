defmodule OneiroiWeb.OpsPullTasksRoutesTest do
  @moduledoc """
  apsu#100: the house tasks holding each pull request, for the release
  pull request's changelog. The operator's read (an ops token reads it,
  apsu#30), and nobody else's; each citation answered in the order
  asked, with the tasks' numbers and titles and nothing more, whichever
  step holds it: a review naming it from the start, or one it was
  attached to later (sunna#139).
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Queue.Service

  @repo "github/SwaggerAllen/Oneiroi"

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    founder = Fixtures.account!()
    assert Oneiroi.Gaia.operator?(founder.id)
    op = Actor.new(:witness, founder.id)
    {:ok, op_token, _} = Oneiroi.Gaia.issue_token(founder.id, "t", op)

    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    {:ok, w_token, _} = Oneiroi.Gaia.issue_token(witness.id, "t", Actor.new(:witness, witness.id))
    h = witness.id
    l = Actor.new(:resident, lily.id)
    :ok = Service.open_project(h, %{slug: "p", name: "P"}, l)

    %{
      op: op_token,
      witness: w_token,
      h: h,
      l: l,
      w: Actor.new(:witness, witness.id),
      a_w: "witness:#{witness.id}"
    }
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp task(ctx, title, review) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: title,
          outcome: "the private outcome #{title}",
          layers: [
            [%{name: "Write", type: "draft", assignee: ctx.a_w}],
            [
              Map.merge(
                %{
                  name: "PR review",
                  type: "review",
                  slot: "pr",
                  assignee: ctx.a_w,
                  destination: "staging",
                  action: "merge"
                },
                review
              )
            ]
          ]
        },
        ctx.l
      )

    n
  end

  defp tasks(token, prs),
    do: token |> as() |> get("/v1/ops/pulls/tasks?prs=" <> URI.encode_www_form(prs))

  test "each pull request with the house tasks holding it, numbers and titles alone, in the order asked",
       ctx do
    # Each spelling a step may hold: the legacy form, an address
    # attached later (sunna#139), the full form in another case.
    first = task(ctx, "Event memory", %{artifact: "github:pr/9001"})
    second = task(ctx, "Answer length", %{})

    :ok =
      Service.attach_pr(
        ctx.h,
        second,
        "#{second}.2",
        "https://github.com/SwaggerAllen/Oneiroi/pull/9002",
        "abc1234",
        ctx.w
      )

    third = task(ctx, "Also event memory", %{artifact: "github/swaggerallen/oneiroi:pr/9001"})
    # Another repository's pull request of the same number is not this one.
    task(ctx, "Elsewhere", %{artifact: "github/SwaggerAllen/Lily:pr/9002"})

    body =
      ctx.op
      |> tasks(
        "https://github.com/SwaggerAllen/Oneiroi/pull/9002, #{@repo}:pr/9001,github:pr/9003"
      )
      |> json_response(200)

    assert body == %{
             "pulls" => [
               %{
                 "pr" => "#{@repo}:pr/9002",
                 "tasks" => [%{"task" => second, "title" => "Answer length"}]
               },
               %{
                 "pr" => "#{@repo}:pr/9001",
                 "tasks" => [
                   %{"task" => first, "title" => "Event memory"},
                   %{"task" => third, "title" => "Also event memory"}
                 ]
               },
               %{"pr" => "#{@repo}:pr/9003", "tasks" => []}
             ]
           }

    refute inspect(body) =~ "private outcome"
  end

  test "an ops token reads it; a witness is refused, and so is no token", ctx do
    task(ctx, "Held", %{artifact: "github:pr/9010"})

    assert %{"token" => ops} =
             ctx.op
             |> as()
             |> post("/v1/tokens", %{label: "changelog", scope: "ops"})
             |> json_response(201)

    assert %{"pulls" => [%{"tasks" => [%{"title" => "Held"}]}]} =
             ops |> tasks("github:pr/9010") |> json_response(200)

    assert %{"error" => %{"kind" => "not_an_operator"}} =
             ctx.witness |> tasks("github:pr/9010") |> json_response(403)

    assert build_conn() |> get("/v1/ops/pulls/tasks?prs=github:pr/9010") |> json_response(401)
  end

  test "a citation that names no pull request, none at all, or too many is refused by name",
       ctx do
    for prs <- ["lily:design/x.md", "", " , ", Enum.map_join(1..301, ",", &"github:pr/#{&1}")] do
      assert %{"error" => %{"kind" => "ops_pull_citation_invalid"}} =
               ctx.op |> tasks(prs) |> json_response(422)
    end

    assert %{"error" => %{"kind" => "ops_pull_citation_invalid"}} =
             ctx.op |> as() |> get("/v1/ops/pulls/tasks") |> json_response(422)
  end
end
