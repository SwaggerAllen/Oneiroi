defmodule Oneiroi.Truss.LinkTest do
  @moduledoc """
  The platform's end of the truss socket (truss#4, #6), driven frame by
  frame as the socket process drives it: acks and handled-once replay,
  malformed frames, the hello pin and registered coders.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Fixtures
  alias Oneiroi.Scope
  alias Oneiroi.Truss
  alias Oneiroi.Truss.Store
  alias Oneiroi.TrussContract.Message

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    {:ok, token, registration} = Truss.register_daemon(account.id, "andre-pc", actor)
    {:ok, link} = Truss.authenticate(token)
    :ok = PubSub.subscribe(:truss, :daemons)

    {:ok,
     account: account,
     resident: resident,
     actor: actor,
     token: token,
     registration: registration,
     link: link}
  end

  defp uuid, do: Ecto.UUID.generate()

  defp frame(link, map) do
    Truss.frame(JSON.encode!(map), link)
  end

  defp hello(link, coders, delegations \\ [], daemon_id \\ nil) do
    frame(link, %{
      "type" => "hello",
      "msg_id" => uuid(),
      "daemon_id" => daemon_id || "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d",
      "machine" => "andre-pc",
      "version" => "0.1.0",
      "coders" => coders,
      "delegations" => delegations
    })
  end

  test "only a truss token opens the socket", %{account: account, actor: actor} do
    {:ok, full, _hash} = Oneiroi.Gaia.issue_token(account.id, "script", actor)
    assert Truss.authenticate(full) == :error
    assert Truss.authenticate("nope") == :error
    assert Truss.authenticate(nil) == :error
  end

  test "the registration lists the machine, offline until the socket is held", ctx do
    assert [%{machine: "andre-pc", online: false, daemon_id: nil}] = Truss.daemons(ctx.account.id)
    :ok = Truss.connected(ctx.link)
    assert [%{online: true}] = Truss.daemons(ctx.account.id)
    :ok = Truss.disconnected(ctx.link)
    assert [%{online: false}] = Truss.daemons(ctx.account.id)
  end

  test "a hello is acked, pins the daemon id and records its coders; another id is closed", ctx do
    coders = [
      %{
        "slug" => ctx.resident.slug,
        "runtime" => "codex",
        "session_key" => "s_1",
        "idle" => false
      }
    ]

    assert {[%Message.Ack{status: "ok"}], link, :ok} = hello(ctx.link, coders)
    assert link.daemon_id == "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d"

    assert [%{daemon_id: "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d", version: "0.1.0"}] =
             Truss.daemons(ctx.account.id)

    assert [%{session_key: "s_1", idle: false}] =
             Scope.account(ctx.account.id, fn -> Store.coders(link.token_hash) end)

    assert {[%Message.Ack{}], _link, :close} =
             hello(link, coders, [], "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d")
  end

  test "a malformed frame is dropped, answered malformed when its msg_id can be read", ctx do
    msg_id = uuid()

    assert {[%Message.Ack{msg_id: ^msg_id, status: "malformed", reason: reason}], _, :ok} =
             frame(ctx.link, %{"type" => "state", "msg_id" => msg_id, "slug" => "x"})

    assert reason =~ "slug"
    assert {[], _, :ok} = Truss.frame("not json", ctx.link)
    # A platform-to-daemon kind is not one the daemon may send.
    assert {[%Message.Ack{status: "malformed"}], _, :ok} =
             frame(ctx.link, %{"type" => "revoke", "msg_id" => msg_id})
  end

  test "a revoke stops the daemon's token and tells its socket", ctx do
    hash = ctx.link.token_hash
    assert :ok = Truss.revoke_daemon(ctx.account.id, hash, ctx.actor)
    assert_receive {:oneiroi, _, {:revoke, ^hash}, _}
    assert Truss.authenticate(ctx.token) == :error
    assert [] = Truss.daemons(ctx.account.id)

    assert {:error, %{kind: :truss_no_such_daemon}} =
             Truss.revoke_daemon(ctx.account.id, hash, ctx.actor)
  end
end
