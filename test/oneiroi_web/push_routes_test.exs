defmodule OneiroiWeb.PushRoutesTest do
  @moduledoc """
  gaia#68 at the edge: a device subscribed from a browser records the
  accepted origin its request carried; the account's own read lists each
  subscription with its origin, instant and endpoint; and any one is
  turned off by its endpoint from any accepted origin, the others kept.
  """
  # Sync: the push fake keeps its deliveries in one global term.
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia.Push.Fake

  @apple "https://web.push.apple.com/one-origin"
  @fcm "https://fcm.googleapis.com/fcm/send/other-origin"
  @listed "https://oneiroi.ai"

  setup do
    Fake.clear()
    on_exit(&Fake.clear/0)
    configure(%{{:apsu, :also_accept_origins} => [@listed]})
    {:ok, account: Fixtures.account!()}
  end

  defp from(origin, account) do
    build_conn()
    |> put_req_header("origin", origin)
    |> post("/v1/session", %{email: account.email, password: Fixtures.password()})
    |> recycle()
    |> put_req_header("origin", origin)
  end

  test "each origin's subscription is recorded and listed with it, and turned off alone", ctx do
    primary = OneiroiWeb.Endpoint.url()
    old = from(primary, ctx.account)
    new = from(@listed, ctx.account)

    assert old |> post("/v1/me/push", %{endpoint: @apple}) |> response(204)
    assert new |> post("/v1/me/push", %{endpoint: @fcm}) |> response(204)

    assert %{"devices" => 2, "subscriptions" => subs} =
             old |> get("/v1/me/push") |> json_response(200)

    # The fake clock gives both one instant; read in a fixed order.
    [a, b] = Enum.sort_by(subs, & &1["endpoint"], :desc)

    assert %{"endpoint" => @apple, "origin" => ^primary, "subscribed_at" => at} = a
    assert {:ok, _, _} = DateTime.from_iso8601(at)
    assert %{"endpoint" => @fcm, "origin" => @listed} = b

    # The test push says how each went under the same labels.
    assert %{"sent" => sent} = new |> post("/v1/me/push/test") |> json_response(200)

    assert [
             %{"endpoint" => @apple, "origin" => ^primary, "result" => "delivered"},
             %{"endpoint" => @fcm, "origin" => @listed, "result" => "delivered"}
           ] = Enum.sort_by(sent, & &1["endpoint"], :desc)

    # Turned off from the other origin: that subscription alone.
    assert new |> delete("/v1/me/push", %{endpoint: @apple}) |> response(204)

    assert %{"devices" => 1, "subscriptions" => [%{"endpoint" => @fcm}]} =
             old |> get("/v1/me/push") |> json_response(200)

    Fake.clear()

    assert %{"sent" => [%{"endpoint" => @fcm}]} =
             old |> post("/v1/me/push/test") |> json_response(200)

    assert Fake.sent() == [@fcm]
  end

  test "a token's subscription with no Origin, or a foreign one, records none", ctx do
    {:ok, token, _} =
      Oneiroi.Gaia.issue_token(ctx.account.id, "t", Oneiroi.Actor.new(:witness, ctx.account.id))

    conn = put_req_header(build_conn(), "authorization", "Bearer " <> token)
    assert conn |> post("/v1/me/push", %{endpoint: @apple}) |> response(204)

    assert conn
           |> put_req_header("origin", "https://oneiroi.ai.evil.test")
           |> post("/v1/me/push", %{endpoint: @fcm})
           |> response(204)

    assert %{"subscriptions" => subs} = conn |> get("/v1/me/push") |> json_response(200)
    assert Enum.map(subs, & &1["origin"]) == [nil, nil]
  end
end
