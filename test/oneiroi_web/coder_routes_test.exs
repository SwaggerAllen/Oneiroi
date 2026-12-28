defmodule OneiroiWeb.CoderRoutesTest do
  @moduledoc """
  Her coders' roles on the wire (sunna#218): her witness reads, sets and
  clears a limit; a stranger reads nothing; bad values are refused naming
  the check. The task page shows a coder's step's binding (sunna#219), and
  a write naming the old spelling is read in its window (sunna#217). The
  card's settings per runtime (sunna#222): the witness's alone to set,
  read by her coder's token with its fallbacks, which the card shows
  until each is reported.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  # A task filed opens in triage (sunna/queue#6); these tests work its
  # steps, so it is recorded accepted where it stands.
  defp accepted!(ctx, n),
    do: {:ok, _} = Oneiroi.Sunna.queue_triage_accept_standing(ctx.account.id, n, "for the test")

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    andrew = Actor.new(:witness, account.id)
    {:ok, codex} = AgathosDaimon.register_adapter(lily.id, "coder-codex", "brain", andrew)
    Clock.Fake.advance(60)
    {:ok, _} = AgathosDaimon.register_adapter(lily.id, "coder-claude-code", "brain", andrew)
    {:ok, room} = AgathosDaimon.register_adapter(lily.id, "writing-room", "brain", andrew)

    {:ok, key} =
      Kumbukumbu.open_adapter(lily.id, "coder-codex", [account.id], Actor.new(:resident, lily.id),
        label: "lily-code",
        runtime: "codex"
      )

    {:ok, conn: login(account), account: account, lily: lily, key: key, codex: codex, room: room}
  end

  defp bearer(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp setting(body, runtime), do: Enum.find(body["settings"], &(&1["runtime"] == runtime))

  describe "the card's settings (sunna#222)" do
    test "never set, each runtime reads its defaults: Auto, its own models, Codex's network on",
         ctx do
      body = ctx.conn |> get("/v1/residents/#{ctx.lily.id}/coders") |> json_response(200)
      assert_schema(body, "Coders", OneiroiWeb.ApiSpec.spec())

      assert %{
               "permissions" => "auto",
               "primary_model" => nil,
               "secondary_model" => nil,
               "network" => true,
               "set_at" => nil,
               "last_read" => nil,
               "changed_since_read" => false,
               "fallbacks" => []
             } = setting(body, "codex")

      assert %{"permissions" => "auto", "network" => nil} = setting(body, "claude-code")
    end

    test "the witness sets one runtime's; a bad value is refused naming its field; a stranger and her coder set nothing",
         ctx do
      path = "/v1/residents/#{ctx.lily.id}/coders/settings/claude-code"

      set = %{
        permissions: "auto",
        primary_model: "opus",
        secondary_model: "sonnet",
        network: nil
      }

      body = ctx.conn |> put(path, set) |> json_response(200)
      assert_schema(body, "Coders", OneiroiWeb.ApiSpec.spec())

      assert %{"permissions" => "auto", "primary_model" => "opus", "changed_since_read" => true} =
               setting(body, "claude-code")

      assert %{"permissions" => "auto"} = setting(body, "codex")

      assert %{"error" => %{"kind" => "agathos_daimon_coder_settings_invalid"} = e} =
               ctx.conn |> put(path, %{set | permissions: "ask"}) |> json_response(422)

      assert %{"field" => "permissions", "named" => named} = e["details"]
      assert named =~ "ask" or named =~ "auto"

      assert %{"error" => %{"kind" => "agathos_daimon_coder_settings_invalid"}} =
               ctx.conn
               |> put(path, %{set | network: false})
               |> json_response(422)

      # The whole set: a save without the mode is refused, never taken as Auto.
      assert %{"error" => %{"details" => %{"field" => "permissions", "named" => missing}}} =
               ctx.conn |> put(path, Map.delete(set, :permissions)) |> json_response(422)

      assert missing =~ "missing"

      assert ctx.conn
             |> put("/v1/residents/#{ctx.lily.id}/coders/settings/cursor", set)
             |> json_response(422)

      stranger = login(Fixtures.account!())
      assert stranger |> put(path, set) |> json_response(404)
      assert (ctx.codex |> bearer() |> put(path, set)).status in [401, 403, 404]
    end

    test "her coder's token reads them, its fallbacks reported once and acknowledged; another adapter reads nothing",
         ctx do
      assert ctx.conn
             |> put("/v1/residents/#{ctx.lily.id}/coders/settings/codex", %{
               permissions: "auto",
               primary_model: "gpt-5.5-codex",
               secondary_model: nil,
               network: false
             })
             |> json_response(200)

      path = "/v1/residents/#{ctx.lily.id}/coders/settings/read"
      id = Ecto.UUID.generate()

      read = %{
        command: "launcher",
        runtime: "codex",
        fallbacks: [
          %{
            id: id,
            at: "2026-12-14T13:40:00Z",
            command: "launcher",
            runtime: "codex",
            used: "cache",
            reason: "unreachable",
            mode: "auto"
          },
          %{id: "bad", used: "nowhere"}
        ]
      }

      answer = ctx.codex |> bearer() |> post(path, read) |> json_response(200)
      assert_schema(answer, "CoderSettingsReadAnswer", OneiroiWeb.ApiSpec.spec())

      assert %{
               "settings" => %{
                 "codex" => %{
                   "permissions" => "auto",
                   "primary_model" => "gpt-5.5-codex",
                   "network" => false
                 },
                 "claude-code" => %{"permissions" => "auto"}
               },
               "acknowledged" => acknowledged
             } = answer

      assert Enum.sort(acknowledged) == Enum.sort([id, "bad"])

      # Reported twice (a retry after a lost answer), shown once.
      _ = ctx.codex |> bearer() |> post(path, read) |> json_response(200)

      body = ctx.conn |> get("/v1/residents/#{ctx.lily.id}/coders") |> json_response(200)
      assert_schema(body, "Coders", OneiroiWeb.ApiSpec.spec())

      assert %{
               "last_read" => %{"by" => "launcher"},
               "changed_since_read" => false,
               "fallbacks" => [
                 %{"id" => ^id, "used" => "cache", "reason" => "unreachable", "mode" => "auto"}
               ]
             } = setting(body, "codex")

      # Her writing room's token, a stranger, her witness: nothing read,
      # the refusal naming the check.
      assert (ctx.room |> bearer() |> post(path, read)).status in [401, 403, 404]
      assert (login(Fixtures.account!()) |> post(path, read)).status in [403, 404]

      assert %{"error" => %{"kind" => "agathos_daimon_coder_settings_not_her_coder"}} =
               ctx.conn |> post(path, read) |> json_response(404)

      assert %{"error" => %{"kind" => "agathos_daimon_coder_settings_invalid"}} =
               ctx.codex
               |> bearer()
               |> post(path, %{read | command: "shell"})
               |> json_response(422)
    end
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
    accepted!(ctx, n)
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
