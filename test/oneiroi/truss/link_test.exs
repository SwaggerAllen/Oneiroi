defmodule Oneiroi.Truss.LinkTest do
  @moduledoc """
  The platform's end of the truss socket (truss#4, #6), driven frame by
  frame as the socket process drives it: acks and handled-once replay,
  malformed frames, the hello's pin and coders, and a permission prompt
  from its arrival to its settlement, first answer winning.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  # The source itself: needs_you.ex registers it (assembly's line).
  alias Oneiroi.Brain.NeedsYou.Truss, as: Bell
  alias Oneiroi.Fixtures
  alias Oneiroi.Scope
  alias Oneiroi.Truss
  alias Oneiroi.Truss.Permissions
  alias Oneiroi.Truss.Store
  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message

  @nonce "0123456789abcdef0123456789abcdef"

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

  defp request(link, slug, subject, request_id \\ uuid()) do
    msg_id = uuid()

    result =
      frame(link, %{
        "type" => "permission_request",
        "msg_id" => msg_id,
        "request_id" => request_id,
        "nonce" => @nonce,
        "slug" => slug,
        "runtime" => "codex",
        "tool" => "Bash",
        "summary" => "rm -rf build",
        "subject" => subject
      })

    {request_id, msg_id, result}
  end

  defp primary, do: %{"role" => "primary", "session_key" => "s_1", "turn_id" => "t_1"}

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

  test "a prompt stands on the bell; the first answer goes back with its nonce; a repeat is replayed",
       ctx do
    {request_id, msg_id, {[%Message.Ack{msg_id: msg_id, status: "ok"}], link, :ok}} =
      request(ctx.link, ctx.resident.slug, primary())

    assert [%{kind: "coder_permission", ref: ^request_id, about: about}] =
             Enum.filter(Bell.entries(ctx.resident.id), &(&1.kind == "coder_permission"))

    assert %{role: "primary", runtime: "codex", tool: "Bash", summary: "rm -rf build"} = about

    # The same message again: acked again, nothing recorded twice.
    assert {[%Message.Ack{msg_id: ^msg_id}], _, :ok} =
             frame(link, %{
               "type" => "permission_request",
               "msg_id" => msg_id,
               "request_id" => request_id,
               "nonce" => @nonce,
               "slug" => ctx.resident.slug,
               "runtime" => "codex",
               "tool" => "Bash",
               "summary" => "rm -rf build",
               "subject" => primary()
             })

    assert {:ok, "sent"} = Truss.answer(ctx.account.id, request_id, "allow", ctx.actor)
    hash = link.token_hash

    assert_receive {:oneiroi, _, {:send, ^hash, %Message.PermissionAnswer{} = answer}, _}

    assert %{request_id: ^request_id, nonce: @nonce, decision: "allow", answered_by: "witness"} =
             answer

    assert JSON.decode!(TrussContract.encode(answer))["type"] == "permission_answer"

    # Answered: off the bell; a second tap is superseded.
    assert [] = Enum.filter(Bell.entries(ctx.resident.id), &(&1.kind == "coder_permission"))
    assert {:ok, "superseded"} = Truss.answer(ctx.account.id, request_id, "deny", ctx.actor)

    # Unacknowledged, it goes again on the reconnect's hello.
    assert {[%Message.Ack{}, %Message.PermissionAnswer{msg_id: answer_id}], link, :ok} =
             hello(link, [])

    assert answer_id == answer.msg_id

    assert {[], link, :ok} =
             frame(link, %{
               "type" => "ack",
               "msg_id" => answer_id,
               "status" => "ok",
               "reason" => nil
             })

    assert {[%Message.Ack{}], link, :ok} = hello(link, [])

    # The daemon's report settles it.
    assert {[%Message.Ack{}], _, :ok} =
             frame(link, %{
               "type" => "permission_result",
               "msg_id" => uuid(),
               "request_id" => request_id,
               "outcome" => "applied"
             })

    assert %{state: "settled", outcome: "applied", nonce: nil} =
             Scope.account(ctx.account.id, fn -> Store.prompt(request_id) end)
  end

  test "answered at the machine first: a later tap does nothing and says so", ctx do
    {request_id, _, {_, link, :ok}} = request(ctx.link, ctx.resident.slug, primary())

    frame(link, %{
      "type" => "permission_result",
      "msg_id" => uuid(),
      "request_id" => request_id,
      "outcome" => "answered_at_machine"
    })

    assert {:ok, "answered_at_machine"} =
             Truss.answer(ctx.account.id, request_id, "allow", ctx.actor)

    refute_receive {:oneiroi, _, {:send, _, %Message.PermissionAnswer{}}, _}, 50
  end

  test "a prompt its daemon never settles expires on the platform, denied", ctx do
    {request_id, _, _} = request(ctx.link, ctx.resident.slug, primary())
    Clock.Fake.advance(Permissions.expiry_seconds() + 61)
    assert Permissions.expire_overdue() >= 1

    assert %{state: "settled", outcome: "expired"} =
             Scope.account(ctx.account.id, fn -> Store.prompt(request_id) end)

    assert {:ok, "expired"} = Truss.answer(ctx.account.id, request_id, "allow", ctx.actor)
  end

  test "a secondary with no registration is denied by the platform, never shown", ctx do
    subject = %{
      "role" => "secondary",
      "delegation_id" => uuid(),
      "worker_session_id" => nil,
      "worker_turn_id" => nil
    }

    map = %{
      "type" => "permission_request",
      "msg_id" => uuid(),
      "request_id" => uuid(),
      "nonce" => @nonce,
      "slug" => ctx.resident.slug,
      "runtime" => "claude-code",
      "tool" => "Write",
      "summary" => "write a file",
      "subject" => subject
    }

    assert {[%Message.Ack{}, %Message.PermissionAnswer{} = deny], link, :ok} =
             frame(ctx.link, map)

    assert %{decision: "deny", answered_by: "platform", reason: "unknown_delegation"} = deny
    assert [] = Enum.filter(Bell.entries(ctx.resident.id), &(&1.kind == "coder_permission"))

    # Its repeat replays the same answer, same msg_id.
    assert {[%Message.Ack{}, ^deny], _, :ok} = frame(link, map)
  end

  test "a prompt naming no coder of the account is acked and not placed", ctx do
    {request_id, _, {[%Message.Ack{status: "ok"}], _, :ok}} =
      request(ctx.link, "nobody", primary())

    assert nil == Scope.account(ctx.account.id, fn -> Store.prompt(request_id) end)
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
