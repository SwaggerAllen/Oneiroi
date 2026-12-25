defmodule Oneiroi.Brain.MCPCallTest do
  @moduledoc "One export for an MCP tool call and one for a listing (`Oneiroi.Brain.mcp_call/5`, `mcp_list/3`): the call lands on the adapter's open turn, refuses a turn-needing call with none open, drops a call carrying the safe word, and a runner with nothing leased or a pinned turn not its own is refused by name."
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Oneiroi.Actor.new(:witness, account.id)
    {:ok, token} = AgathosDaimon.register_adapter(resident.id, "claude-code", "brain", actor)
    {:ok, adapter} = AgathosDaimon.authenticate_adapter(token)
    {:ok, resident: resident, token: token, adapter: adapter, actor: actor}
  end

  defp as_adapter(conn, token), do: put_req_header(conn, "authorization", "Bearer " <> token)

  defp text(%{content: [%{type: "text", text: text}]}), do: text

  test "a turn-needing call with no turn open is answered in words, on no turn", ctx do
    assert {:ok,
            %{isError: false, _meta: %{"oneiroi/turn" => %{ref: nil, rule: "none"}}} = result} =
             Brain.mcp_call(
               ctx.adapter,
               "bookmark",
               %{"arguments" => %{"action" => "add"}},
               nil,
               nil
             )

    assert text(result) =~ "No turn is open"
    assert [] = Kumbukumbu.bookmarks(ctx.resident.id)
  end

  test "a call lands on the adapter's open turn and the turn argument is taken off", ctx do
    id = ctx.resident.id

    %{"key" => key} =
      ctx.conn
      |> as_adapter(ctx.token)
      |> post("/v1/residents/#{id}/sessions", %{kind: "main"})
      |> json_response(201)

    %{"turn_ref" => ref} =
      ctx.conn
      |> as_adapter(ctx.token)
      |> post("/v1/residents/#{id}/turn-start", %{session_key: key})
      |> json_response(201)

    assert {:ok, tools} = Brain.mcp_list(ctx.adapter, %{}, nil)
    assert Enum.any?(tools, &(&1.name == "bookmark"))

    params = %{
      "arguments" => %{
        "action" => "add",
        "line" => "she asked",
        "summary" => "the ask",
        "turn" => ref
      }
    }

    assert {:ok,
            %{isError: false, _meta: %{"oneiroi/turn" => %{ref: ^ref, rule: "named"}}} =
              result} = Brain.mcp_call(ctx.adapter, "bookmark", params, "rpc:1", nil)

    assert text(result) == "Bookmarked as #1."
    assert [%{number: 1, anchor_ref: ^ref, session_key: ^key}] = Kumbukumbu.bookmarks(id)
  end

  test "a call carrying the safe word is dropped and runs nothing", ctx do
    word = String.upcase("ouroboros")

    params = %{"arguments" => %{"action" => "add", "line" => word, "summary" => "s"}}

    assert {:ok, %{isError: true} = result} =
             Brain.mcp_call(ctx.adapter, "bookmark", params, nil, nil)

    refute text(result) =~ "No turn is open"
    assert [] = Kumbukumbu.bookmarks(ctx.resident.id)
  end

  test "a runner holding no turn is refused, and a pinned turn not on the board by name", ctx do
    {:ok, token} = AgathosDaimon.register_adapter(ctx.resident.id, "runner", "runner", ctx.actor)
    {:ok, runner} = AgathosDaimon.authenticate_adapter(token)

    assert {:ok, %{isError: true} = result} =
             Brain.mcp_call(runner, "bookmark", %{"arguments" => %{"action" => "list"}}, nil, nil)

    assert text(result) == "No turn of yours is leased to this runner."

    assert {:ok, %{isError: true} = pinned} =
             Brain.mcp_call(runner, "bookmark", %{"arguments" => %{}}, nil, "ref-nowhere-0001")

    assert text(pinned) =~ "ref-nowhere-0001"
    assert text(pinned) =~ "not on the board"

    assert {:refused, refusal} = Brain.mcp_list(runner, %{}, "ref-nowhere-0001")
    assert refusal =~ "not on the board"
  end
end
