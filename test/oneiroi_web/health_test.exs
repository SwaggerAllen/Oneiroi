defmodule OneiroiWeb.HealthTest do
  use OneiroiWeb.ConnCase, async: true

  # SPIKE (refactor A4): the suite's sandbox is manual now; this read the
  # database through an auto checkout before, outside every sandbox.
  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Oneiroi.Repo, shared: false)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
  end

  test "/health reports the sha and every system's readiness", %{conn: conn} do
    conn = get(conn, "/health")

    assert conn.status == 200

    assert %{"ok" => true, "sha" => sha, "components" => %{"apsu" => true}} =
             json_response(conn, 200)

    assert is_binary(sha)
  end

  test "anything else reaches the router and its 404", %{conn: conn} do
    assert get(conn, "/nothing-here").status == 404
  end
end
