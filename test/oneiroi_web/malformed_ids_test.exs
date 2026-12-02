defmodule OneiroiWeb.MalformedIdsTest do
  @moduledoc "A malformed number in the path is refused by name at the edge (apsu#43): never read as 0, never a 500."
  use OneiroiWeb.ConnCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Fixtures
  alias OneiroiWeb.Plugs.Ids

  setup do
    Sandbox.start_owner!(Oneiroi.Repo, shared: true)
    |> then(&on_exit(fn -> Sandbox.stop_owner(&1) end))

    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    {:ok, conn: login(account), id: resident.id}
  end

  # One route of each controller the review named as reading garbage as
  # 0 (memory, character, judgement), and a reply, a task and a version.
  test "a number that is not one is refused, naming the segment", %{conn: conn, id: id} do
    for {method, path, segment} <- [
          {:get, "/v1/residents/#{id}/bookmarks/abc", "number"},
          {:post, "/v1/residents/#{id}/bookmarks/1x/pin", "number"},
          {:post, "/v1/residents/#{id}/habits/-1/affirm", "number"},
          {:post, "/v1/residents/#{id}/predictions/1.5/resolve", "number"},
          {:post, "/v1/residents/#{id}/replies/99999999999/sent", "number"},
          {:post, "/v1/residents/#{id}/agreement/proposals/v2/decision", "version"},
          {:post, "/v1/residents/#{id}/succession/drafts/one/endorse", "draft"},
          {:get, "/v1/household/queue/tasks/%20", "number"}
        ] do
      body = conn |> dispatch(@endpoint, method, path, %{}) |> json_response(422)

      assert %{"error" => %{"kind" => "malformed_id", "site" => "web_ids_malformed"}} = body,
             "#{method} #{path}"

      assert body["error"]["meaning"] =~ "path's #{segment} is not a whole number"
    end
  end

  test "a well-formed number passes to the controller as before", %{conn: conn, id: id} do
    refute conn |> get("/v1/residents/#{id}/bookmarks/7") |> json_response(404) |> malformed?()
  end

  test "a stranger is told 401 before the number is read", %{id: id} do
    assert build_conn() |> get("/v1/residents/#{id}/bookmarks/abc") |> json_response(401)
  end

  test "a pin's evidence that is not a number is refused by name", %{conn: conn, id: id} do
    assert %{
             "error" => %{
               "kind" => "malformed_id",
               "site" => "web_memory_pin_evidences_malformed"
             }
           } =
             conn
             |> post("/v1/residents/#{id}/bookmarks/1/pin", %{evidences: "two"})
             |> json_response(422)
  end

  defp malformed?(%{"error" => %{"kind" => kind}}), do: kind == "malformed_id"

  test "what counts as a number" do
    assert Ids.number?("0")
    assert Ids.number?("2147483647")
    refute Ids.number?("2147483648")
    refute Ids.number?("")
    refute Ids.number?("+1")
    refute Ids.number?("1 ")
  end
end
