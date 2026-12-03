defmodule OneiroiWeb.RunnerRoutesTest do
  @moduledoc """
  brain#154 to #160: the runner's contract is declared before it is
  built. Every route answers 501 `brain_runner_not_built`, and every
  shape both sides build against is in the document.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", Actor.new(:witness, account.id))
    {:ok, id: resident.id, token: token}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  test "every runner route answers that it is not built yet", ctx do
    base = "/v1/residents/#{ctx.id}"

    for {verb, path} <- [
          {:get, "/runtime"},
          {:put, "/runtime"},
          {:get, "/runner/next"},
          {:post, "/runner/heartbeat"},
          {:post, "/runner/turns/t-1/start"},
          {:post, "/runner/turns/t-1/status"},
          {:post, "/runner/turns/t-1/complete"},
          {:post, "/runner/turns/t-1/failed"}
        ] do
      conn = dispatch(as(ctx.token), @endpoint, verb, base <> path, %{})

      assert %{"error" => %{"kind" => "brain_runner_not_built"}} = json_response(conn, 501),
             "#{verb} #{path}"
    end
  end

  test "the contract's shapes are in the document" do
    schemas = OneiroiWeb.ApiSpec.spec().components.schemas

    for name <-
          ~w(ResidentRuntime ResidentRuntimeSet RunnerTurn RunnerContext RunnerStatus RunnerComplete RunnerFailed RunnerOutcome RunnerHeartbeat RunnerAlive),
        do: assert(Map.has_key?(schemas, name), name)
  end
end
