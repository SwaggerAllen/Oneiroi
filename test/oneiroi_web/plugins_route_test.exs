defmodule OneiroiWeb.PluginsRouteTest do
  @moduledoc """
  The Plugins page's read (brain#68): the catalog and the open proposals,
  as JSON. Found in production 2026-11-21: with one proposal open, the
  route crashed encoding the proposal's row, and the page had been down
  since the first proposal of 11-19. With it, the resident's other pages
  beside her (kinds, routes, one of her threads), each held to the schema
  its client type is generated from (apsu#49).
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)

    conn =
      login(account)

    {:ok, conn: conn, id: resident.id, account_id: account.id}
  end

  test "with a proposal open, the page reads it as JSON", ctx do
    lily = Actor.new(:resident, ctx.id)
    # The first read carries her slots on, as the page's first load does.
    _ = Oneiroi.Brain.plugins(ctx.id)

    {:ok, n} =
      Oneiroi.Brain.propose_plugin(ctx.id, "madeleine", "off", "His word: quieter.", lily)

    body = ctx.conn |> get("/v1/residents/#{ctx.id}/plugins") |> json_response(200)
    assert %{"plugins" => [_ | _], "proposals" => [proposal]} = body
    assert_schema(body, "PluginsData", OneiroiWeb.ApiSpec.spec())

    assert %{
             "number" => ^n,
             "key" => "madeleine",
             "change" => "off",
             "note" => "His word: quieter."
           } =
             proposal

    refute Map.has_key?(proposal, "__meta__")
  end

  test "her kinds, with a gate proposal, answer in their schema", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    path = "/v1/residents/#{ctx.id}/kinds"
    %{"kinds" => kinds} = ctx.conn |> get(path) |> json_response(200)

    case Enum.find(kinds, &(&1["gated"] and &1["approvable"])) do
      nil ->
        :ok

      %{"kind" => kind} ->
        ctx.conn
        |> post("#{path}/#{kind}/gate", %{approvable: false, note: "let it through"})
        |> json_response(200)
    end

    body = ctx.conn |> get(path) |> json_response(200)
    assert %{"kinds" => [_ | _]} = body
    assert_schema(body, "KindsData", spec)
  end

  test "her routes and profiles answer in their schema", ctx do
    body = ctx.conn |> get("/v1/residents/#{ctx.id}/routes") |> json_response(200)
    assert %{"routes" => [_ | _], "profiles" => [_ | _]} = body
    assert_schema(body, "RoutesData", OneiroiWeb.ApiSpec.spec())
  end

  test "Copy citation 24 — Her own thread (server)", ctx do
    witness = Actor.new(:witness, ctx.account_id)
    lily = Actor.new(:resident, ctx.id)
    {:ok, _} = Oneiroi.Seshat.write(ctx.id, "design/on.md", "A note.", lily)

    {:ok, %{path: thread}} =
      Oneiroi.Seshat.thread_post(witness, ctx.id, %{
        "doc" => "design/on.md",
        "title" => "On the note",
        "content" => "A word."
      })

    {:ok, _} = Oneiroi.Seshat.thread_reply(lily, ctx.id, thread, %{"content" => "Answered."})

    {:ok, _} = Oneiroi.Seshat.thread_reply(witness, ctx.id, thread, %{"content" => "Again."})

    body =
      ctx.conn
      |> get("/v1/residents/#{ctx.id}/threads/read", %{path: thread})
      |> json_response(200)

    refute Map.has_key?(body, "commit")

    assert %{
             "trunk" => _,
             "replies" => [%{"number" => 1}, %{"number" => 2}],
             "doc" => %{"present" => true}
           } = body

    assert_schema(body, "ResidentThread", OneiroiWeb.ApiSpec.spec())
  end
end
