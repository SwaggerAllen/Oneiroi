defmodule OneiroiWeb.ConnCase do
  @moduledoc "The case for tests that drive the endpoint in process."
  use ExUnit.CaseTemplate

  # Its own boundary, so its login can take the fixtures' password; the
  # web layer never depends on it.
  use Boundary, top_level?: true, deps: [OneiroiWeb, Oneiroi.Fixtures, Phoenix, Plug]

  using do
    quote do
      @endpoint OneiroiWeb.Endpoint

      import Plug.Conn
      import Phoenix.ConnTest
      import OneiroiWeb.ConnCase
      import Oneiroi.DataCase, only: [drain: 1, drain: 2, eventually: 1, eventually: 2]
    end
  end

  setup _tags do
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc """
  A conn signed in as `account` (`Oneiroi.Fixtures.account!/1`): the
  session POST with the endpoint's own origin, recycled so its cookie
  rides the next request, and the origin set again for that request.
  """
  def login(account) do
    origin = OneiroiWeb.Endpoint.url()

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("origin", origin)
    |> Phoenix.ConnTest.dispatch(OneiroiWeb.Endpoint, :post, "/v1/session", %{
      email: account.email,
      password: Oneiroi.Fixtures.password()
    })
    |> Phoenix.ConnTest.recycle()
    |> Plug.Conn.put_req_header("origin", origin)
  end
end
