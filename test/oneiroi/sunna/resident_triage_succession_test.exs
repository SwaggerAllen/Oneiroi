defmodule Oneiroi.Sunna.ResidentTriageSuccessionTest do
  @moduledoc """
  sunna/queue#21's examples 41 and 42: a succession workspace's queue is
  as it was, both ways (sunna/queue#20). A new act there is refused
  whole and never reaches the house task of the same number; a
  resident's batch acts there stay a witness's.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, lily} = AgathosDaimon.create("Lily", slug, account.id, andrew)
    Fixtures.agreed!(lily, account.id)
    household = Gaia.household_id(account.id)

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: lily,
          episode: 1,
          dry_run: false
        },
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, lily}, "her own", Actor.platform())
    :ok = Gaia.admit(id, {:witness, account.id}, "his", Actor.platform())
    assert [_, _] = eventually(fn -> Sunna.queue_roster(id) end, &(length(&1) == 2))

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      File.rm_rf!(SimaQian.Backup.dir(lily))
    end)

    me = Actor.new(:resident, lily)

    task = fn h ->
      :ok = Sunna.queue_open_project(h, %{slug: "c0", name: "C0"}, me)

      {:ok, n} =
        Fixtures.queue_open_task(
          h,
          %{
            project: "c0",
            slug: "t",
            title: "T",
            outcome: "done",
            layers: [[%{type: "draft", assignee: "resident:#{lily}"}]]
          },
          me
        )

      n
    end

    %{id: id, house: household, me: me, andrew: andrew, task: task}
  end

  test "example 41: priority and restore on a succession's queue are refused whole; the house task is untouched",
       c do
    n = c.task.(c.id)
    ^n = c.task.(c.house)

    for actor <- [c.me, c.andrew] do
      assert {:error, e} =
               Sunna.queue_action(c.id, "task_priority", %{"task" => n, "priority" => 1}, actor)

      assert e.details[:named] =~ "house queue only"
    end

    :ok = Sunna.queue_drop(c.id, n, "not now", c.me)
    assert {:error, e} = Sunna.queue_action(c.id, "restore", %{"task" => n}, c.andrew)
    assert e.details[:named] =~ "house queue only"
    assert Sunna.queue_task(c.id, n).task.status == "dropped"
    assert %{priority: nil, status: "open"} = Sunna.queue_task(c.house, n).task
  end

  test "example 42: a resident's batch make or close there is refused naming the witness, as before",
       c do
    _n = c.task.(c.id)
    assert {:error, e} = Sunna.queue_action(c.id, "batch_make", %{"name" => "mine"}, c.me)
    assert e.details[:named] =~ "witness"

    assert {:ok, %{batch: b}} =
             Sunna.queue_action(c.id, "batch_make", %{"name" => "his"}, c.andrew)

    assert {:error, e} = Sunna.queue_action(c.id, "batch_close", %{"batch" => b}, c.me)
    assert e.details[:named] =~ "witness"
  end
end
