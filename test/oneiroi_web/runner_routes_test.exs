defmodule OneiroiWeb.RunnerRoutesTest do
  @moduledoc """
  The runner, built (brain#154 to #160): her witness sets her runtime,
  each refusal named; a turn of hers is leased to her runner, started
  with the context the platform's model would be sent (the parity test),
  told, completed and captured into her conversation, priced at the
  catalog's API price on the ledger under runtime `runner`; her two
  offline settings; a lapsed lease puts the turn back and too many fail
  it; a rate limit, a model the backend cannot run and her witness's Stop
  each end as their decision says; MCP calls land on the held turn, the
  one a run's header pins first (brain#172); the heartbeat names her
  runner's slots (brain#171) and the board leases one runner no more
  than that at once (brain#173).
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
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.TurnSurface
  alias Oneiroi.Kumbukumbu.MemoryStore.TraversalRun
  alias Oneiroi.Kumbukumbu.RetrievalStore.Edge
  alias Oneiroi.Nisaba.Catalog.Row
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Store.Usage
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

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

  @word String.upcase("ouroboros")
  @letter ~s|letter (action: "send")|
  @missing "(her words before the stop did not come back from her runner)"

  defp request(ctx, route, body) do
    post(as(ctx.runner), base(ctx) <> "/runner/turns/#{ctx.ref}/#{route}", body)
  end

  defp lease_turn(ctx) do
    beat(ctx)
    ref = Kumbukumbu.turn_ref()
    {:ok, _} = Brain.submit(ctx.id, ctx.key, "hello", ctx.witness, ref)
    assert %{"turn_ref" => ^ref} = leased(ctx)
    Map.put(ctx, :ref, ref)
  end

  defp start_run(ctx) do
    ctx = lease_turn(ctx)
    assert %{"system" => _} = request(ctx, "start", %{}) |> json_response(200)
    ctx
  end

  defp call(ctx, name, args, pin \\ true) do
    conn =
      if pin, do: put_req_header(as(ctx.runner), "x-oneiroi-turn", ctx.ref), else: as(ctx.runner)

    conn
    |> post("/mcp", %{
      jsonrpc: "2.0",
      id: 1,
      method: "tools/call",
      params: %{name: name, arguments: args}
    })
    |> json_response(200)
    |> Map.fetch!("result")
  end

  defp latch(ctx) do
    ctx = start_run(ctx)

    assert %{"isError" => false, "content" => [%{"text" => "Bookmarked" <> _}]} =
             call(ctx, "bookmark", %{action: "add", line: "ouroboros", summary: ctx.ref})

    assert %{"isError" => true, "content" => [%{"text" => "Not done: " <> words}]} =
             call(ctx, "letter", %{action: "send", to: "house", text: "line one\n#{@word}"})

    assert words =~ @letter
    assert words =~ "your safe word"
    ctx
  end

  defp stopped(ctx, label, text) do
    %{id: id, ref: ref} = ctx
    assert_receive {:oneiroi, _, {^id, _, {:turn, ^ref, captured}}, _}, 5_000
    assert_receive {:oneiroi, _, {^id, _, {:stopped, ^ref, :safe_word}}, _}, 5_000
    assert [%{role: :assistant, content: ^text}, note] = Enum.take(captured.messages, -2)
    assert note.content =~ "by you: you wrote #{@word} inside a call to #{label}"

    if label == @letter do
      assert [%{content: "bookmark(" <> _}] = Enum.filter(captured.messages, &(&1.role == :tool))
    end
  end

  defp complete(ctx, body) do
    assert response(request(ctx, "complete", body), 204)
  end

  defp listing_response(ctx) do
    as(ctx.runner)
    |> put_req_header("x-oneiroi-turn", ctx.ref)
    |> post("/mcp", %{jsonrpc: "2.0", id: 1, method: "tools/list"})
  end

  defp listing(ctx),
    do: ctx |> listing_response() |> json_response(200) |> get_in(["result", "tools"])

  defp canonical(map) when is_map(map) do
    fields = for {k, v} <- Enum.sort(map), do: [Jason.encode!(k), ":", canonical(v)]
    ["{", Enum.intersperse(fields, ","), "}"]
  end

  defp canonical(list) when is_list(list),
    do: ["[", Enum.intersperse(Enum.map(list, &canonical/1), ","), "]"]

  defp canonical(value), do: Jason.encode!(value)

  test "a runner keeps a valid house search answer and captures the turn", ctx do
    {:ok, _} = Seshat.household_propose_contract(ctx.witness, "We share this house.", "founding")
    Fixtures.agreed!(ctx.id, ctx.witness.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(ctx.witness.id)) end)
    run = String.duplicate("é", 200)

    {:ok, _} =
      Seshat.household_post(ctx.witness, %{
        "title" => "Plans",
        "content" => run <> "xMerteuil" <> run
      })

    ctx = ctx |> on_runner("dont_accept") |> start_run()
    assert %{"isError" => false} = call(ctx, "household", %{action: "search", q: "Merteuil"})
    assert {:ok, %{tools: [%{content: words}]}} = Board.held_turn(ctx.id, "runner", ctx.ref)
    assert String.valid?(words)
    assert words =~ "xMerteuil"

    complete(ctx, %{reply: "Found it."})
    %{id: id, ref: ref} = ctx
    assert_receive {:oneiroi, _, {^id, _, {:turn, ^ref, captured}}, _}, 5_000
    assert Enum.any?(captured.messages, &(&1.role == :tool and &1.content == words))
  end

  test "a runner capture keeps the first tools/list across a mid-lease surface change", ctx do
    ctx = ctx |> on_runner("dont_accept") |> start_run()
    tools = listing(ctx)
    assert Enum.all?(tools, & &1["inputSchema"]["properties"]["turn"])
    memory = Enum.find(tools, &(&1["name"] == "memory"))
    assert memory["inputSchema"]["properties"]["source_turn"]
    expected = :crypto.hash(:sha256, canonical(tools)) |> Base.encode16(case: :lower)

    assert %{"isError" => false} =
             call(ctx, "surface", %{action: "set_core", families: ["journal"]})

    assert {:ok, held} = Brain.runner_turn(ctx.id, "runner", nil, ctx.ref)
    fresh = held |> Brain.Tools.mcp_listing() |> Jason.encode!() |> Jason.decode!()
    refute fresh == tools
    assert listing(ctx) == tools

    complete(ctx, %{reply: "Here."})
    surface = Kumbukumbu.turn_surface(ctx.id, ctx.key, ctx.ref)
    assert [%{"role" => "opened", "digest" => digest}] = surface.presentations
    assert digest == expected
    assert digest == surface.surface_digest

    stored =
      Scope.platform(fn ->
        Repo.one(
          from(s in "brain_surface_snapshot", where: s.digest == ^digest, select: s.definitions)
        )
      end)

    assert stored == tools
  end

  test "tools/list before start pins the listing through start and capture", ctx do
    ctx = ctx |> on_runner("dont_accept") |> lease_turn()
    tools = listing(ctx)

    assert %{"isError" => false} =
             call(ctx, "surface", %{action: "set_core", families: ["journal"]})

    assert %{"system" => _} = request(ctx, "start", %{}) |> json_response(200)
    assert listing(ctx) == tools
    complete(ctx, %{reply: "Here."})
    surface = Kumbukumbu.turn_surface(ctx.id, ctx.key, ctx.ref)

    assert surface.surface_digest ==
             :crypto.hash(:sha256, canonical(tools)) |> Base.encode16(case: :lower)
  end

  test "a wake lists its opening families before start and keeps those bytes and digest", ctx do
    ctx = on_runner(ctx, "dont_accept")
    beat(ctx)

    wake =
      Task.async(fn ->
        Brain.wake_for(ctx.id, ctx.key, "A letter.", :chat,
          surface_kind: :checkin,
          wake_refs: %{letter: "letters/reference"},
          surface_additions: ["seed"]
        )
      end)

    assert %{"turn_ref" => ref} = leased(ctx)
    ctx = Map.put(ctx, :ref, ref)
    first = listing_response(ctx)
    assert %{"result" => %{"tools" => tools}} = json_response(first, 200)
    assert %{"system" => _} = request(ctx, "start", %{}) |> json_response(200)
    assert {:ok, opened} = Brain.runner_turn(ctx.id, "runner", nil, ref)
    assert tools == opened |> Brain.Tools.mcp_listing() |> Jason.encode!() |> Jason.decode!()

    assert %{"isError" => false} =
             call(ctx, "surface", %{action: "set_core", families: ["journal"]})

    assert response(listing_response(ctx), 200) == first.resp_body
    complete(ctx, %{reply: "Here."})
    assert {:ok, _} = Task.await(wake)

    digest = :crypto.hash(:sha256, canonical(tools)) |> Base.encode16(case: :lower)
    surface = Kumbukumbu.turn_surface(ctx.id, ctx.key, ref)
    assert [%{"role" => "opened", "digest" => ^digest}] = surface.presentations
    assert surface.surface_digest == digest
  end

  test "a replacement lease that never lists tools does not inherit the previous listing", ctx do
    ctx = ctx |> on_runner("dont_accept") |> start_run()
    assert [_ | _] = listing(ctx)

    assert %{"outcome" => "requeued"} =
             request(ctx, "failed", %{reason: "crashed"}) |> json_response(200)

    assert leased(ctx)["turn_ref"] == ctx.ref
    complete(ctx, %{reply: "Here."})
    surface = Kumbukumbu.turn_surface(ctx.id, ctx.key, ctx.ref)
    assert surface.presentations == []
    assert is_nil(surface.surface_digest)
  end

  test "E4 flush stop refuses runner start before context", ctx do
    ctx = on_runner(ctx, "dont_accept")
    messages = for n <- 1..8, do: %{role: :user, content: "seed #{n}"}
    :ok = Kumbukumbu.capture(ctx.id, ctx.key, "seed", Clock.now(), messages, ctx.witness)

    Fake.calls(
      [%{name: "journal", arguments: %{action: "add", kind: "note", text: @word}}],
      "never",
      for: ctx.id
    )

    ctx = lease_turn(ctx)

    assert %{"error" => %{"kind" => "brain_runner_turn_stopped"}} =
             json_response(request(ctx, "start", %{}), 409)

    stopped(ctx, ~s|journal (action: "add")|, "(stopped before any words)")
  end

  test "13 a flush stop in her words refuses runner start with no context, keeping the cut text (brain/turn#2)",
       ctx do
    ctx = on_runner(ctx, "dont_accept")
    messages = for n <- 1..8, do: %{role: :user, content: "seed #{n}"}
    :ok = Kumbukumbu.capture(ctx.id, ctx.key, "seed", Clock.now(), messages, ctx.witness)
    owner = self()

    Fake.script(
      fn request ->
        if Enum.any?(
             request.messages,
             &String.starts_with?(
               to_string(&1.content),
               "This conversation is about to be compacted"
             )
           ) do
          send(owner, {:model, :flush})
          {:ok, "Too much. #{@word} and more"}
        else
          send(owner, {:model, :other})
          {:ok, "never"}
        end
      end,
      for: ctx.id
    )

    ctx = lease_turn(ctx)
    body = json_response(request(ctx, "start", %{}), 409)
    assert %{"error" => %{"kind" => "brain_runner_turn_stopped"}} = body
    refute Map.has_key?(body, "system")
    refute Map.has_key?(body, "opening")

    %{id: id, ref: ref} = ctx
    assert_receive {:oneiroi, _, {^id, _, {:turn, ^ref, captured}}, _}, 5_000
    assert_receive {:oneiroi, _, {^id, _, {:stopped, ^ref, :safe_word}}, _}, 5_000

    assert [%{role: :assistant, content: "Too much. #{@word}"}, note] =
             Enum.take(captured.messages, -2)

    assert note.content =~ "by you: you said #{@word}"
    refute note.content =~ "inside a call"
    assert_received {:model, :flush}
    refute_received {:model, _}
  end

  test "14 a turn latched by her flush's words refuses pinned calls and listings, naming no call",
       ctx do
    ctx = ctx |> on_runner("dont_accept") |> lease_turn()
    # What start's flush puts on the board when her words stop it.
    :ok = Board.put_surface(ctx.id, ctx.ref, %{flush_stop: %{cause: :words, text: "x"}})
    refusal = "Not done: this turn was stopped by your safe word. The call ran on no turn."

    assert {:safe_word, nil} = Brain.runner_turn(ctx.id, "runner", nil, ctx.ref)

    assert %{"isError" => true, "content" => [%{"text" => ^refusal}]} =
             call(ctx, "library", %{action: "read", path: "brake.md"})

    assert %{"isError" => true, "content" => [%{"text" => ^refusal}]} =
             call(ctx, "bookmark", %{action: "list", turn: ctx.ref}, false)

    assert %{"error" => %{"message" => ^refusal}} =
             ctx |> listing_response() |> json_response(200)

    # Her witness's Stop after it ends the turn with her cause, no call named.
    :ok = Brain.stop(ctx.id, ctx.key, :witness)
    %{id: id, ref: ref} = ctx
    assert_receive {:oneiroi, _, {^id, _, {:turn, ^ref, captured}}, _}, 5_000
    assert_receive {:oneiroi, _, {^id, _, {:stopped, ^ref, :safe_word}}, _}, 5_000
    note = List.last(captured.messages)
    assert note.content =~ "by you: you said #{@word}"
    refute note.content =~ "inside a call"
  end

  test "a runner call the brake drops counts nothing on any branch, refused included (brain#213)",
       ctx do
    ctx = on_runner(ctx, "dont_accept")
    beat(ctx)
    idle = Map.put(ctx, :ref, nil)

    # No turn leased: the plain refusal counts, the safe word's never does,
    # and arguments that are not an object give no selector.
    for args <- [
          %{action: "add", line: "x", summary: "s"},
          %{action: "add", line: @word, summary: "s"},
          ~s|{"action":"add"|,
          ~s|{"action":"add","line":"#{@word}"|
        ] do
      assert %{"isError" => true} = call(idle, "bookmark", args, false)
    end

    # A leased turn: the latch drops the letter and refuses the later read.
    ctx = latch(ctx)
    assert %{"isError" => true} = call(ctx, "library", %{action: "read", path: "brake.md"})
    complete(ctx, %{reply: "Here."})

    assert Enum.sort(
             for r <- ToolUse.own(ctx.id, %{}), do: {r.family, r.action, r.outcome, r.calls}
           ) ==
             [
               {"bookmark", "add", "done", 1},
               {"bookmark", "add", "refused", 1},
               {"bookmark", "unknown", "refused", 1}
             ]
  end

  test "E5 MCP drops letter send and latches its label", ctx do
    ctx = ctx |> on_runner("dont_accept") |> latch()
    assert [] == Kumbukumbu.letter_envelopes(ctx.id)
    assert {:safe_word, @letter} = Brain.runner_turn(ctx.id, "runner", nil, ctx.ref)
    complete(ctx, %{reply: "Here."})
  end

  test "E6 later pinned read is refused while status and heartbeat extend the lease", ctx do
    ctx = ctx |> on_runner("dont_accept") |> latch()

    assert %{"isError" => true, "content" => [%{"text" => words}]} =
             call(ctx, "library", %{action: "read", path: "brake.md"})

    assert words =~ "your safe word"
    refute words =~ "her witness"
    assert response(request(ctx, "status", %{state: "thinking"}), 204)

    assert %{"error" => %{"kind" => "brain_runner_turn_stopped"}} =
             json_response(request(ctx, "start", %{}), 409)

    assert :ok = Board.heartbeat(ctx.id, "runner", %{turn_ref: ctx.ref}, Clock.now())
    complete(ctx, %{reply: "Here."})
  end

  test "E7 ordinary complete keeps the latch and earlier calls", ctx do
    ctx = ctx |> on_runner("dont_accept") |> latch()
    complete(ctx, %{reply: "Here."})
    stopped(ctx, @letter, "Here.")
  end

  test "E13 failure cannot requeue, hold, refuse or fall back after a latch", ctx do
    ctx = on_runner(ctx, "fall_back")

    for reason <- ~w(crashed rate_limited model_unavailable) do
      run = latch(ctx)

      assert %{"outcome" => "stopped"} =
               json_response(request(run, "failed", %{reason: reason}), 200)

      stopped(run, @letter, @missing)
      assert %{held: 0, limited_until: nil} = Board.state(ctx.id, Clock.now())
      assert :none = Board.next(ctx.id, "other", 0, Clock.now())
    end
  end

  test "E14 lease expiry concludes once without requeue or fallback", ctx do
    ctx = ctx |> on_runner("fall_back") |> latch()
    later = DateTime.add(Clock.now(), 3600)
    Board.sweep(later)
    stopped(ctx, @letter, @missing)
    assert :none = Board.next(ctx.id, "runner", 0, later)
  end

  test "E15 first board label wins and kit label fills its absence", ctx do
    ctx = on_runner(ctx, "dont_accept")

    body = %{
      reply: "Here.",
      stopped: "ouroboros",
      dropped: %{
        name: "mcp__oneiroi__document",
        input: ~s|{"action":"write","content":"#{@word}"}|
      }
    }

    first = latch(ctx)
    assert %{"isError" => true} = call(first, "document", %{action: "write", content: @word})
    complete(first, body)
    stopped(first, @letter, "Here.")
    next = start_run(ctx)
    complete(next, body)
    stopped(next, ~s|document (action: "write")|, "Here.")
  end

  test "E16 explicitly named latch never falls through to the other lease", ctx do
    ctx = ctx |> on_runner("dont_accept") |> latch()

    {:ok, other} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.witness)

    second = Kumbukumbu.turn_ref()
    now = DateTime.add(Clock.now(), 1)

    :ok =
      Board.post(
        %{resident_id: ctx.id, turn_ref: second, session_key: other, offline: "dont_accept"},
        self(),
        now
      )

    assert {:ok, _} = Board.next(ctx.id, "runner", 0, now, 2)

    assert %{"isError" => true, "content" => [%{"text" => words}]} =
             call(ctx, "bookmark", %{action: "list", turn: ctx.ref}, false)

    assert words =~ "your safe word"
    assert {:ok, %{tools: []}} = Board.held_turn(ctx.id, "runner", second)

    assert %{"_meta" => %{"oneiroi/turn" => %{"ref" => ^second}}} =
             call(ctx, "bookmark", %{action: "list"}, false)

    complete(ctx, %{reply: "Here."})
    stopped(ctx, @letter, "Here.")
  end

  test "E17 witness Stop ends a latched turn immediately with its original cause", ctx do
    ctx = ctx |> on_runner("dont_accept") |> latch()
    :ok = Brain.stop(ctx.id, ctx.key, :witness)
    stopped(ctx, @letter, @missing)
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
         _ctx do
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

  test "24, 25: pinned and unleased MCP calls count only closed identities", ctx do
    ctx = on_runner(ctx, "dont_accept")

    for {name, action, headers} <- [
          {"queue", "list", [{"x-oneiroi-turn", "absent"}]},
          {"bookmarkz", "add", []}
        ] do
      conn =
        Enum.reduce(headers, as(ctx.runner), fn {k, v}, conn -> put_req_header(conn, k, v) end)

      assert %{"result" => %{"isError" => true}} =
               post(conn, "/mcp", %{
                 jsonrpc: "2.0",
                 id: 1,
                 method: "tools/call",
                 params: %{name: name, arguments: %{action: action}}
               })
               |> json_response(200)
    end

    rows = eventually(fn -> ToolUse.own(ctx.id, %{}) end, &(length(&1) == 2))

    assert [
             %{family: "queue", action: "list", kind: "read"},
             %{family: "unknown", action: "unknown", kind: "write"}
           ] = rows

    assert Enum.all?(
             rows,
             &(&1.outcome == "refused" and &1.turn_kind == "unclassified" and
                 &1.model == "unrecorded")
           )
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
               tool: "bookmark"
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
          params: %{name: "bookmark", arguments: %{action: "list"}}
        })

      assert %{"result" => %{"_meta" => %{"oneiroi/turn" => %{"ref" => "ref-runner-0001"}}}} =
               json_response(mcp, 200)

      assert [%{family: "bookmark", model: @opus}] =
               eventually(fn -> ToolUse.own(ctx.id, %{}) end)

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

      assert Enum.any?(captured.messages, &(&1.role == :tool and &1.content =~ "bookmark("))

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

    test "a call through MCP continues default context's run while her turn is open: continue: 0 brings what its limits cut (kumbukumbu/traversal#6)",
         ctx do
      ctx = on_runner(ctx, "dont_accept")
      brain = Actor.new(:resident, ctx.id, "fake/model")

      configure(%{
        {:kumbukumbu, :explore_lines} => 0,
        {:kumbukumbu, :madeleine_distance_percent} => 0,
        {:kumbukumbu, :splat_reached_lines} => 1
      })

      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          ctx.id,
          ctx.key,
          "c-1",
          at,
          [%{role: :assistant, content: "the common words", sent_at: at, actor: brain}],
          brain
        )

      mark = fn line ->
        {:ok, n} =
          Kumbukumbu.add_bookmark(
            ctx.id,
            %{session_key: ctx.key, anchor_ref: "c-1", line: line, summary: line, turns_back: 1},
            brain
          )

        n
      end

      anchor = mark.("A black heron crossed the water.")
      first = mark.("the far orchard")
      rest = mark.("the old mill by the weir")

      for {to, w} <- [{first, 0.9}, {rest, 0.5}] do
        Scope.resident(ctx.id, fn ->
          Repo.insert!(%Edge{
            resident_id: ctx.id,
            from_number: anchor,
            to_number: to,
            w: w,
            touched_at: Clock.now(),
            touched_count: 0
          })
        end)
      end

      beat(ctx)
      ref = Kumbukumbu.turn_ref()

      {:ok, _} =
        Brain.submit(ctx.id, ctx.key, "A black heron crossed the water.", ctx.witness, ref)

      assert %{"turn_ref" => ^ref} = leased(ctx)
      ctx = Map.put(ctx, :ref, ref)
      assert %{"system" => _} = request(ctx, "start", %{}) |> json_response(200)

      assert %{"isError" => false, "content" => [%{"text" => text}]} =
               call(ctx, "memory", %{action: "splat", continue: 0})

      [_, reached] = String.split(text, "Reached from them:")
      assert reached =~ "bookmark/#{rest}"
      refute reached =~ "bookmark/#{first}"

      complete(ctx, %{reply: "Yes.", usage: %{input_tokens: 10, output_tokens: 2}})
      id = ctx.id
      assert_receive {:oneiroi, _, {^id, _, {:turn, ^ref, _captured}}, _}, 5_000

      # Recorded once, as the turn opened, and named by the continuation.
      [default] =
        Scope.resident(ctx.id, fn ->
          Repo.all(
            from(r in TraversalRun, where: r.origin == "default_context" and r.turn_ref == ^ref)
          )
        end)

      assert text =~ "continues run #{default.number}"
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

      {:ok, _} =
        Brain.submit(id, ctx.key, "the same turn", ctx.witness, "ref-parity-001",
          surface_kind: :chat
        )

      leased(ctx)

      context =
        post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-parity-001/start")
        |> json_response(200)

      assert %{kind: "chat", opened_at: %DateTime{}} =
               Scope.resident(id, fn ->
                 Repo.get_by(TurnSurface, session_key: ctx.key, turn_ref: "ref-parity-001")
               end)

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
      assert Runner.Routing.render(before) == context["system"]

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

  describe "her turns at once (brain#171 to #173)" do
    test "the heartbeat names her slots: her work places and one, never above the bound", ctx do
      ctx = on_runner(ctx, "dont_accept")
      assert %{"slots" => 2} = beat(ctx)

      configure(%{{:sunna, :work_parallel_runs} => 3})
      assert {:ok, %{n: 3}} = Sunna.work_set_parallel(ctx.id, 3, "three at once", ctx.witness)
      assert %{"slots" => 4} = beat(ctx)

      configure(%{{:brain, :runner_slots_max} => 2})
      assert %{"slots" => 2} = beat(ctx)
    end

    test "a run's header pins its tool call to its turn; one naming a turn not held is refused by name, never sent elsewhere",
         ctx do
      ctx = on_runner(ctx, "dont_accept")
      beat(ctx)
      {:ok, _} = Brain.submit(ctx.id, ctx.key, "hello", ctx.witness, "ref-pinned-0001")
      assert %{"turn_ref" => "ref-pinned-0001"} = leased(ctx)

      # Another turn on the board, leased to another runner adapter.
      other = spawn(fn -> Process.sleep(:infinity) end)
      on_exit(fn -> Process.exit(other, :kill) end)

      :ok =
        Board.post(
          %{
            resident_id: ctx.id,
            turn_ref: "ref-elsewhere-01",
            session_key: "elsewhere",
            kind: "wake",
            purpose: "test",
            model: @opus,
            backend_model: "claude-opus-4-5",
            offline: "dont_accept",
            answer_by: nil
          },
          other,
          Clock.now()
        )

      assert {:ok, %{turn_ref: "ref-elsewhere-01"}} =
               Board.next(ctx.id, "another-runner", 0, Clock.now(), 1)

      call = fn headers, arguments ->
        conn =
          Enum.reduce(headers, as(ctx.runner), fn {k, v}, c -> put_req_header(c, k, v) end)

        post(conn, "/mcp", %{
          jsonrpc: "2.0",
          id: 1,
          method: "tools/call",
          params: %{name: "bookmark", arguments: Map.put(arguments, :action, "list")}
        })
        |> json_response(200)
        |> Map.fetch!("result")
      end

      # The header first, whatever the argument says.
      assert %{"_meta" => %{"oneiroi/turn" => %{"ref" => "ref-pinned-0001"}}} =
               call.([{"x-oneiroi-turn", "ref-pinned-0001"}], %{turn: "ref-elsewhere-01"})

      # The argument, with no header, as before.
      assert %{"_meta" => %{"oneiroi/turn" => %{"ref" => "ref-pinned-0001"}}} =
               call.([], %{turn: "ref-pinned-0001"})

      # Neither: its newest held, as before.
      assert %{"_meta" => %{"oneiroi/turn" => %{"ref" => "ref-pinned-0001"}}} = call.([], %{})

      # A header naming a turn not on the board, or one another runner
      # holds: refused by its check, and kept on no turn.
      assert %{"isError" => true, "content" => [%{"text" => missing}]} =
               call.([{"x-oneiroi-turn", "ref-nowhere-0001"}], %{})

      assert missing =~ "ref-nowhere-0001"
      assert missing =~ "not on the board"

      assert %{"isError" => true, "content" => [%{"text" => lapsed}]} =
               call.([{"x-oneiroi-turn", "ref-elsewhere-01"}], %{})

      assert lapsed =~ "not leased to this runner"
      refute Map.has_key?(call.([{"x-oneiroi-turn", "ref-nowhere-0001"}], %{}), "_meta")

      assert post(as(ctx.runner), base(ctx) <> "/runner/turns/ref-pinned-0001/complete", %{
               reply: "Done."
             })
             |> response(204)

      id = ctx.id
      assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-pinned-0001", captured}}, _}, 5_000
      # Three calls kept, each the pinned turn's; the refused ones nowhere.
      assert 3 == Enum.count(captured.messages, &(&1.role == :tool))
    end

    # Three turns this runner holds, oldest first, and a fourth another
    # runner holds; the second and the fourth stopped by her witness and
    # still on the board, their tasks not ended (brain#157, T219).
    defp held_and_stopped(ctx) do
      ctx = on_runner(ctx, "dont_accept")
      beat(ctx)
      now = Clock.now()

      {:ok, other} =
        Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.witness)

      refs = ~w(ref-older-00001 ref-stopped-0001 ref-newest-00001 ref-theirs-00001)

      for {{ref, key}, i} <- Enum.with_index(Enum.zip(refs, [ctx.key, other, ctx.key, other])) do
        task = spawn(fn -> Process.sleep(:infinity) end)
        on_exit(fn -> Process.exit(task, :kill) end)
        at = DateTime.add(now, i)

        :ok =
          Board.post(
            %{resident_id: ctx.id, turn_ref: ref, session_key: key, offline: "dont_accept"},
            task,
            at
          )

        adapter = if ref == "ref-theirs-00001", do: "another-runner", else: "runner"
        assert {:ok, %{turn_ref: ^ref}} = Board.next(ctx.id, adapter, 0, at, 3)
      end

      :ok = Board.stop(ctx.id, "ref-stopped-0001")
      :ok = Board.stop(ctx.id, "ref-theirs-00001")

      # Still on the board, stopped: a pin naming it meets the stop's
      # own check, not "not on the board".
      assert {:error, %{kind: :brain_runner_turn_stopped}} =
               Board.held_turn(ctx.id, "runner", nil, "ref-stopped-0001")

      ctx
    end

    defp mcp(ctx, method, params, headers \\ []) do
      headers
      |> Enum.reduce(as(ctx.runner), fn {k, v}, c -> put_req_header(c, k, v) end)
      |> post("/mcp", %{jsonrpc: "2.0", id: 1, method: method, params: params})
      |> json_response(200)
    end

    defp tools_call(ctx, name, arguments, headers \\ []),
      do:
        ctx
        |> mcp("tools/call", %{name: name, arguments: arguments}, headers)
        |> Map.fetch!("result")

    defp untouched!(ctx, ref) do
      assert {:ok, %{turn_ref: ^ref, tools: [], stopped: nil}} =
               Board.held_turn(ctx.id, "runner", ref)
    end

    test "an unpinned call naming a turn her witness stopped is refused by that name and runs on no other turn (T219)",
         ctx do
      ctx = held_and_stopped(ctx)

      for {name, arguments} <- [
            {"bookmark", %{action: "list", turn: "ref-stopped-0001"}},
            {"memory", %{action: "use", source_turn: "ref-stopped-0001", turn: "ref-older-00001"}}
          ] do
        result = tools_call(ctx, name, arguments)
        assert %{"isError" => true, "content" => [%{"text" => words}]} = result
        assert words =~ "(ref-stopped-0001)"
        assert words =~ "stopped by her witness"
        assert words =~ "The call ran on no other turn."
        refute words =~ "header"
        refute Map.has_key?(result, "_meta")
      end

      # tools/list naming it is refused the same way.
      assert %{"error" => %{"message" => listed}} =
               mcp(ctx, "tools/list", %{turn: "ref-stopped-0001"})

      assert listed =~ "(ref-stopped-0001)"
      assert listed =~ "stopped by her witness"
      refute listed =~ "header"

      # Kept on no turn: neither held turn took a call, and both stand.
      untouched!(ctx, "ref-newest-00001")
      untouched!(ctx, "ref-older-00001")

      # Each refusal is counted as a pinned one is.
      rows = eventually(fn -> ToolUse.own(ctx.id, %{}) end, &(length(&1) == 2))

      assert Enum.sort(for r <- rows, do: {r.family, r.action, r.outcome}) == [
               {"bookmark", "list", "refused"},
               {"memory", "use", "refused"}
             ]
    end

    test "the safe word in a call naming her witness-stopped turn latches no other turn (T219, brain#208)",
         ctx do
      ctx = held_and_stopped(ctx)

      assert %{"isError" => true, "content" => [%{"text" => words}]} =
               tools_call(ctx, "letter", %{
                 action: "send",
                 to: "house",
                 text: "line one\n#{@word}",
                 turn: "ref-stopped-0001"
               })

      assert words =~ "(ref-stopped-0001)"
      assert words =~ "stopped by her witness"
      untouched!(ctx, "ref-newest-00001")
      untouched!(ctx, "ref-older-00001")
      assert [] == Kumbukumbu.letter_envelopes(ctx.id)

      # The brake's drop is never counted (brain#213): a refusal after it
      # is, and it is the only one.
      assert %{"isError" => true} =
               tools_call(ctx, "bookmark", %{action: "list", turn: "ref-stopped-0001"})

      assert [%{family: "bookmark", action: "list", outcome: "refused"}] =
               eventually(fn -> ToolUse.own(ctx.id, %{}) end, &(&1 != []))
    end

    test "around a witness-stopped turn the rest of attribution stands (brain#172)", ctx do
      ctx = held_and_stopped(ctx)
      landed = fn result -> get_in(result, ["_meta", "oneiroi/turn", "ref"]) end
      pin = [{"x-oneiroi-turn", "ref-older-00001"}]

      # A header wins over an argument naming the stopped turn.
      assert "ref-older-00001" ==
               landed.(
                 tools_call(ctx, "bookmark", %{action: "list", turn: "ref-stopped-0001"}, pin)
               )

      # The header's own refusal keeps its words.
      assert %{"isError" => true, "content" => [%{"text" => header}]} =
               tools_call(ctx, "bookmark", %{action: "list"}, [
                 {"x-oneiroi-turn", "ref-stopped-0001"}
               ])

      assert header =~ "the turn this run's x-oneiroi-turn header names (ref-stopped-0001)"
      assert header =~ "stopped by her witness"

      # A held, unstopped turn named is the one it lands on, older or not.
      assert "ref-older-00001" ==
               landed.(tools_call(ctx, "bookmark", %{action: "list", turn: "ref-older-00001"}))

      # None named: the newest held.
      assert "ref-newest-00001" == landed.(tools_call(ctx, "bookmark", %{action: "list"}))

      # A stopped turn another runner holds, or one not on the board,
      # still goes to the newest held (brain#172, outside T219).
      for named <- ["ref-theirs-00001", "ref-nowhere-0001"] do
        assert "ref-newest-00001" ==
                 landed.(tools_call(ctx, "bookmark", %{action: "list", turn: named}))
      end

      # The newest stopped too: none named lands on the newest not stopped.
      :ok = Board.stop(ctx.id, "ref-newest-00001")
      assert "ref-older-00001" == landed.(tools_call(ctx, "bookmark", %{action: "list"}))
    end
  end

  describe "the board's places (brain#173)" do
    # Turns on the board for a resident of no other test, each held by a
    # task that waits.
    defp on_board(n) do
      id = Ecto.UUID.generate()
      now = Clock.now()

      for i <- 1..n do
        pid = spawn(fn -> Process.sleep(:infinity) end)
        on_exit(fn -> Process.exit(pid, :kill) end)

        entry = %{
          resident_id: id,
          turn_ref: "ref-place-#{i}",
          session_key: "s-#{i}",
          kind: "wake",
          purpose: "test",
          model: @opus,
          backend_model: "claude-opus-4-5",
          offline: "dont_accept",
          answer_by: nil
        }

        :ok = Board.post(entry, pid, DateTime.add(now, i, :millisecond))
      end

      id
    end

    test "one runner is leased no more turns at once than its slots" do
      id = on_board(3)
      now = Clock.now()

      assert {:ok, %{turn_ref: "ref-place-1"}} = Board.next(id, "runner", 0, now, 2)
      assert {:ok, %{turn_ref: "ref-place-2"}} = Board.next(id, "runner", 0, now, 2)
      assert :none = Board.next(id, "runner", 0, now, 2)

      # Another adapter has places of its own.
      assert {:ok, %{turn_ref: "ref-place-3"}} = Board.next(id, "other", 0, now, 1)

      # An old poll that names no slots: one at a time.
      id = on_board(2)
      assert {:ok, _} = Board.next(id, "runner", 0, now)
      assert :none = Board.next(id, "runner", 0, now)
    end

    test "a poll past its places waits for one, and takes the next turn when a turn ends" do
      id = on_board(2)
      now = Clock.now()
      assert {:ok, %{turn_ref: "ref-place-1"}} = Board.next(id, "runner", 0, now, 1)

      waiting = Task.async(fn -> Board.next(id, "runner", 5_000, now, 1) end)
      refute Task.yield(waiting, 200)

      assert {:ok, _pid, _turn} = Board.take(id, "ref-place-1", "runner", now)
      assert {:ok, %{turn_ref: "ref-place-2"}} = Task.await(waiting)
    end

    test "a poll past its places with nothing freed answers none at its wait's end" do
      id = on_board(2)
      now = Clock.now()
      assert {:ok, _} = Board.next(id, "runner", 0, now, 1)
      assert :none = Board.next(id, "runner", 100, now, 1)
      assert %{held: 1} = Board.state(id, now)
    end
  end
end
