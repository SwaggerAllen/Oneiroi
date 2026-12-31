defmodule Oneiroi.Sunna.QueueTasksHoldingTest do
  @moduledoc """
  apsu#100's read: the house tasks holding a pull request, however a step
  spelled it, numbers and titles alone; a succession workspace's tasks of
  the same pull request are never named (sunna#135's two queues).
  """
  # Sync: opens a succession workspace, whose roster and repository are platform-wide.
  use Oneiroi.DataCase, async: false
  use ExUnitProperties

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  @repo "SwaggerAllen/Oneiroi"
  @full "github/SwaggerAllen/Oneiroi:pr/"

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    {:ok, lily} =
      AgathosDaimon.create(
        "Lily",
        "lily-#{System.unique_integer([:positive])}",
        account.id,
        andrew
      )

    Fixtures.agreed!(lily, account.id)
    house = Gaia.household_id(account.id)

    {:ok, id} =
      Gaia.open_workspace(
        %{kind: "succession", household_id: house, resident_id: lily, episode: 1, dry_run: false},
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, lily}, "her own", Actor.platform())
    :ok = Gaia.admit(id, {:witness, account.id}, "his", Actor.platform())
    assert [_, _] = eventually(fn -> Sunna.queue_roster(id) end, &(length(&1) == 2))

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(house))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      File.rm_rf!(SimaQian.Backup.dir(lily))
    end)

    me = Actor.new(:resident, lily)
    for h <- [house, id], do: :ok = Sunna.queue_open_project(h, %{slug: "c0", name: "C0"}, me)

    open = fn h, title, artifact ->
      {:ok, n} =
        Fixtures.queue_open_task(
          h,
          %{
            project: "c0",
            slug: "t#{System.unique_integer([:positive])}",
            title: title,
            outcome: "the outcome of #{title}",
            layers: [
              [%{type: "draft", assignee: "resident:#{lily}"}],
              [
                %{
                  type: "review",
                  slot: "pr",
                  assignee: "witness:#{account.id}",
                  artifact: artifact
                }
              ]
            ]
          },
          me
        )

      n
    end

    %{house: house, id: id, open: open}
  end

  test "a workspace's task holding the same pull request is never named", c do
    n = c.open.(c.house, "House work", "#{@full}7001")
    c.open.(c.id, "Succession work", "#{@full}7001")

    assert Sunna.queue_tasks_holding(["#{@full}7001"], @repo) == [
             %{pr: "#{@full}7001", task: n, title: "House work"}
           ]
  end

  # Whatever spelling each step stored and whichever pull requests are
  # asked, the answer is exactly the tasks whose step names an asked one.
  property "every spelling a step may store is found, and nothing not asked", c do
    spellings = [
      fn n -> "#{@full}#{n}" end,
      fn n -> "github:pr/#{n}" end,
      fn n -> "https://github.com/#{@repo}/pull/#{n}" end,
      fn n -> "github/swaggerallen/oneiroi:pr/#{n}" end,
      fn n -> "github/SwaggerAllen/Lily:pr/#{n}" end
    ]

    check all(
            held <- list_of(tuple({integer(1..4), integer(0..4)}), min_length: 1, max_length: 5),
            asked <- map(list_of(integer(1..4), min_length: 1, max_length: 4), &Enum.uniq/1),
            max_runs: 6
          ) do
      base = System.unique_integer([:positive]) * 10

      opened =
        for {pr, s} <- held, do: {c.open.(c.house, "T", Enum.at(spellings, s).(base + pr)), pr, s}

      expected =
        for {n, pr, s} <- opened, s != 4, pr in asked, uniq: true, do: {"#{@full}#{base + pr}", n}

      got =
        Sunna.queue_tasks_holding(Enum.map(asked, &"#{@full}#{base + &1}"), @repo)
        |> Enum.map(&{&1.pr, &1.task})

      assert Enum.sort(got) == Enum.sort(expected)
    end
  end
end
