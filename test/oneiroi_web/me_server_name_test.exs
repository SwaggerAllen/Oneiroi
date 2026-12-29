defmodule OneiroiWeb.MeServerNameTest do
  @moduledoc """
  The account read names this server, for citations (gaia#88): the value
  apsu#64 reads, the same for every account, or null while it is unset.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Fixtures

  test "the account read carries this server's name, and a rename at the next read" do
    conn = login(Fixtures.account!())

    configure(%{{:apsu, :server_name} => "home.example"})
    assert %{"server" => "home.example"} = conn |> get("/v1/me") |> json_response(200)

    configure(%{{:apsu, :server_name} => "renamed.example"})
    assert %{"server" => "renamed.example"} = conn |> get("/v1/me") |> json_response(200)

    other = login(Fixtures.account!())
    assert %{"server" => "renamed.example"} = other |> get("/v1/me") |> json_response(200)
  end

  test "null while no name is set" do
    configure(%{{:apsu, :server_name} => nil})

    assert %{"server" => nil} =
             Fixtures.account!() |> login() |> get("/v1/me") |> json_response(200)
  end
end
