defmodule OneiroiWeb.OriginTest do
  @moduledoc """
  apsu#60 at the edge: a browser mutation (login included) and a socket
  upgrade are admitted from the primary and from each listed origin,
  and refused from any other, matched on the whole origin. A mutation
  with no `Origin` is refused; an upgrade with none, a script's, is
  admitted on its token (brain#6).
  """
  use OneiroiWeb.ConnCase, async: true

  import ExUnit.CaptureLog

  alias Oneiroi.Fixtures
  alias Phoenix.Socket.Transport

  @listed ["https://oneiroi.ai", "https://staging.oneiroi.ai:8443"]
  @meaning "a mutation from a browser must carry one of the endpoint's accepted origins"

  setup do
    configure(%{{:apsu, :also_accept_origins} => @listed})
    {:ok, account: Fixtures.account!()}
  end

  defp login(origin, account) do
    build_conn()
    |> put_req_header("origin", origin)
    |> post("/v1/session", %{email: account.email, password: Fixtures.password()})
  end

  defp write(conn, origin, slug) do
    conn
    |> recycle()
    |> put_req_header("origin", origin)
    |> post("/v1/residents", %{name: "Lily", slug: slug})
  end

  test "a login and a write are admitted from the primary and from each listed origin", ctx do
    for {origin, i} <- Enum.with_index(["https://oneiroi.test" | @listed]) do
      conn = login(origin, ctx.account)
      assert conn.status == 201, origin
      assert conn |> write(origin, "lily-#{i}") |> json_response(201)
    end
  end

  test "a lookalike, plain http, another port, an unlisted www and no Origin are refused, saying why",
       ctx do
    for origin <- [
          "https://oneiroi.ai.evil.test",
          "http://oneiroi.ai",
          "https://oneiroi.ai:8443",
          "https://www.oneiroi.ai",
          "https://staging.oneiroi.ai"
        ] do
      assert %{"error" => %{"kind" => "origin_refused", "meaning" => @meaning}} =
               origin |> login(ctx.account) |> json_response(403),
             origin
    end

    assert %{"error" => %{"meaning" => @meaning}} =
             build_conn()
             |> post("/v1/session", %{email: ctx.account.email, password: Fixtures.password()})
             |> json_response(403)

    # Signed in on an accepted origin, a write from a foreign one is refused too.
    conn = login("https://oneiroi.ai", ctx.account)

    assert %{"error" => %{"meaning" => @meaning}} =
             conn |> write("https://oneiroi.ai.evil.test", "lily-x") |> json_response(403)
  end

  defp upgrade(origin) do
    conn = build_conn(:get, "/socket/websocket")
    conn = if origin, do: put_req_header(conn, "origin", origin), else: conn
    Transport.check_origin(conn, OneiroiWeb.UserSocket, OneiroiWeb.Endpoint, [], & &1)
  end

  test "the socket admits each accepted origin and an upgrade with none, and refuses a foreign one" do
    for origin <- ["https://oneiroi.test", "https://oneiroi.test:443" | @listed] do
      refute upgrade(origin).halted, origin
    end

    # A script's upgrade carries no Origin; its token is its proof.
    refute upgrade(nil).halted

    # Phoenix logs each refusal; captured so the suite's output stays its own.
    capture_log(fn ->
      for origin <- [
            "https://oneiroi.ai.evil.test",
            "http://oneiroi.ai",
            "https://oneiroi.ai:444",
            "https://www.oneiroi.ai"
          ] do
        conn = upgrade(origin)
        assert conn.halted, origin
        assert conn.status == 403
      end
    end)
  end
end
