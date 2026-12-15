defmodule Oneiroi.SimaQian.GiteaTest do
  @moduledoc """
  The repositories' server (sima-qian#55, #58; the witness, 2026-11-16):
  each household an organization holding `house` and a repository per
  resident; each witness a user reading their household's and their own
  residents', nobody else's; the records disk moved over once, history
  and all, each repository marked as it goes and writes refused until
  it is done; nothing at all while the server is not set up.
  """
  # Sync: drives the Gitea client or its fake, one for the whole node.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Gitea.Fake
  alias Oneiroi.SimaQian.GiteaMigration
  alias Oneiroi.SimaQian.GiteaQueue
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.WorkspaceReadersWorker

  import Ecto.Query

  @store {Oneiroi.Config, :values}

  setup do
    values = :persistent_term.get(@store)
    on_exit(fn -> :persistent_term.put(@store, values) end)
    Fake.clear()
    on_exit(&Fake.clear/0)

    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, wren} = AgathosDaimon.create("Wren", slug, witness.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      {:ok, dir} = SimaQian.repository_dir(wren)
      File.rm_rf!(dir)
    end)

    {:ok, values: values, witness: witness, andrew: andrew, wren: wren, slug: slug}
  end

  defp on(values),
    do:
      :persistent_term.put(
        @store,
        Map.merge(values, %{
          {:sima_qian, :gitea_token} => Secret.wrap("token"),
          {:sima_qian, :gitea_url} => "https://git.example.test",
          {:sima_qian, :repos_client} => Repos.Gitea
        })
      )

  defp pending(kind, id), do: Enum.find(GiteaMigration.pending(), &match?({^kind, ^id, _}, &1))

  test "the household grant follows read ballots and the last resident leaving and rejoining",
       ctx do
    h = ctx.witness.id
    resident = Actor.new(:resident, ctx.wren)
    on(ctx.values)
    :ok = Gitea.ensure({:resident, ctx.wren})
    :ok = Gitea.ensure({:household, h})
    assert_access(ctx, true)

    change_read(h, false, [ctx.andrew, resident])
    reconcile(h)
    assert_access(ctx, false)
    :ok = Gitea.ensure({:household, h})
    assert_access(ctx, false)

    {:ok, [_]} =
      HouseholdRouter.dispatch(%Commands.LeaveHouseholdResident{
        id: h,
        resident_id: ctx.wren,
        actor: ctx.andrew,
        at: Clock.now(),
        note: "Leaving"
      })

    reconcile(h)
    assert_access(ctx, true)

    {:ok, [_]} =
      HouseholdRouter.dispatch(%Commands.JoinHouseholdResident{
        id: h,
        resident_id: ctx.wren,
        actor: ctx.andrew,
        at: Clock.now()
      })

    reconcile(h)
    assert_access(ctx, false)

    change_read(h, true, [resident])
    reconcile(h)
    assert_access(ctx, true)
  end

  test "a witness joining while read is off gets the grant only when read returns", ctx do
    h = ctx.witness.id
    resident = Actor.new(:resident, ctx.wren)
    on(ctx.values)
    :ok = Gitea.ensure({:household, h})
    change_read(h, false, [ctx.andrew, resident])
    reconcile(h)

    account_id = Ecto.UUID.generate()
    grant = {"#{Gitea.org(h)}/house", Gitea.login(account_id)}

    {:ok, [_]} =
      HouseholdRouter.dispatch(%Commands.JoinHouseholdWitness{
        id: h,
        account_id: account_id,
        actor: ctx.andrew,
        at: Clock.now()
      })

    reconcile(h)
    assert grant in Fake.state().revoked
    refute grant in Fake.state().grants
    change_read(h, true, [resident])
    reconcile(h)
    assert grant in Fake.state().grants
  end

  defp change_read(h, value, voters) do
    bundle = [%{"setting" => "witnesses_read", "value" => value}]

    {:ok, %{ballot: n}} =
      Gaia.open_household_ballot(h, "read-#{value}", bundle, 1, "Read", hd(voters))

    for voter <- voters, do: assert(:ok = Gaia.vote_household_ballot(h, n, "yes", voter))
    assert {:ok, %{passed: true}} = Gaia.close_household_ballot(h, n, Actor.platform())
  end

  defp reconcile(h) do
    args = %{"household_id" => h}
    assert_enqueued([worker: WorkspaceReadersWorker, args: args], 2_000)
    assert %{failure: 0} = Oban.drain_queue(queue: :sima_qian_gitea, with_safety: false)
    assert :ok = perform_job(WorkspaceReadersWorker, args)
  end

  defp assert_access(ctx, allowed) do
    id = ctx.witness.id
    house = "#{Gitea.org(id)}/house"
    login = Gitea.login(id)
    assert {house, login} in Fake.state().grants == allowed
    assert house in SimaQian.gitea_access(id).repositories == allowed
    assert {"#{Gitea.org(id)}/#{ctx.slug}", login} in Fake.state().grants
  end

  # sima-qian#73 (2026-11-26: the first production fork had nowhere to
  # put its repository, a fork joining no household).
  test "a fork's repository is the platform's, in an organization of its own, granted to nobody",
       ctx do
    # Made on the local records (no Gitea contents API in the suite),
    # then located and made on Gitea as the fork's writes would.
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.wren, ctx.andrew)
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(copy)
    on(ctx.values)

    org = Gitea.fork_org(copy)
    assert {:ok, {_instance, ^org, ^slug}} = Gitea.locate({:resident, copy})
    assert :ok = Gitea.ensure({:resident, copy})
    state = Fake.state()
    assert "#{org}/#{slug}" in state.repos

    refute Enum.any?(Map.get(state, :grants, []), fn {repo, _login} ->
             repo == "#{org}/#{slug}"
           end)
  end

  # sima-qian#74 (2026-11-26: a fork's repository sent as one JSON body
  # of every file took Gitea down): the fork's copy and the cutover's
  # graft go by git on disk, her history whole and a fast-forward.
  test "a fork's repository is Gitea's own fork of hers; a graft is one commit on top", ctx do
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.wren, ctx.andrew)
    {:ok, %{slug: fork_slug}} = AgathosDaimon.fetch(copy)
    {:ok, _} = SimaQian.backup(ctx.wren, Actor.platform())
    on(ctx.values)
    :ok = GiteaMigration.run([pending(:resident, ctx.wren)])
    org = Gitea.org(Gaia.household_id(ctx.witness.id))

    head = fn bare ->
      {sha, 0} = System.cmd("git", ["--git-dir", bare, "rev-parse", "main"])
      String.trim(sha)
    end

    hers = head.(Fake.bare(org, ctx.slug))
    assert {:ok, ^hers} = Repos.copy({:resident, ctx.wren}, {:resident, copy})
    assert head.(Fake.bare(Gitea.fork_org(copy), fork_slug)) == hers

    # Her tree is the fork's already: the graft changes nothing.
    assert {:ok, ^hers} =
             Repos.graft({:resident, ctx.wren}, {:resident, copy}, "cutover", Repos.platform())

    # The fork lives on: a file of its own, pushed to its repository.
    work = Path.join(System.tmp_dir!(), "fork-work-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(work) end)
    {_, 0} = System.cmd("git", ["clone", "-q", Fake.bare(Gitea.fork_org(copy), fork_slug), work])
    File.write!(Path.join(work, "new.md"), "The fork's own.")

    for args <- [
          ["add", "new.md"],
          ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "fork"],
          ["push", "-q", "origin", "HEAD:main"]
        ],
        do: {_, 0} = System.cmd("git", args, cd: work)

    # The graft: one commit on top of hers, the fork's tree, a fast-forward.
    {:ok, grafted} =
      Repos.graft({:resident, ctx.wren}, {:resident, copy}, "cutover", Repos.platform())

    assert head.(Fake.bare(org, ctx.slug)) == grafted

    {parent, 0} =
      System.cmd("git", ["--git-dir", Fake.bare(org, ctx.slug), "rev-parse", "main^"])

    assert String.trim(parent) == hers

    {listing, 0} =
      System.cmd("git", ["--git-dir", Fake.bare(org, ctx.slug), "ls-tree", "--name-only", "main"])

    assert listing =~ "new.md"
  end

  test "unset: nothing is sent, nothing fails", ctx do
    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "Plans", "content" => "For the week."})

    assert GiteaMigration.pending() == []
    assert SimaQian.gitea_access(ctx.witness.id) == nil

    assert {:error, %{kind: :sima_qian_gitea_off}} =
             SimaQian.gitea_set_password(ctx.witness.id, ctx.witness.email, "a long password!")
  end

  test "the migration sends a household's whole history: its organization, its repository, its witnesses",
       ctx do
    household = Gaia.household_id(ctx.witness.id)

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "Plans", "content" => "For the week."})

    {:ok, _} = Seshat.household_post(ctx.andrew, %{"title" => "Dinner", "content" => "Sundays."})
    on(ctx.values)

    assert {:household, ^household, _} = moving = pending(:household, household)
    assert :ok = GiteaMigration.run([moving])
    # Marked: the next boot sends nothing again.
    assert pending(:household, household) == nil
    org = Gitea.org(household)
    login = Gitea.login(ctx.witness.id)
    state = Fake.state()
    assert org in state.orgs
    assert "#{org}/house" in state.repos
    assert {"#{org}/house", login} in state.grants
    # Main protected (sima-qian#64): no force-push, no deletion.
    assert "#{org}/house" in state.protected

    # The commits arrived.
    {log, 0} =
      System.cmd("git", ["--git-dir", Fake.bare(org, "house"), "log", "--format=%s", "main"])

    assert log =~ "Post: Plans" and log =~ "Post: Dinner"
  end

  test "a resident's repository at its backup, read by its witness alone; the witness's access and password",
       ctx do
    household = Gaia.household_id(ctx.witness.id)
    org = Gitea.org(household)
    {:ok, _} = SimaQian.backup(ctx.wren, Actor.platform())
    on(ctx.values)

    assert :ok = GiteaMigration.run([pending(:resident, ctx.wren)])
    assert "#{org}/#{ctx.slug}" in Fake.state().repos
    assert {"#{org}/#{ctx.slug}", Gitea.login(ctx.witness.id)} in Fake.state().grants
    assert "#{org}/#{ctx.slug}" in Fake.state().protected
    # Repeating protects every repository again, and nothing fails.
    assert Gitea.protect_all() == []

    {count, 0} =
      System.cmd("git", ["--git-dir", Fake.bare(org, ctx.slug), "rev-list", "--count", "main"])

    assert String.to_integer(String.trim(count)) > 0

    # A stranger reads none of it.
    stranger = Fixtures.account!()
    refute Enum.any?(Fake.state().grants, fn {_repo, l} -> l == Gitea.login(stranger.id) end)

    assert %{
             url: "https://git.example.test",
             login: login,
             repositories: repos
           } = SimaQian.gitea_access(ctx.witness.id)

    assert repos == ["#{org}/house", "#{org}/#{ctx.slug}"]

    assert {:error, %{kind: :sima_qian_gitea_invalid}} =
             SimaQian.gitea_set_password(ctx.witness.id, ctx.witness.email, "short")

    :ok = SimaQian.gitea_set_password(ctx.witness.id, ctx.witness.email, "a long password!")
    assert {login, "a long password!"} in Fake.state().passwords
  end

  test "while the disk is moving, a write to Gitea is refused and nothing is sent", ctx do
    on(ctx.values)
    GiteaQueue.moving(true)
    on_exit(fn -> GiteaQueue.moving(false) end)

    assert {:error, %{kind: :sima_qian_gitea_unavailable}} =
             Repos.Gitea.write(
               {:resident, ctx.wren},
               [{:create, "a.md", "a"}],
               "A",
               Repos.platform()
             )

    refute Enum.any?(Map.get(Fake.state(), :repos, []), &String.ends_with?(&1, "/#{ctx.slug}"))
  end

  test "a household is on the instance its routing names; one this build does not know is refused",
       ctx do
    on(ctx.values)
    household = Gaia.household_id(ctx.witness.id)
    assert {:ok, {"primary", _org, "house"}} = Gitea.locate({:household, household})

    Scope.platform(fn ->
      Repo.update_all(
        from(h in "gaia_household", where: h.id == type(^household, :binary_id)),
        set: [gitea_instance: "second"]
      )
    end)

    assert {:ok, {"second", _org, "house"}} = Gitea.locate({:household, household})

    assert {:error, %{kind: :sima_qian_gitea_unrouted}} =
             Repos.Gitea.write(
               {:household, household},
               [{:create, "a.md", "a"}],
               "A",
               Repos.platform()
             )
  end
end
