defmodule OneiroiWeb.CoderRoutesTest do
  @moduledoc """
  Her coders' roles on the wire (sunna#218): her witness reads, sets and
  clears a limit; a stranger reads nothing; bad values are refused naming
  the check. The task page shows a coder's step's binding (sunna#219), and
  a write naming the old spelling is read in its window (sunna#217).
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = AgathosDaimon.register_adapter(lily.id, "coder-codex", "brain", andrew)
    Clock.Fake.advance(60)
    {:ok, _} = AgathosDaimon.register_adapter(lily.id, "coder-claude-code", "brain", andrew)

    {:ok, key} =
      Kumbukumbu.open_adapter(lily.id, "coder-codex", [account.id], Actor.new(:resident, lily.id),
        label: "lily-code",
        runtime: "codex"
      )

    {:ok, conn: login(account), account: account, lily: lily, key: key}
  end

  test "her witness reads the roles, never set: registration order", ctx do
    body = ctx.conn |> get("/v1/residents/#{ctx.lily.id}/coders") |> json_response(200)

    assert %{
             "primary" => "codex",
             "secondaries" => ["claude-code"],
             "fallback" => true,
             "cap" => 4,
             "set" => false,
             "attached" => ["codex"],
             "limited" => [],
             "running" => 0
           } = body

    assert_schema(body, "Coders", OneiroiWeb.ApiSpec.spec())
  end

  test "her witness sets them and clears a limit; bad values are refused", ctx do
    path = "/v1/residents/#{ctx.lily.id}/coders"
    roles = %{primary: "claude-code", secondaries: ["codex"], fallback: false, cap: 2}

    assert %{"primary" => "claude-code", "set" => true, "cap" => 2} =
             saved = ctx.conn |> put(path, roles) |> json_response(200)

    assert_schema(saved, "Coders", OneiroiWeb.ApiSpec.spec())

    assert %{"error" => %{"kind" => "agathos_daimon_coders_invalid"}} =
             ctx.conn |> put(path, %{roles | cap: 99}) |> json_response(422)

    :ok =
      AgathosDaimon.record_secondary_limited(
        ctx.lily.id,
        %{runtime: "codex", reset: nil},
        Actor.platform()
      )

    assert %{"limited" => [%{"runtime" => "codex", "reset" => nil}]} =
             limited = ctx.conn |> get(path) |> json_response(200)

    assert %{"limited" => []} =
             cleared =
             ctx.conn |> post(path <> "/clear-limit", %{runtime: "codex"}) |> json_response(200)

    # Each answer is what its schema says, a limited secondary included (apsu#49).
    spec = OneiroiWeb.ApiSpec.spec()
    for body <- [limited, cleared], do: assert_schema(body, "Coders", spec)
  end

  test "a stranger reads and sets nothing", ctx do
    stranger = login(Fixtures.account!())
    path = "/v1/residents/#{ctx.lily.id}/coders"

    assert %{"error" => %{"kind" => "agathos_daimon_not_witnessed"}} =
             stranger |> get(path) |> json_response(404)

    assert stranger
           |> put(path, %{primary: "codex", secondaries: [], fallback: true, cap: 4})
           |> json_response(404)
  end

  test "the task page shows the step's binding; a write in the window reads the old spelling",
       ctx do
    conn = ctx.conn
    post(conn, "/v1/household/queue/projects", %{slug: "p", name: "P"})

    # The old spelling, in its window: stored as coder:<id>, with the line.
    opened =
      post(conn, "/v1/household/queue/tasks", %{
        project: "p",
        slug: "t1",
        title: "T",
        outcome: "built",
        layers: [[%{name: "Build", type: "implement", assignee: "claude-code:#{ctx.lily.id}"}]]
      })

    assert %{"number" => n} = json_response(opened, 200)
    assert [line] = get_resp_header(opened, "oneiroi-deprecation")
    assert line =~ "coder:<id>"

    moved = post(conn, "/v1/household/queue/tasks/#{n}/activities/#{n}.1/hand_off", %{note: "go"})
    assert moved.status in [200, 204]

    page = conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())
    [[step]] = page["layers"]
    assert step["assignee"] == "coder:#{ctx.lily.id}"
    assert %{"state" => "live", "runtime" => "codex", "session_key" => key} = step["binding"]
    assert key == ctx.key
    assert step["binding"]["words"] =~ "not yet read"
    assert step["delegations"] == []
  end
end
