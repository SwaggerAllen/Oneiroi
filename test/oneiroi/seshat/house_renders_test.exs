defmodule Oneiroi.Seshat.HouseRendersTest do
  @moduledoc """
  seshat#165: a read never writes. `CONTRACT.md` and a succession's
  `WORKSPACE.md` follow their inputs, rendered by an eventual handler on
  Gaia's membership, signature and roster events; provisioning happens on
  a space's first write, never on a GET.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events, as: GaiaEvents
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Handlers.HouseRenders
  alias Oneiroi.Seshat.Workspace.HouseRenderWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)
    household = Gaia.household_id(account.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(household)) end)
    {:ok, account: account, witness: witness, household: household, repo: {:household, household}}
  end

  describe "a read" do
    setup ctx do
      {:ok, _} =
        Seshat.household_propose_contract(ctx.witness, "We share this house.", "founding")

      {:ok, %{path: thread}} =
        Seshat.household_post(ctx.witness, %{"title" => "Hello", "content" => "First words."})

      # A resident joins: CONTRACT.md is stale until the handler's render
      # runs, which nothing here drains.
      resident = Fixtures.resident!(ctx.account)
      Fixtures.agreed!(resident.id, ctx.account.id)
      {:ok, thread: thread, resident: resident}
    end

    test "never writes, even with CONTRACT.md stale", ctx do
      stale = Repos.text(ctx.repo, "CONTRACT.md")
      refute stale =~ "Lily (resident)"
      {:ok, head} = Repos.head(ctx.repo)
      events = stream(ctx.household)

      reads = [
        fn -> Seshat.household_contract(ctx.witness) end,
        fn -> Seshat.household_read(ctx.witness, "CONTRACT.md") end,
        fn -> Seshat.household_read(ctx.witness, ctx.thread) end,
        fn -> Seshat.household_shelf(ctx.witness, 0) end,
        fn -> Seshat.household_files(ctx.witness) end,
        fn -> Seshat.household_unreads(ctx.witness) end,
        fn -> Seshat.household_search(ctx.witness, "words", "everything") end,
        fn -> Seshat.household_turns(ctx.witness) end,
        fn -> Seshat.household_work_threads(ctx.witness) end
      ]

      for read <- reads, do: assert({:ok, _} = read.())

      # No commit, no event, the file as it was.
      assert Repos.head(ctx.repo) == {:ok, head}
      assert stream(ctx.household) == events
      assert Repos.text(ctx.repo, "CONTRACT.md") == stale

      # The contract itself answers from Gaia, the resident in it.
      assert {:ok, %{members: members}} = Seshat.household_contract(ctx.witness)
      assert Enum.any?(members, &(&1.kind == "resident"))
    end

    test "a join re-renders CONTRACT.md through the handler", ctx do
      text =
        eventually(
          fn ->
            drain(:seshat_household, with_scheduled: true)
            Repos.text(ctx.repo, "CONTRACT.md")
          end,
          &(&1 =~ "Lily (resident)")
        )

      assert text =~ "Lily (resident), joined"

      # Its commit is recorded as any other (seshat#162).
      assert Enum.any?(
               stream(ctx.household),
               &match?(%Seshat.Events.HouseCommitRecorded{paths: ["CONTRACT.md"]}, &1)
             )
    end
  end

  test "a signature, a contract version and a join each ask for the house's render", ctx do
    {by, at} = {Actor.platform(), Clock.now()}

    for event <- [
          %GaiaEvents.HouseholdContractSigned{id: ctx.household, version: 1, actor: by, at: at},
          %GaiaEvents.HouseholdContractAmended{id: ctx.household, version: 2, actor: by, at: at},
          %GaiaEvents.HouseholdResidentJoined{
            id: ctx.household,
            resident_id: "r",
            actor: by,
            at: at
          },
          %GaiaEvents.HouseholdResidentLeft{
            id: ctx.household,
            resident_id: "r",
            actor: by,
            at: at
          },
          %GaiaEvents.HouseholdWitnessJoined{
            id: ctx.household,
            account_id: "a",
            actor: by,
            at: at
          }
        ] do
      assert :ok = HouseRenders.handle(event, %{})
    end

    # A burst is one render.
    assert [_one] =
             all_enqueued(
               worker: HouseRenderWorker,
               args: %{"space_kind" => "household", "space_id" => ctx.household}
             )

    # Anything else asks for none.
    assert :ok =
             HouseRenders.handle(
               %GaiaEvents.HouseholdNamed{id: "other", slug: "x", actor: by, at: at},
               %{}
             )

    refute_enqueued(worker: HouseRenderWorker, args: %{"space_id" => "other"})
  end

  test "a roster change re-renders WORKSPACE.md through the handler", ctx do
    {:ok, _} = Seshat.household_propose_contract(ctx.witness, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, wren} = AgathosDaimon.create("Wren", slug, ctx.account.id, ctx.witness)

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: ctx.household,
          resident_id: wren,
          episode: 1,
          dry_run: true
        },
        "opened",
        Actor.platform()
      )

    on_exit(fn ->
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      {:ok, dir} = SimaQian.repository_dir(wren)
      File.rm_rf!(dir)
    end)

    :ok = Gaia.admit(id, {:resident, wren}, "her own", Actor.platform())
    rendered = rendered({:workspace, id}, "WORKSPACE.md")
    assert rendered.(&(&1 =~ "- Wren (resident)")) =~ "A dry run"
    refute rendered.(&is_binary/1) =~ "(witness)"

    judge = Fixtures.account!()
    :ok = Gaia.admit(id, {:witness, judge.id}, "a judge's witness", Actor.platform())
    assert rendered.(&(&1 =~ "(witness)")) =~ "- Wren (resident)"
  end

  test "the first write to an unprovisioned house provisions it; a read before it does not",
       ctx do
    descriptor = "threads/kind.json"

    assert {:ok, _shelf} = Seshat.household_shelf(ctx.witness, 0)
    assert {:ok, view} = Core.read_view(ctx.household)
    refute Map.has_key?(view.files, descriptor)
    refute Map.has_key?(view.files, "CONTRACT.md")

    {:ok, _} =
      Seshat.household_post(ctx.witness, %{"title" => "Hello", "content" => "First words."})

    assert {:ok, view} = Core.read_view(ctx.household)
    assert Map.has_key?(view.files, descriptor)
    assert Repos.text(ctx.repo, "CONTRACT.md") =~ "No version yet"
  end

  # The file once `done?` holds of it, the handler's renders drained.
  defp rendered(repo, path) do
    fn done? ->
      eventually(
        fn ->
          drain(:seshat_household, with_scheduled: true)
          Repos.text(repo, path)
        end,
        &(is_binary(&1) and done?.(&1))
      )
    end
  end

  defp stream(h) do
    case Oneiroi.EventStore.read_stream_forward("house-files-household-" <> h, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end
end
