defmodule OneiroiWeb.WorkSessionChannelTest do
  @moduledoc """
  A work session's live events (sunna/work#3, sunna/work#5): a socket
  joined before the release's lock hears nothing of the session after it
  and is closed, and the channel's send is refused by the check that
  fired.
  """
  # Sync: the channel's process and the lock job run outside the test's callers.
  use OneiroiWeb.ChannelCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Live
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Work.LockWorker
  alias OneiroiWeb.UserSocket

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = Gaia.household_of(andrew)
    assert is_binary(h)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "live",
          title: "The live one",
          outcome: "drafted for his read",
          layers: [
            [%{type: "draft", assignee: "resident:#{resident.id}"}],
            [%{type: "review", assignee: "witness:#{witness.id}"}]
          ]
        },
        me
      )

    %{id: resident.id, h: h, n: n, me: me, andrew: andrew, witness: witness}
  end

  # A work session as one opened before the build: open to him (no yes of
  # hers, never locked yet), as a client reconnecting before the release's
  # lock finds it.
  defp opened_open!(ctx) do
    {:ok, key} = Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], ctx.me)

    {:ok, _} =
      Commands.work_dispatch(%Commands.OpenWorkSession{
        actor: ctx.me,
        at: Clock.now(),
        id: ctx.id,
        session_key: key,
        space: ctx.h,
        task: ctx.n,
        act: "#{ctx.n}.1"
      })

    key
  end

  defp joined!(ctx, key) do
    {:ok, socket} =
      connect(UserSocket, %{"token" => UserSocket.token(OneiroiWeb.Endpoint, ctx.witness.id)})

    {:ok, _working, socket} =
      subscribe_and_join(socket, OneiroiWeb.SessionChannel, "session:#{ctx.id}:#{key}")

    socket
  end

  test "a socket joined before the lock hears nothing of the session after it, and is closed",
       ctx do
    key = opened_open!(ctx)
    socket = joined!(ctx, key)
    Process.unlink(socket.channel_pid)
    watch = Process.monitor(socket.channel_pid)

    # Before the lock it hears the session's turns.
    :ok = Live.broadcast(ctx.id, key, {:turn_started, "t-before"})
    assert_push "turn_started", %{turn_ref: "t-before"}

    assert :ok = perform_job(LockWorker, %{})

    assert {:error, %{kind: :kumbukumbu_session_private}} =
             Kumbukumbu.transcript({:account, ctx.witness.id}, key)

    # The lock closes it, and says why by name.
    assert_push "locked", %{reason: "private"}
    assert_receive {:DOWN, ^watch, :process, _pid, _reason}, 5_000

    # Her words after the lock reach no socket.
    :ok =
      Live.broadcast(
        ctx.id,
        key,
        {:turn, "t-after", %{messages: [%{role: :assistant, content: "Hers alone now."}]}}
      )

    :ok = Live.broadcast(ctx.id, key, {:turn_started, "t-after"})
    refute_push "turn", %{}
    refute_push "turn_started", %{turn_ref: "t-after"}

    # A rejoin is refused, as the transcript is.
    {:ok, again} =
      connect(UserSocket, %{"token" => UserSocket.token(OneiroiWeb.Endpoint, ctx.witness.id)})

    assert {:error, %{reason: "not witnessed"}} =
             subscribe_and_join(again, OneiroiWeb.SessionChannel, "session:#{ctx.id}:#{key}")
  end

  test "a lock of another session leaves the socket joined", ctx do
    key = opened_open!(ctx)
    socket = joined!(ctx, key)

    {:ok, other} = Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], ctx.me)
    :ok = Kumbukumbu.make_session_private(ctx.id, other, Actor.platform())

    refute_push "locked", %{}
    :ok = Live.broadcast(ctx.id, key, {:turn_started, "t-still"})
    assert_push "turn_started", %{turn_ref: "t-still"}
    assert Process.alive?(socket.channel_pid)
  end

  test "the channel's send to her work session is refused by the check that fired: the task closed",
       ctx do
    key = opened_open!(ctx)
    socket = joined!(ctx, key)

    :ok = Sunna.queue_drop(ctx.h, ctx.n, "not needed", ctx.andrew)

    ref = push(socket, "send", %{"text" => "Still there?"})

    assert_reply ref, :error, %{kind: "sunna_work_session_closed", reason: reason}
    assert is_binary(reason) and reason != ""
    refute_push "turn_started", %{}
  end
end
