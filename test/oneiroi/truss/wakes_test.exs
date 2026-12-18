defmodule Oneiroi.Truss.WakesTest do
  @moduledoc """
  The wake (truss#5): a letter held for her coder's idle conversation
  sends the daemon one wake, carrying the nonce once; a standing wake is
  not sent twice; the daemon offline puts the held letter on the bell;
  a wrong target or no session is an entry until a later wake is typed.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.NeedsYou.Truss, as: Bell
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Truss
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Wakes
  alias Oneiroi.TrussContract.Message

  setup context do
    runtime = Map.get(context, :runtime, "codex")
    adapter = "coder-" <> runtime
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    {:ok, _token} = AgathosDaimon.register_adapter(resident.id, adapter, "brain", actor)

    :ok =
      AgathosDaimon.set_coders(
        resident.id,
        %{primary: runtime, secondaries: [], fallback: true, cap: 4},
        actor
      )

    {:ok, chat} = Kumbukumbu.main_session(resident.id, account.id, actor)

    {:ok, key} =
      Kumbukumbu.open_adapter(resident.id, adapter, [account.id], actor,
        label: "/home/andre/Oneiroi",
        runtime: runtime
      )

    {:ok, _} =
      Kumbukumbu.send_letter(
        resident.id,
        chat,
        %{
          to: "coder",
          to_session: key,
          step: %{"household" => account.id, "task" => 123, "act" => "123.8"},
          text: "Pick up 123.8 where it stopped."
        },
        Actor.new(:resident, resident.id)
      )

    {:ok, token, _} = Truss.register_daemon(account.id, "andre-pc", actor)
    {:ok, link} = Truss.authenticate(token)
    :ok = PubSub.subscribe(:truss, :daemons)

    {:ok,
     account: account,
     resident: resident,
     key: key,
     link: link,
     runtime: runtime,
     adapter: adapter}
  end

  defp hello(ctx, idle) do
    Truss.frame(
      JSON.encode!(%{
        "type" => "hello",
        "msg_id" => Ecto.UUID.generate(),
        "daemon_id" => "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d",
        "machine" => "andre-pc",
        "version" => "0.1.0",
        "coders" => [
          %{
            "slug" => ctx.resident.slug,
            "runtime" => ctx.runtime,
            "session_key" => ctx.key,
            "idle" => idle
          }
        ],
        "delegations" => []
      }),
      ctx.link
    )
  end

  defp state(ctx, link, idle) do
    Truss.frame(
      JSON.encode!(%{
        "type" => "state",
        "msg_id" => Ecto.UUID.generate(),
        "slug" => ctx.resident.slug,
        "runtime" => ctx.runtime,
        "session_key" => ctx.key,
        "idle" => idle
      }),
      link
    )
  end

  test "a held letter for an idle conversation sends one wake; a standing one is not sent again",
       ctx do
    assert [_ | _] = Kumbukumbu.held_letters(ctx.resident.id, ctx.key)
    :ok = Truss.connected(ctx.link)
    {[%Message.Ack{}], link, :ok} = hello(ctx, false)
    hash = link.token_hash
    # Running: nothing typed.
    refute_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{}}, _}, 50

    {[%Message.Ack{}], link, :ok} = state(ctx, link, true)
    assert_receive {:truss_idle, [%Message.State{idle: true}] = coders}
    :ok = Truss.idle(link, coders)

    assert_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{} = wake}, _}
    assert wake.session_key == ctx.key
    assert wake.runtime == "codex"
    assert wake.coder == "coder:" <> ctx.resident.id
    assert byte_size(wake.nonce) == 32

    # A second idle report while the wake stands sends nothing.
    :ok = Truss.idle(link, coders)
    refute_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{}}, _}, 50

    # A wrong target stands on the bell until a later wake is typed.
    :ok =
      Wakes.answered(ctx.account.id, hash, %Message.WakeResult{
        msg_id: Ecto.UUID.generate(),
        wake_id: wake.wake_id,
        outcome: "wrong_target"
      })

    assert [%{kind: "truss_wrong_target", about: %{machine: "andre-pc", runtime: "codex"}}] =
             Enum.filter(Bell.entries(ctx.resident.id), &(&1.kind == "truss_wrong_target"))
  end

  test "the daemon offline: the held letter is an entry on the bell", ctx do
    {[%Message.Ack{}], link, :ok} = hello(ctx, false)
    :ok = Truss.disconnected(link)

    assert :offline = Wakes.consider(ctx.resident.id, ctx.key)

    assert [%{kind: "truss_offline", about: %{machine: "andre-pc", held_letters: 1}}] =
             Enum.filter(Bell.entries(ctx.resident.id), &(&1.kind == "truss_offline"))
  end

  for runtime <- ["codex", "claude-code"] do
    @tag runtime: runtime
    test "#{runtime} replaces a retired wake and ignores its late results", ctx do
      replace_wake(ctx)
    end
  end

  defp replace_wake(ctx) do
    :ok = Truss.connected(ctx.link)
    # A running Claude Code conversation wakes itself (kumbukumbu#48).
    # Exercise daemon delivery while that runtime has no open conversation.
    reported = if ctx.runtime == "claude-code", do: nil, else: ctx.key
    {[%Message.Ack{}], link, :ok} = hello(%{ctx | key: reported}, true)
    hash = link.token_hash
    old_key = ctx.key
    _ = Wakes.consider(ctx.resident.id, old_key)

    assert_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{session_key: ^old_key} = wake}, _},
                   1_000

    wake_id = wake.wake_id

    actor = Actor.new(:witness, ctx.account.id)

    assert {:ok, current} =
             Kumbukumbu.open_adapter(ctx.resident.id, ctx.adapter, [ctx.account.id], actor,
               label: "Replacement",
               runtime: ctx.runtime
             )

    assert :superseded = Wakes.consider(ctx.resident.id, old_key)

    assert :ok =
             Wakes.answered(ctx.account.id, hash, %Message.WakeResult{
               msg_id: Ecto.UUID.generate(),
               wake_id: wake_id,
               outcome: "wrong_target"
             })

    stored_wake = fn -> Scope.account(ctx.account.id, fn -> Store.wake(wake_id) end) end
    assert %{answered_at: nil} = stored_wake.()

    assert %{outcome: "superseded"} =
             eventually(stored_wake, &match?(%{outcome: "superseded"}, &1))

    assert [] = Truss.wrong_targets(ctx.resident.id)
    refute_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{session_key: ^old_key}}, _}, 50

    :ok = Truss.disconnected(link)
    assert [] = Truss.offline_holds(ctx.resident.id)
    :ok = Truss.connected(link)

    link =
      if ctx.runtime == "claude-code" do
        {[%Message.Ack{}], link, :ok} = state(%{ctx | key: old_key}, link, true)
        _ = Wakes.consider(ctx.resident.id, current)
        link
      else
        {[%Message.Ack{}], link, :ok} = state(%{ctx | key: current}, link, true)
        assert_receive {:truss_idle, [%Message.State{session_key: ^current, idle: true}] = coders}
        :ok = Truss.idle(link, coders)
        link
      end

    assert_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{session_key: ^current} = fresh}, _},
                   1_000

    assert fresh.runtime == ctx.runtime
    refute fresh.wake_id == wake_id
    assert fresh.letter == wake.letter
    refute fresh.nonce == wake.nonce

    # Even after the replacement reaches the daemon, a delayed success
    # belongs to the retired conversation.
    :ok =
      Wakes.answered(ctx.account.id, hash, %Message.WakeResult{
        msg_id: Ecto.UUID.generate(),
        wake_id: wake_id,
        outcome: "typed"
      })

    assert %{outcome: "superseded", answered_at: nil} = stored_wake.()

    assert %{answered_at: nil, outcome: nil} =
             Scope.account(ctx.account.id, fn -> Store.wake(fresh.wake_id) end)

    assert :standing = Wakes.consider(ctx.resident.id, current)
    refute_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{}}, _}, 50
    :ok = Truss.disconnected(link)
  end
end
