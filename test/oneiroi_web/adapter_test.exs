defmodule OneiroiWeb.AdapterTest do
  @moduledoc "The adapter contract over HTTP (spec §8): a registered adapter's token opens a session, starts and captures turns, reads the context, and calls the memory tools over MCP; nothing else."
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Oneiroi.Actor.new(:witness, account.id)
    {:ok, token} = AgathosDaimon.register_adapter(resident.id, "claude-code", "brain", actor)
    {:ok, account: account, resident: resident, token: token, actor: actor}
  end

  defp as_adapter(conn, token), do: put_req_header(conn, "authorization", "Bearer " <> token)

  defp rpc(conn, token, method, params, id \\ 1) do
    conn
    |> as_adapter(token)
    |> post("/mcp", %{jsonrpc: "2.0", id: id, method: method, params: params})
  end

  test "18: MCP counts a turn-required refusal, never a nameless request", ctx do
    rpc(ctx.conn, ctx.token, "tools/call", %{}) |> json_response(200)

    assert %{"result" => %{"content" => [%{"text" => "No turn is open" <> _}]}} =
             rpc(ctx.conn, ctx.token, "tools/call", %{
               name: "bookmark",
               arguments: %{action: "add"}
             })
             |> json_response(200)

    assert [
             %{
               family: "bookmark",
               action: "add",
               kind: "write",
               outcome: "refused",
               turn_kind: "unclassified",
               model: "unrecorded"
             }
           ] = eventually(fn -> ToolUse.own(ctx.resident.id, %{}) end)

    assert %{"result" => %{"content" => [%{"text" => text}]}} =
             rpc(ctx.conn, ctx.token, "tools/call", %{
               name: "platform",
               arguments: %{action: "tool_use"}
             })
             |> json_response(200)

    assert text =~ "bookmark add · write · refused · unclassified · unrecorded"
  end

  test "coders get ordinary MCP tools and cannot invoke reserved tools by name", ctx do
    id = ctx.resident.id
    Fixtures.agreed!(id, ctx.account.id)

    assert %{"result" => %{"tools" => brain_tools}} =
             ctx.conn |> rpc(ctx.token, "tools/list", %{}) |> json_response(200)

    assert Enum.any?(brain_tools, &(&1["name"] == "contract"))

    for adapter <- ~w(coder-codex coder-claude-code coding-agent) do
      {:ok, token} = AgathosDaimon.register_adapter(id, adapter, "brain", ctx.actor)

      assert %{"result" => %{"tools" => tools}} =
               ctx.conn |> rpc(token, "tools/list", %{}) |> json_response(200)

      names = Enum.map(tools, & &1["name"])
      assert "queue" in names
      assert "bookmark" in names
      assert "soul" in names
      agreement = Enum.find(tools, &(&1["name"] == "contract"))
      assert agreement["description"] =~ "custody_receipts"
      refute agreement["description"] =~ "- propose:"

      for {family, action} <- [
            {"soul", "edit"},
            {"contract", "propose"},
            {"succession", "consent"}
          ] do
        assert %{"result" => %{"content" => [%{"text" => message}]}} =
                 ctx.conn
                 |> rpc(token, "tools/call", %{name: family, arguments: %{action: action}})
                 |> json_response(200)

        assert message =~ "reserves this action for the resident"
      end

      assert %{"result" => %{"content" => [%{"text" => "Not done" <> _}]}} =
               ctx.conn
               |> rpc(token, "tools/call", %{name: "bookmark_add"})
               |> json_response(200)
    end
  end

  test "MCP lists typed family arguments even for folded families", ctx do
    Fixtures.agreed!(ctx.resident.id, ctx.account.id)

    assert %{"result" => %{"tools" => tools}} =
             ctx.conn |> rpc(ctx.token, "tools/list", %{}) |> json_response(200)

    assert %{"description" => "letter tools. Call action: help to list actions."} =
             Enum.find(tools, &(&1["name"] == "letter"))

    schemas = Map.new(tools, &{&1["name"], &1["inputSchema"]})

    assert %{"type" => "array", "items" => %{"type" => "object"}} =
             schemas["document"]["properties"]["edits"]

    assert %{"type" => "array", "items" => %{"type" => "array"}} =
             schemas["queue"]["properties"]["layers"]

    assert %{"type" => "object"} = schemas["queue"]["properties"]["slots"]
    assert %{"type" => "object"} = schemas["queue"]["properties"]["roles"]
    assert %{"type" => "string"} = schemas["letter"]["properties"]["text"]
    assert %{"type" => "string"} = schemas["household"]["properties"]["path"]
    assert %{"type" => "string"} = schemas["household"]["properties"]["since"]
    assert %{"type" => "string"} = schemas["research"]["properties"]["question"]

    edit =
      Enum.find(schemas["document"]["oneOf"], &(&1["properties"]["action"]["const"] == "edit"))

    assert "edits" in edit["required"]
    assert "new" in edit["properties"]["edits"]["items"]["required"]
  end

  test "MCP applies structured document edits and names malformed nested fields", ctx do
    id = ctx.resident.id
    path = "design/note.md"

    %{"key" => key} =
      ctx.conn
      |> as_adapter(ctx.token)
      |> post("/v1/residents/#{id}/sessions", %{kind: "main"})
      |> json_response(201)

    %{"turn_ref" => turn} =
      ctx.conn
      |> as_adapter(ctx.token)
      |> post("/v1/residents/#{id}/turn-start", %{session_key: key})
      |> json_response(201)

    document = fn args ->
      assert %{"result" => %{"content" => [%{"text" => text}]}} =
               ctx.conn
               |> rpc(ctx.token, "tools/call", %{
                 name: "document",
                 arguments: Map.merge(args, %{path: path, turn: turn})
               })
               |> json_response(200)

      text
    end

    assert document.(%{action: "write", content: "# Note\n\nOld words once."}) =~ path
    assert document.(%{action: "edit", edits: [%{old: "Old", new: "New"}]}) =~ path
    assert {:ok, %{content: content}} = Oneiroi.Seshat.read(id, path)
    assert content =~ "New words once."

    for {edits, field} <- [{[%{old: "New"}], "edits[1].new"}, {["New"], "edits[1]"}] do
      assert "Not done" <> reason = document.(%{action: "edit", edits: edits})
      assert reason =~ field
      assert {:ok, %{content: ^content}} = Oneiroi.Seshat.read(id, path)
    end
  end

  test "memory use keeps the learning subject apart from MCP turn attribution", ctx do
    id = ctx.resident.id

    %{"key" => key} =
      ctx.conn
      |> as_adapter(ctx.token)
      |> post("/v1/residents/#{id}/sessions", %{kind: "main"})
      |> json_response(201)

    %{"turn_ref" => source} =
      ctx.conn
      |> as_adapter(ctx.token)
      |> post("/v1/residents/#{id}/turn-start", %{session_key: key})
      |> json_response(201)

    assert %{
             "result" => %{
               "content" => [%{"text" => text}],
               "_meta" => %{"oneiroi/turn" => %{"ref" => ^source, "rule" => "named"}}
             }
           } =
             ctx.conn
             |> rpc(ctx.token, "tools/call", %{
               name: "memory",
               arguments: %{action: "use", turn: "no-learning-here", source_turn: source}
             })
             |> json_response(200)

    assert text =~ "no learning is recorded for turn no-learning-here"
  end

  test "an adapter opens its session, starts a turn, bookmarks over MCP against it, and captures the turn",
       ctx do
    id = ctx.resident.id

    assert %{"key" => key} =
             ctx.conn
             |> as_adapter(ctx.token)
             |> post("/v1/residents/#{id}/sessions", %{kind: "main"})
             |> json_response(201)

    # Sent as `main`, as a plugin built before the kind sends it, and
    # opened as the adapter's own conversation (kumbukumbu#40).
    assert [%{adapter: "claude-code", kind: "adapter", participants: [party]}] =
             Kumbukumbu.sessions({:resident, id})

    assert party == ctx.account.id

    assert %{"turn_ref" => ref} =
             ctx.conn
             |> as_adapter(ctx.token)
             |> post("/v1/residents/#{id}/turn-start", %{session_key: key})
             |> json_response(201)

    assert {^key, ^ref} = Kumbukumbu.open_turn(id, "claude-code")

    assert %{
             "result" => %{
               "protocolVersion" => "2025-06-18",
               "serverInfo" => %{"name" => "oneiroi"}
             }
           } =
             ctx.conn |> rpc(ctx.token, "initialize", %{}) |> json_response(200)

    assert ctx.conn
           |> as_adapter(ctx.token)
           |> post("/mcp", %{jsonrpc: "2.0", method: "notifications/initialized"})
           |> response(202)

    assert %{"result" => %{"tools" => tools}} =
             ctx.conn |> rpc(ctx.token, "tools/list", %{}) |> json_response(200)

    assert Enum.any?(tools, &(&1["name"] == "bookmark" and is_map(&1["inputSchema"])))

    # The brain role's reads include the whole-document read.
    assert %{"inputSchema" => %{"required" => ["action"]}} =
             Enum.find(tools, &(&1["name"] == "library"))

    refute Enum.any?(tools, &(&1["name"] =~ "regression"))

    assert %{"result" => %{"content" => [%{"type" => "text", "text" => "Bookmarked as #1."}]}} =
             ctx.conn
             |> rpc(ctx.token, "tools/call", %{
               name: "bookmark",
               arguments: %{action: "add", line: "she asked", summary: "the ask"}
             })
             |> json_response(200)

    assert [%{number: 1, anchor_ref: ^ref, session_key: ^key}] = Kumbukumbu.bookmarks(id)

    # The prefix is the session's: the prompt and the files, not the index.
    assert %{"text" => prefix, "digest" => "prompt=" <> _, "part" => 1, "parts" => 1} =
             ctx.conn
             |> as_adapter(ctx.token)
             |> get("/v1/residents/#{id}/context", %{runtime: "claude-code"})
             |> json_response(200)

    assert prefix =~ "You are Lily"
    assert prefix =~ "mcp__plugin_oneiroi_oneiroi__bookmark"
    refute prefix =~ "mcp__plugin_oneiroi_oneiroi__bookmark_add"
    refute prefix =~ "she asked"
    # The writing room runs Claude Code but is no coder's adapter: its
    # token's adapter rides the request, so no coder's identity (brain#191).
    refute prefix =~ "oneiroi:identity"

    # Supply a key so the opening can reach the ranked index (kumbukumbu#230).
    :ok = Oneiroi.Gaia.store_key(ctx.account.id, "sk-or-test", ctx.actor)

    assert %{"turn_ref" => next, "text" => turn_text, "drew_on" => drew_on} =
             ctx.conn
             |> as_adapter(ctx.token)
             |> post("/v1/residents/#{id}/turn-start", %{
               session_key: key,
               text: "what was it she asked?"
             })
             |> json_response(201)

    # Common recall returns what the words reach, by its canonical
    # citation (kumbukumbu#236).
    assert turn_text =~ "bookmark/1 — she asked"
    refute turn_text =~ "oneiroi:identity"
    assert drew_on > 0
    assert {^key, ^next} = Kumbukumbu.open_turn(id, "claude-code")
    ref = next

    assert %{"turn_ref" => ^ref} =
             ctx.conn
             |> as_adapter(ctx.token)
             |> post("/v1/residents/#{id}/turns", %{
               session_key: key,
               turn_ref: ref,
               started_at: "2026-10-26T12:00:00Z",
               messages: [
                 %{role: "user", content: "remember this", sent_at: "2026-10-26T12:00:00Z"},
                 %{role: "assistant", content: "I will.", sent_at: "2026-10-26T12:00:01Z"}
               ]
             })
             |> json_response(201)

    assert nil == Kumbukumbu.open_turn(id, "claude-code")
    {:ok, _s, [user, reply]} = Kumbukumbu.transcript({:account, ctx.account.id}, key)
    assert user.actor_kind == "witness" and reply.actor_kind == "resident"

    # Without an open turn a tool that needs one says so rather than failing.
    assert %{"result" => %{"content" => [%{"text" => "No turn is open" <> _}]}} =
             ctx.conn
             |> rpc(ctx.token, "tools/call", %{
               name: "bookmark",
               arguments: %{action: "add", line: "x", summary: "y"}
             })
             |> json_response(200)

    assert %{"error" => %{"code" => -32_601}} =
             ctx.conn |> rpc(ctx.token, "nope", %{}) |> json_response(200)

    assert ctx.conn
           |> as_adapter(ctx.token)
           |> post("/mcp", %{hello: "world"})
           |> json_response(400)
  end

  test "an adapter's token reaches nothing else, a hands role gets no tools, and a revoked token is a stranger's",
       ctx do
    id = ctx.resident.id

    # Off the four contract paths an adapter's token is no principal at all.
    assert ctx.conn
           |> as_adapter(ctx.token)
           |> get("/v1/residents/#{id}/bookmarks")
           |> json_response(401)

    assert ctx.conn
           |> as_adapter(ctx.token)
           |> get("/v1/residents/#{id}/sessions")
           |> json_response(401)

    assert ctx.conn |> as_adapter(ctx.token) |> get("/v1/me") |> json_response(401)

    assert ctx.conn
           |> as_adapter(ctx.token)
           |> post("/v1/residents/#{id}/bookmark-proposals", %{})
           |> json_response(401)

    other = Fixtures.resident!(ctx.account)

    assert ctx.conn
           |> as_adapter(ctx.token)
           |> post("/v1/residents/#{other.id}/turn-start", %{session_key: "x"})
           |> json_response(404)

    {:ok, reader} = AgathosDaimon.register_adapter(id, "reader", "reader", ctx.actor)
    assert ctx.conn |> rpc(reader, "tools/list", %{}) |> json_response(401)

    assert ctx.conn
           |> post("/mcp", %{jsonrpc: "2.0", id: 1, method: "ping"})
           |> json_response(401)

    assert {:error, %AgathosDaimon.Error{kind: :agathos_daimon_adapter_invalid}} =
             AgathosDaimon.register_adapter(id, "Bad Name", "brain", ctx.actor)

    assert {:error, %AgathosDaimon.Error{kind: :agathos_daimon_adapter_invalid}} =
             AgathosDaimon.register_adapter(id, "ok", "judge", ctx.actor)

    assert :ok = AgathosDaimon.revoke_adapter(id, "claude-code", ctx.actor)
    assert ctx.conn |> rpc(ctx.token, "ping", %{}) |> json_response(401)

    assert [%{adapter: "claude-code", revoked_at: %DateTime{}}, %{adapter: "reader"}] =
             AgathosDaimon.adapters(id)

    # Registering again rotates: a new token works, the old stays dead.
    {:ok, fresh} = AgathosDaimon.register_adapter(id, "claude-code", "brain", ctx.actor)
    assert %{"result" => %{}} = ctx.conn |> rpc(fresh, "ping", %{}) |> json_response(200)
    assert ctx.conn |> rpc(ctx.token, "ping", %{}) |> json_response(401)
  end

  test "the witness registers and revokes adapters over the API and the token shows once", ctx do
    id = ctx.resident.id

    conn =
      ctx.conn
      |> put_req_header("origin", OneiroiWeb.Endpoint.url())
      |> post("/v1/session", %{email: ctx.account.email, password: Fixtures.password()})
      |> recycle()

    assert %{"token" => token, "role" => "brain"} =
             conn
             |> put_req_header("origin", OneiroiWeb.Endpoint.url())
             |> post("/v1/residents/#{id}/adapters", %{adapter: "laptop", role: "brain"})
             |> json_response(201)

    assert [%{"adapter" => "claude-code"}, %{"adapter" => "laptop", "revoked_at" => nil}] =
             conn |> get("/v1/residents/#{id}/adapters") |> json_response(200)

    refute Enum.any?(
             conn |> get("/v1/residents/#{id}/adapters") |> json_response(200),
             &Map.has_key?(&1, "token")
           )

    assert %{"result" => %{}} = ctx.conn |> rpc(token, "ping", %{}) |> json_response(200)

    assert conn
           |> put_req_header("origin", OneiroiWeb.Endpoint.url())
           |> delete("/v1/residents/#{id}/adapters/laptop")
           |> response(204)

    assert conn
           |> put_req_header("origin", OneiroiWeb.Endpoint.url())
           |> delete("/v1/residents/#{id}/adapters/laptop")
           |> json_response(404)

    # Each as the client's Adapter (apsu#49), the revoked one's instant set.
    spec = OneiroiWeb.ApiSpec.spec()
    adapters = conn |> get("/v1/residents/#{id}/adapters") |> json_response(200)
    assert %{"revoked_at" => revoked} = Enum.find(adapters, &(&1["adapter"] == "laptop"))
    assert is_binary(revoked)
    Enum.each(adapters, &OpenApiSpex.TestAssertions.assert_schema(&1, "Adapter", spec))

    assert ctx.conn |> rpc(token, "ping", %{}) |> json_response(401)
  end
end
