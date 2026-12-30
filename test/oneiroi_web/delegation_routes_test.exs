defmodule OneiroiWeb.DelegationRoutesTest do
  @moduledoc """
  A secondary's run on the wire (sunna#218): her primary coder's adapter
  token registers and ends it; any other principal is told she is not
  there; each refusal is a 409 naming its word. The adapter paths are
  RequirePrincipal's (contract §9.1).
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    andrew = Actor.new(:witness, account.id)
    me = Actor.new(:resident, lily.id)
    {:ok, primary} = AgathosDaimon.register_adapter(lily.id, "coder-claude-code", "brain", andrew)
    Clock.Fake.advance(60)
    {:ok, secondary} = AgathosDaimon.register_adapter(lily.id, "coder-codex", "brain", andrew)

    {:ok, key} =
      Kumbukumbu.open_adapter(lily.id, "coder-claude-code", [account.id], me,
        label: "lily-code",
        runtime: "claude-code"
      )

    h = account.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t1",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{lily.id}"}]]
        },
        me
      )

    :ok = Sunna.queue_hand_off(h, n, "#{n}.1", "letter", me)
    :ok = Sunna.queue_take(h, n, "#{n}.1", me)
    turn = Kumbukumbu.turn_ref()
    {:ok, %{lease: lease}} = Kumbukumbu.start_turn(lily.id, key, turn, me, %{})

    {:ok,
     account: account,
     lily: lily,
     primary: primary,
     secondary: secondary,
     step: "#{n}.1",
     lease: lease,
     turn: turn}
  end

  defp bearer(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  test "her primary's token registers a run and ends it, once", ctx do
    path = "/v1/residents/#{ctx.lily.id}/delegations"
    body = %{step: ctx.step, lease: ctx.lease, worktree: "/home/w/Oneiroi/lily-code/wt-a"}

    assert %{"delegation_id" => id, "runtime" => "codex", "running" => 1, "cap" => 4} =
             registered = ctx.primary |> bearer() |> post(path, body) |> json_response(201)

    assert %{"error" => %{"details" => %{"refusal" => "worktree_busy", "holder" => ^id}}} =
             ctx.primary |> bearer() |> post(path, body) |> json_response(409)

    ended = %{outcome: "done", model: "gpt-6.3-astra", brief: "b", final_message: "f"}

    assert %{"outcome" => "done", "letter" => "none", "fallback" => true} =
             first =
             ctx.primary |> bearer() |> post("#{path}/#{id}/end", ended) |> json_response(200)

    assert %{"outcome" => "done"} =
             repeat =
             ctx.primary
             |> bearer()
             |> post("#{path}/#{id}/end", %{outcome: "failed"})
             |> json_response(200)

    # Each answer is what its schema says (apsu#49).
    spec = OneiroiWeb.ApiSpec.spec()
    assert_schema(registered, "DelegationRegistered", spec)
    for body <- [first, repeat], do: assert_schema(body, "DelegationEnded", spec)

    # Her primary's token reads the roles too.
    assert %{"primary" => "claude-code", "running" => 0} =
             ctx.primary
             |> bearer()
             |> get("/v1/residents/#{ctx.lily.id}/coders")
             |> json_response(200)
  end

  test "the secondary's token and her witness are told she is not there", ctx do
    path = "/v1/residents/#{ctx.lily.id}/delegations"
    body = %{step: ctx.step, lease: ctx.lease, worktree: "/home/w/Oneiroi/lily-code/wt-a"}

    assert %{"error" => %{"kind" => "agathos_daimon_not_witnessed"}} =
             ctx.secondary |> bearer() |> post(path, body) |> json_response(404)

    assert %{"error" => %{"kind" => "agathos_daimon_not_witnessed"}} =
             ctx.account |> login() |> post(path, body) |> json_response(404)
  end

  test "a stale lease, its conversation ended, is refused with its word", ctx do
    :ok = Kumbukumbu.end_session(ctx.lily.id, key(ctx), "exit", Actor.new(:resident, ctx.lily.id))

    path = "/v1/residents/#{ctx.lily.id}/delegations"
    body = %{step: ctx.step, lease: ctx.lease, worktree: "/home/w/Oneiroi/lily-code/wt-a"}

    assert %{"error" => %{"details" => %{"refusal" => "stale_lease"}}} =
             ctx.primary |> bearer() |> post(path, body) |> json_response(409)
  end

  test "a step her primary takes over MCP from its turn is bound there, and the delegate path accepts it",
       ctx do
    me = Actor.new(:resident, ctx.lily.id)
    h = ctx.account.id
    Fixtures.agreed!(ctx.lily.id, h)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t2",
          title: "T2",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{ctx.lily.id}"}]]
        },
        me
      )

    act = "#{n}.1"
    assert Sunna.binding(h, n, act) == nil

    assert %{"result" => %{"isError" => false, "content" => [%{"text" => text}]}} =
             ctx.primary
             |> bearer()
             |> post("/mcp", %{
               jsonrpc: "2.0",
               id: 1,
               method: "tools/call",
               params: %{
                 name: "queue",
                 arguments: %{action: "move", move: "take", task: n, act: act, turn: ctx.turn}
               }
             })
             |> json_response(200)

    assert text =~ "take recorded"
    key = key(ctx)
    assert %{state: :live, session_key: ^key} = Sunna.binding(h, n, act)

    path = "/v1/residents/#{ctx.lily.id}/delegations"
    body = %{step: act, lease: ctx.lease, worktree: "/home/w/Oneiroi/lily-code/wt-b"}

    assert %{"session_key" => ^key} =
             ctx.primary |> bearer() |> post(path, body) |> json_response(201)
  end

  test "a take naming its conversation's closed turn is refused by name, never bound to another conversation's stale turn",
       ctx do
    me = Actor.new(:resident, ctx.lily.id)
    h = ctx.account.id
    Fixtures.agreed!(ctx.lily.id, h)
    a = key(ctx)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t3",
          title: "T3",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{ctx.lily.id}"}]]
        },
        me
      )

    act = "#{n}.1"
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.lily.id,
        a,
        ctx.turn,
        at,
        [%{role: :assistant, content: "done", sent_at: at, actor: me}],
        me
      )

    # A second conversation of hers starts a turn and never ends it: the
    # only turn open, which the old fallback would have bound the step to.
    Clock.Fake.advance(1)

    {:ok, b} =
      Kumbukumbu.open_adapter(ctx.lily.id, "coder-claude-code", [h], me,
        label: "elsewhere",
        runtime: "claude-code"
      )

    {:ok, _} = Kumbukumbu.start_turn(ctx.lily.id, b, Kumbukumbu.turn_ref(), me, %{})

    assert %{"result" => %{"isError" => true, "content" => [%{"text" => text}]}} =
             ctx.primary
             |> bearer()
             |> post("/mcp", %{
               jsonrpc: "2.0",
               id: 1,
               method: "tools/call",
               params: %{
                 name: "queue",
                 arguments: %{action: "move", move: "take", task: n, act: act, turn: ctx.turn}
               }
             })
             |> json_response(200)

    assert text ==
             "Not done: the turn this call names (#{ctx.turn}) has closed, and its conversation has no turn open now. The call ran on no other turn."

    assert Sunna.binding(h, n, act) == nil
  end

  test "a take naming its conversation's closed turn binds the step to that conversation's open turn",
       ctx do
    me = Actor.new(:resident, ctx.lily.id)
    h = ctx.account.id
    Fixtures.agreed!(ctx.lily.id, h)
    a = key(ctx)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t4",
          title: "T4",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{ctx.lily.id}"}]]
        },
        me
      )

    act = "#{n}.1"
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.lily.id,
        a,
        ctx.turn,
        at,
        [%{role: :assistant, content: "done", sent_at: at, actor: me}],
        me
      )

    next = Kumbukumbu.turn_ref()
    {:ok, _} = Kumbukumbu.start_turn(ctx.lily.id, a, next, me, %{})

    assert %{"result" => %{"isError" => false, "_meta" => %{"oneiroi/turn" => meta}}} =
             ctx.primary
             |> bearer()
             |> post("/mcp", %{
               jsonrpc: "2.0",
               id: 1,
               method: "tools/call",
               params: %{
                 name: "queue",
                 arguments: %{action: "move", move: "take", task: n, act: act, turn: ctx.turn}
               }
             })
             |> json_response(200)

    assert meta == %{"ref" => next, "rule" => "conversation"}
    assert %{state: :live, session_key: ^a} = Sunna.binding(h, n, act)
  end

  defp key(ctx) do
    [%{session_key: key}] = Kumbukumbu.open_coder_conversations(ctx.lily.id, "claude-code")
    key
  end
end
