defmodule OneiroiWeb.TrussRoutesTest do
  @moduledoc """
  The witness's truss routes (truss#3, #6): register a daemon (its token
  shown once), list, revoke; answer a coder's permission prompt, first
  answer winning. A scoped token, the daemon's own among them, is
  refused here as it is everywhere else on /v1.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Fixtures
  alias Oneiroi.Truss
  alias Oneiroi.TrussContract.Message

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", actor)
    {:ok, account: account, resident: resident, token: token}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  test "register shows the token once; the list has the machine; revoke takes it away", ctx do
    assert %{"token" => daemon_token, "registration" => %{"machine" => "andre-pc"} = reg} =
             registered =
             ctx.token
             |> as()
             |> post("/v1/truss/daemons", %{machine: "andre-pc"})
             |> json_response(201)

    # Each answer is what its schema says (apsu#49).
    spec = OneiroiWeb.ApiSpec.spec()
    assert_schema(registered, "TrussRegistered", spec)

    refute Map.has_key?(reg, "token")
    assert {:ok, _link} = Truss.authenticate(daemon_token)

    assert [%{"machine" => "andre-pc", "online" => false, "token_hash" => hash} = listed] =
             ctx.token |> as() |> get("/v1/truss/daemons") |> json_response(200)

    assert_schema(listed, "TrussRegistration", spec)

    # The daemon's token reaches none of the witness's routes: no `/v1`
    # route at all, refused before any controller (contract §9.1).
    assert daemon_token |> as() |> get("/v1/truss/daemons") |> response(401)

    :ok = PubSub.subscribe(:truss, :daemons)
    assert ctx.token |> as() |> delete("/v1/truss/daemons/#{hash}") |> response(204)
    assert_receive {:oneiroi, _, {:revoke, ^hash}, _}
    assert Truss.authenticate(daemon_token) == :error
    assert [] = ctx.token |> as() |> get("/v1/truss/daemons") |> json_response(200)
    assert ctx.token |> as() |> delete("/v1/truss/daemons/#{hash}") |> response(404)
  end

  test "the witness's answer goes to the daemon once; a second is superseded", ctx do
    {:ok, daemon_token, _} =
      Truss.register_daemon(ctx.account.id, "andre-pc", Actor.new(:witness, ctx.account.id))

    {:ok, link} = Truss.authenticate(daemon_token)
    request_id = Ecto.UUID.generate()

    frame = %{
      "type" => "permission_request",
      "msg_id" => Ecto.UUID.generate(),
      "request_id" => request_id,
      "nonce" => "0123456789abcdef0123456789abcdef",
      "slug" => ctx.resident.slug,
      "runtime" => "codex",
      "tool" => "Bash",
      "summary" => "ls",
      "subject" => %{"role" => "primary", "session_key" => "s_1", "turn_id" => "t_1"}
    }

    {[%Message.Ack{status: "ok"}], _, :ok} = Truss.frame(JSON.encode!(frame), link)
    :ok = PubSub.subscribe(:truss, :daemons)

    answer = "/v1/truss/permissions/#{request_id}/answer"

    assert %{"outcome" => "sent"} =
             ctx.token |> as() |> post(answer, %{decision: "allow"}) |> json_response(200)

    assert_receive {:oneiroi, _,
                    {:send, _,
                     %Message.PermissionAnswer{request_id: ^request_id, decision: "allow"}}, _}

    assert %{"outcome" => "superseded"} =
             late = ctx.token |> as() |> post(answer, %{decision: "deny"}) |> json_response(200)

    assert_schema(late, "TrussAnswered", OneiroiWeb.ApiSpec.spec())

    refute_receive {:oneiroi, _, {:send, _, %Message.PermissionAnswer{decision: "deny"}}, _}, 50

    assert ctx.token |> as() |> post(answer, %{decision: "maybe"}) |> response(422)

    assert ctx.token
           |> as()
           |> post("/v1/truss/permissions/#{Ecto.UUID.generate()}/answer", %{decision: "allow"})
           |> response(404)

    # Another account's witness reads nothing of it.
    other = Fixtures.account!()
    {:ok, other_token, _} = Oneiroi.Gaia.issue_token(other.id, "t", Actor.new(:witness, other.id))
    assert other_token |> as() |> post(answer, %{decision: "deny"}) |> response(404)
  end

  test "a daemon's token opens no user socket and no /v1 route but the socket's own", ctx do
    {:ok, daemon_token, _} =
      Truss.register_daemon(ctx.account.id, "andre-pc", Actor.new(:witness, ctx.account.id))

    assert :error =
             OneiroiWeb.UserSocket.connect(
               %{"token" => daemon_token},
               %Phoenix.Socket{endpoint: OneiroiWeb.Endpoint},
               %{}
             )

    assert daemon_token |> as() |> get("/v1/truss/daemons") |> response(401)
  end

  test "a release not built is a 404, and an unknown target too" do
    assert build_conn() |> get("/setup/truss/linux-x86_64") |> response(404)
    assert build_conn() |> get("/setup/truss/windows") |> response(404)
  end
end
