defmodule OneiroiWeb.RunnerRoutesTest do
  @moduledoc """
  The runner, built (brain#154 to #160): her witness sets her runtime,
  each refusal named; a turn of hers is leased to her runner, started
  with the context the platform's model would be sent (the parity test),
  told, completed and captured into her conversation, priced at the
  catalog's API price on the ledger under runtime `runner`; her two
  offline settings; a lapsed lease puts the turn back and too many fail
  it; a rate limit, a model the backend cannot run and her witness's Stop
  each end as their decision says; MCP calls land on the held turn.
  """
  # Sync: her session's turn runs on its own process and waits on the
  # one board the platform has.
  use OneiroiWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Runner
  alias Oneiroi.Brain.Runner.Board
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Catalog.Row
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Store.Usage
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @opus "anthropic/claude-opus-4.5"

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", witness)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, witness)
    # Her witness's key, for the turns that fall back to the platform.
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    Fake.clear()
    :ok = PubSub.subscribe(:brain, :session)

    {:ok, id: resident.id, token: token, witness: witness, key: key}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)
  defp base(ctx), do: "/v1/residents/#{ctx.id}"

  defp priced!(model, input, output) do
    Scope.platform(fn ->
      Repo.insert!(%Row{
        model_id: model,
        name: model,
        input_nanos: input,
        output_nanos: output,
        tools: true,
        fetched_at: Clock.now()
      })
    end)
  end

  # Her model pinned and priced, her runtime set, her runner's token.
  defp on_runner(ctx, offline) do
    priced!(@opus, 5, 25)
    :ok = AgathosDaimon.pin_model(ctx.id, @opus, "witness", ctx.witness)

    put(as(ctx.token), base(ctx) <> "/runtime", %{runtime: "runner", offline: offline})
    |> json_response(200)

    {:ok, runner} = AgathosDaimon.register_adapter(ctx.id, "runner", "runner", ctx.witness)
    Map.put(ctx, :runner, runner)
  end

  defp beat(ctx),
    do:
      post(as(ctx.runner), base(ctx) <> "/runner/heartbeat", %{backend: "claude-code"})
      |> json_response(200)

  defp leased(ctx) do
    conn = get(as(ctx.runner), base(ctx) <> "/runner/next?wait=5")
    json_response(conn, 200)
  end

  describe "her runtime (brain#154)" do
    test "her witness reads and sets it; each refusal names its check", ctx do
      runtime = get(as(ctx.token), base(ctx) <> "/runtime") |> json_response(200)

      assert %{
               "runtime" => "platform",
               "backend" => "claude-code",
               "offline" => "dont_accept",
               "eligible" => %{"runner" => false, "reason" => reason},
               "runner" => %{"online" => false, "held" => 0}
             } = runtime

      assert reason =~ "not an Anthropic model"

      refused = put(as(ctx.token), base(ctx) <> "/runtime", %{runtime: "runner"})

      assert %{"error" => %{"kind" => "brain_runner_model_not_anthropic"}} =
               json_response(refused, 422)

      priced!(@opus, 5, 25)
      :ok = AgathosDaimon.pin_model(ctx.id, @opus, "witness", ctx.witness)

      assert %{"runtime" => "runner", "offline" => "fall_back", "eligible" => %{"runner" => true}} =
               put(as(ctx.token), base(ctx) <> "/runtime", %{
                 runtime: "runner",
                 offline: "fall_back"
               })
               |> json_response(200)

      for {body, kind} <- [
            {%{runtime: "runner", backend: "codex"}, "brain_runner_backend_unbuilt"},
            {%{runtime: "runner", offline: "hold"}, "brain_runner_setting_invalid"},
            {%{runtime: "elsewhere"}, "brain_runner_setting_invalid"}
          ] do
        conn = put(as(ctx.token), base(ctx) <> "/runtime", body)
        assert %{"error" => %{"kind" => ^kind}} = json_response(conn, 422), inspect(body)
      end
    end

    test "a floating pin runs as the newest version of its family the catalog lists (brain#160)",
         ctx do
      priced!("anthropic/claude-opus-4.1", 3, 15)
      priced!("anthropic/claude-opus-4.5", 5, 25)
      priced!("anthropic/claude-sonnet-9", 1, 1)

      assert {:ok, %{model: "anthropic/claude-opus-4.5", backend_model: "claude-opus-4-5"}} =
               Runner.Models.resolve("~anthropic/claude-opus-latest", "claude-code")

      assert {:error, %{kind: :brain_runner_model_unresolved}} =
               Runner.Models.resolve("~anthropic/claude-haiku-latest", "claude-code")

      assert {:error, %{kind: :brain_runner_model_unpriced}} =
               Runner.Models.resolve("anthropic/claude-opus-3", "claude-code")
    end

    test "nobody but her witness reads or sets it", ctx do
      other = Fixtures.account!()

      {:ok, stranger, _} =
        Oneiroi.Gaia.issue_token(other.id, "t", Actor.new(:witness, other.id))

      assert get(as(stranger), base(ctx) <> "/runtime") |> response(404)
    end
  end

  describe "a turn on her runner" do
    test "is leased, started, told, completed and captured, priced on the ledger as `runner`",
         ctx do
      ctx = on_runner(ctx, "dont_accept")
      id = ctx.id
      assert %{"every_seconds" => 30, "runtime" => "runner"} = beat(ctx)

      assert {:ok, %{state: "running"}} =
               Brain.submit(id, ctx.key, "hello", ctx.witness, "ref-runner-0001")

      assert %{
               "turn_ref" => "ref-runner-0001",
               "kind" => "chat",
               "purpose" => "chat",
               "session_key" => key,
               "model" => @opus,
               "backend_model" => "claude-opus-4-5",
               "lease_expires_at" => _
             } = leased(ctx)

      assert key == ctx.key

      started = post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-runner-0001/start")

      assert %{"system" => system, "opening" => [%{"text" => "hello", "at" => _}]} =
               json_response(started, 200)

      assert system =~ "Lily"
      assert_receive {:oneiroi, _, {^id, _, {:turn_started, "ref-runner-0001"}}, _}, 5_000

      assert post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-runner-0001/status", %{
               state: "tool",
               tool: "bookmark_list"
             })
             |> response(204)

      assert_receive {:oneiroi, _, {^id, _, {:status, "ref-runner-0001", "tool", _}}, _}, 5_000

      # A tool call through MCP lands on the turn it holds, and is
      # captured with it.
      mcp =
        post(as(ctx.runner), "/mcp", %{
          jsonrpc: "2.0",
          id: 1,
          method: "tools/call",
          params: %{name: "bookmark_list", arguments: %{}}
        })

      assert %{"result" => %{"_meta" => %{"oneiroi/turn" => %{"ref" => "ref-runner-0001"}}}} =
               json_response(mcp, 200)

      assert post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-runner-0001/complete", %{
               reply: "Hello back.",
               usage: %{input_tokens: 1000, output_tokens: 200, duration_ms: 4000}
             })
             |> response(204)

      assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-runner-0001", captured}}, _}, 5_000

      assert Enum.any?(
               captured.messages,
               &(&1.role == :assistant and &1.content == "Hello back.")
             )

      assert Enum.any?(captured.messages, &(&1.role == :tool and &1.content =~ "bookmark_list("))

      # Priced at the catalog's API price, counted, runtime `runner`.
      assert [%{model: @opus, cost_nanos: 10_000, runtime: "runner", estimated: true}] =
               Scope.resident(id, fn ->
                 Repo.all(from(u in Usage, where: u.runtime == "runner"))
               end)

      # Ended: the turn is the board's no more.
      conn =
        post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-runner-0001/status", %{
          state: "thinking"
        })

      assert %{"error" => %{"kind" => "brain_runner_no_such_turn"}} = json_response(conn, 404)
    end

    test "her texts between tool rounds are each their own message; the reply alone closes the turn (brain#159)",
         ctx do
      ctx = on_runner(ctx, "dont_accept")
      id = ctx.id
      beat(ctx)
      {:ok, _} = Brain.submit(id, ctx.key, "hello", ctx.witness, "ref-said-00001")
      leased(ctx)

      post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-said-00001/start")
      |> json_response(200)

      assert post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-said-00001/complete", %{
               reply: "Hello back.",
               said: ["Let me look first.", "  ", "Still reading."]
             })
             |> response(204)

      assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-said-00001", captured}}, _}, 5_000

      assert ["Let me look first.", "Still reading.", "Hello back."] =
               for(m <- captured.messages, m.role == :assistant, do: m.content)

      assert List.last(captured.messages).content == "Hello back."
      assert Kumbukumbu.closing_message({:ok, captured}) == "Hello back."
    end

    test "the runner is given the context the platform's model is sent, byte for byte (parity)",
         ctx do
      ctx = on_runner(ctx, "fall_back")
      id = ctx.id
      beat(ctx)
      test = self()

      Fake.script(
        fn request ->
          send(test, {:sent, request.messages})
          {:ok, "From the platform."}
        end,
        for: id
      )

      {:ok, _} = Brain.submit(id, ctx.key, "the same turn", ctx.witness, "ref-parity-001")
      leased(ctx)

      context =
        post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-parity-001/start")
        |> json_response(200)

      # The same opened turn sent to the platform's model: a rate limit
      # under fall_back.
      assert %{"outcome" => "fell_back"} =
               post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-parity-001/failed", %{
                 reason: "rate_limited",
                 reset_at: DateTime.to_iso8601(DateTime.add(Clock.now(), 600))
               })
               |> json_response(200)

      assert_receive {:sent, messages}, 5_000
      {before, opening} = Enum.split(messages, -length(context["opening"]))
      assert Runner.render(before) == context["system"]

      assert Enum.map(opening, &to_string(&1.content)) ==
               Enum.map(context["opening"], & &1["text"])

      assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-parity-001", _}}, _}, 5_000
    end
  end

  describe "while her runner is away (brain#158)" do
    test "dont_accept refuses the witness's message by name; heard again, it is taken", ctx do
      ctx = on_runner(ctx, "dont_accept")

      assert {:error, %{kind: :brain_runner_offline}} =
               Brain.submit(ctx.id, ctx.key, "anyone there?", ctx.witness, "ref-offline-001")

      beat(ctx)

      assert {:ok, %{state: "running"}} =
               Brain.submit(ctx.id, ctx.key, "anyone there?", ctx.witness, "ref-offline-001")

      assert %{"turn_ref" => "ref-offline-001"} = leased(ctx)
      :ok = Brain.stop(ctx.id, ctx.key, :witness)
      id = ctx.id
      assert_receive {:oneiroi, _, {^id, _, {:stopped, "ref-offline-001", :witness}}, _}, 5_000
    end

    test "fall_back runs her turn on the platform's API", ctx do
      ctx = on_runner(ctx, "fall_back")
      id = ctx.id
      Fake.reply("From the platform.", for: id)

      assert {:ok, _} = Brain.submit(id, ctx.key, "hello", ctx.witness, "ref-fallback-01")
      assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-fallback-01", captured}}, _}, 5_000
      assert Enum.any?(captured.messages, &(&1.content == "From the platform."))
    end

    test "a rate limit under dont_accept holds the turn until it resets, and refuses messages meanwhile",
         ctx do
      ctx = on_runner(ctx, "dont_accept")
      beat(ctx)
      {:ok, _} = Brain.submit(ctx.id, ctx.key, "hello", ctx.witness, "ref-limited-001")
      leased(ctx)
      reset = DateTime.add(Clock.now(), 600)

      assert %{"outcome" => "held"} =
               post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-limited-001/failed", %{
                 reason: "rate_limited",
                 reset_at: DateTime.to_iso8601(reset)
               })
               |> json_response(200)

      assert %{"runner" => %{"limited_until" => until, "held" => 1}} =
               get(as(ctx.token), base(ctx) <> "/runtime") |> json_response(200)

      assert until

      assert {:error, %{kind: :brain_runner_offline}} =
               Brain.submit(ctx.id, ctx.key, "and now?", ctx.witness, "ref-limited-002")

      assert get(as(ctx.runner), base(ctx) <> "/runner/next") |> response(204)
      :ok = Brain.stop(ctx.id, ctx.key, :witness)
      id = ctx.id
      assert_receive {:oneiroi, _, {^id, _, {:stopped, "ref-limited-001", :witness}}, _}, 5_000
    end
  end

  describe "the lease (brain#157)" do
    test "a lapsed lease puts the turn back; past the bound the turn fails", ctx do
      ctx = on_runner(ctx, "dont_accept")
      id = ctx.id
      beat(ctx)
      {:ok, _} = Brain.submit(id, ctx.key, "hello", ctx.witness, "ref-lapse-0001")

      for n <- 1..4 do
        assert %{"turn_ref" => "ref-lapse-0001"} = leased(ctx), "lease #{n}"
        :ok = Board.sweep(DateTime.add(Clock.now(), 121 * n))
      end

      assert_receive {:oneiroi, _, {^id, _, {:failed, "ref-lapse-0001", _reason}}, _}, 5_000
    end

    test "a crash is a lapse; the backend unable to run her model refuses the turn", ctx do
      ctx = on_runner(ctx, "dont_accept")
      id = ctx.id
      beat(ctx)
      {:ok, _} = Brain.submit(id, ctx.key, "hello", ctx.witness, "ref-crash-00001")
      leased(ctx)

      assert %{"outcome" => "requeued"} =
               post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-crash-00001/failed", %{
                 reason: "crashed"
               })
               |> json_response(200)

      leased(ctx)

      assert %{"outcome" => "refused"} =
               post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-crash-00001/failed", %{
                 reason: "model_unavailable"
               })
               |> json_response(200)

      assert_receive {:oneiroi, _, {^id, _, {:failed, "ref-crash-00001", _reason}}, _}, 5_000
    end

    test "her witness's Stop refuses the runner by name", ctx do
      ctx = on_runner(ctx, "dont_accept")
      id = ctx.id
      beat(ctx)
      {:ok, _} = Brain.submit(id, ctx.key, "hello", ctx.witness, "ref-stop-00001")
      leased(ctx)
      :ok = Brain.stop(id, ctx.key, :witness)
      assert_receive {:oneiroi, _, {^id, _, {:stopped, "ref-stop-00001", :witness}}, _}, 5_000

      conn =
        post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-stop-00001/complete", %{
          reply: "late"
        })

      assert conn.status in [404, 409]
      assert %{"error" => %{"kind" => kind}} = Jason.decode!(conn.resp_body)
      assert kind in ["brain_runner_no_such_turn", "brain_runner_turn_stopped"]
    end

    test "only her own runner's token reaches the runner routes", ctx do
      ctx = on_runner(ctx, "dont_accept")
      {:ok, brain} = AgathosDaimon.register_adapter(ctx.id, "claude-code", "brain", ctx.witness)

      for token <- [ctx.token, brain] do
        conn = post(as(token), base(ctx) <> "/runner/heartbeat", %{backend: "claude-code"})
        assert conn.status in [401, 403], inspect(conn.status)
      end
    end
  end
end
