defmodule OneiroiWeb.WorkspaceChannelTest do
  @moduledoc """
  brain#145: a succession's workspace's notices on `workspace:<id>`,
  joined by a witness on its roster alone; a write to it arrives as a
  notice naming the path, never its words; the house's own witness, off
  the roster, cannot join, and a witness who leaves stops hearing it.
  """
  use OneiroiWeb.ChannelCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias OneiroiWeb.UserSocket

  setup do
    pid = Sandbox.start_owner!(Oneiroi.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(pid) end)

    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, wren_id} = AgathosDaimon.create("Wren", slug, account.id, andrew)
    household = Gaia.household_id(account.id)
    judge = Fixtures.account!()

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: wren_id,
          episode: 1,
          dry_run: true
        },
        "opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, wren_id}, "her own", Actor.platform())
    :ok = Gaia.admit(id, {:witness, judge.id}, "a judge's witness", Actor.platform())

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      {:ok, dir} = SimaQian.repository_dir(wren_id)
      File.rm_rf!(dir)
    end)

    {:ok, id: id, account: account, judge: judge, wren: Actor.new(:resident, wren_id)}
  end

  defp join_as(account_id, topic) do
    {:ok, socket} =
      connect(UserSocket, %{"token" => UserSocket.token(OneiroiWeb.Endpoint, account_id)})

    subscribe_and_join(socket, OneiroiWeb.WorkspaceChannel, topic, %{})
  end

  test "a witness on the roster hears a write as a notice naming its path", ctx do
    {:ok, _reply, _socket} = join_as(ctx.judge.id, "workspace:#{ctx.id}")

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.wren, %{"title" => "Plans", "content" => "Private words."},
        space: {:succession, ctx.id}
      )

    assert_push "notice", %{stream: "threads", kind: "ThreadWritten", ref: ^thread}, 5_000
    refute_push "notice", %{text: _}
  end

  # sunna#135: the workspace's own queue is announced on its channel, as
  # the house's is on the house's.
  test "a witness on the roster hears its queue's tasks move as queue notices", ctx do
    {:ok, _reply, _socket} = join_as(ctx.judge.id, "workspace:#{ctx.id}")

    Oneiroi.DataCase.eventually(fn -> Oneiroi.Sunna.queue_roster(ctx.id) end, &(length(&1) == 2))
    :ok = Oneiroi.Sunna.queue_open_project(ctx.id, %{slug: "c0", name: "C0"}, ctx.wren)

    assert_push "notice", %{stream: "queue", kind: "ProjectOpened"}, 5_000
  end

  test "the house's witness, off the roster, cannot join; nor anyone a removed one", ctx do
    assert {:error, %{reason: "not a member"}} = join_as(ctx.account.id, "workspace:#{ctx.id}")
    assert {:error, %{reason: "not a member"}} = join_as(ctx.judge.id, "workspace:nonsense")

    :ok = Gaia.close_workspace(ctx.id, :remove, "the dry run ended", Actor.platform())
    assert {:error, %{reason: "not a member"}} = join_as(ctx.judge.id, "workspace:#{ctx.id}")
  end

  test "a witness who leaves the roster stops hearing it", ctx do
    {:ok, _reply, socket} = join_as(ctx.judge.id, "workspace:#{ctx.id}")
    Process.unlink(socket.channel_pid)
    ref = Process.monitor(socket.channel_pid)
    :ok = Gaia.leave(ctx.id, {:witness, ctx.judge.id}, "left the panel", Actor.platform())

    {:ok, _} =
      Seshat.household_post(ctx.wren, %{"title" => "After", "content" => "Words."},
        space: {:succession, ctx.id}
      )

    refute_push "notice", %{stream: "threads"}, 500
    assert_receive {:DOWN, ^ref, :process, _pid, _reason}, 5_000
  end
end
