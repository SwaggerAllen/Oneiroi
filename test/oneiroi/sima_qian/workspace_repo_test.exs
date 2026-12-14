defmodule Oneiroi.SimaQian.WorkspaceRepoTest do
  @moduledoc """
  sima-qian#75 (the witness, 2026-12-01: one repository per succession;
  a dry run's removed at its end, a real one's archived): a succession's
  workspace is a repository of its own, `workspaces/<id>` on disk and
  `s-<slug>-<episode>` in its household's organization on Gitea, read by
  the roster's witnesses alone; archived it takes no write, removed it is
  gone; and the household's sync, protection and travel never touch it.
  """
  # Sync: drives the Gitea client or its fake, one for the whole node.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Gitea.Fake
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.WorkspaceCloseWorker
  alias Oneiroi.SimaQian.WorkspaceReadersWorker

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
    household = Gaia.household_id(witness.id)
    judge_witness = Fixtures.account!()

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: wren,
          episode: 3,
          dry_run: false
        },
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, wren}, "her own", Actor.platform())
    :ok = Gaia.admit(id, {:witness, judge_witness.id}, "a judge's witness", Actor.platform())

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      {:ok, dir} = SimaQian.repository_dir(wren)
      File.rm_rf!(dir)
    end)

    {:ok,
     values: values,
     witness: witness,
     andrew: andrew,
     wren: wren,
     slug: slug,
     household: household,
     judge_witness: judge_witness,
     id: id}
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

  test "on disk: workspaces/<id>, written and read as any repository; archived it takes no write; removed it is gone",
       ctx do
    repo = {:workspace, ctx.id}
    assert Repos.Local.dir(repo) =~ ~r"/workspaces/#{ctx.id}$"

    assert {:ok, sha} =
             Repos.write(
               repo,
               [{:create, "WORKSPACE.md", "# Roster\n"}],
               "Open",
               Repos.platform()
             )

    assert is_binary(sha)
    assert Repos.text(repo, "WORKSPACE.md") == "# Roster\n"
    assert {:ok, [%{path: "WORKSPACE.md"}]} = Repos.tree(repo)

    assert :ok = Repos.archive(repo)
    assert Repos.text(repo, "WORKSPACE.md") == "# Roster\n"

    assert {:error, %{kind: :sima_qian_repos_archived}} =
             Repos.write(repo, [{:create, "late.md", "x"}], "Late", Repos.platform())

    assert :ok = Repos.delete(repo)
    refute File.exists?(Repos.Local.dir(repo))
    assert Repos.text(repo, "WORKSPACE.md") == nil
  end

  test "on Gitea: s-<slug>-<episode> in the household's organization, read by the roster's witnesses alone",
       ctx do
    on(ctx.values)
    repo = {:workspace, ctx.id}
    org = Gitea.org(ctx.household)
    name = "s-#{ctx.slug}-3"

    assert {:ok, {_instance, ^org, ^name}} = Gitea.locate(repo)
    assert :ok = Gitea.ensure(repo)

    state = Fake.state()
    assert "#{org}/#{name}" in state.repos
    assert "#{org}/#{name}" in state.protected
    # The roster's witness reads it, though no member of the household...
    assert {"#{org}/#{name}", Gitea.login(ctx.judge_witness.id)} in state.grants
    # ...and the household's own witness, not on the roster, does not.
    refute {"#{org}/#{name}", Gitea.login(ctx.witness.id)} in state.grants

    # An unknown workspace is located nowhere.
    assert {:error, %{kind: :sima_qian_gitea_failed}} =
             Gitea.locate({:workspace, Ecto.UUID.generate()})
  end

  test "on Gitea: archived at a real succession's end, deleted at a dry run's", ctx do
    on(ctx.values)
    repo = {:workspace, ctx.id}
    org = Gitea.org(ctx.household)
    :ok = Gitea.ensure(repo)

    assert :ok = Repos.archive(repo)
    assert "#{org}/s-#{ctx.slug}-3" in Fake.state().archived

    assert :ok = Repos.delete(repo)
    assert "#{org}/s-#{ctx.slug}-3" in Fake.state().deleted
    refute File.exists?(Fake.bare(org, "s-#{ctx.slug}-3"))
  end

  test "a witness who leaves the roster loses read; at the close every witness on it does (sima-qian#76)",
       ctx do
    on(ctx.values)
    repo = {:workspace, ctx.id}
    name = "#{Gitea.org(ctx.household)}/s-#{ctx.slug}-3"
    other = Fixtures.account!()
    :ok = Gaia.admit(ctx.id, {:witness, other.id}, "a second judge's witness", Actor.platform())
    :ok = Gitea.ensure(repo)
    judge = Gitea.login(ctx.judge_witness.id)
    assert {name, judge} in Fake.state().grants

    # Leaving asks for the revoke; the job takes the read back.
    :ok = Gaia.leave(ctx.id, {:witness, ctx.judge_witness.id}, "the judge left", Actor.platform())
    args = %{"workspace_id" => ctx.id, "account_id" => ctx.judge_witness.id}
    # The readers handler is eventual (conventions §16, apsu#39): the
    # job lands a moment after the leave.
    assert_enqueued([worker: WorkspaceReadersWorker, args: args], 2_000)
    assert :ok = perform_job(WorkspaceReadersWorker, args)
    refute {name, judge} in Fake.state().grants
    assert {name, judge} in Fake.state().revoked
    # The other witness still reads.
    assert {name, Gitea.login(other.id)} in Fake.state().grants

    # At the close, every witness still on the roster loses read, and
    # the repository is archived (sima-qian#77).
    :ok = Gaia.close_workspace(ctx.id, :archive, "the succession ended", Actor.platform())
    args = %{"workspace_id" => ctx.id, "outcome" => "archive"}
    assert_enqueued([worker: WorkspaceCloseWorker, args: args], 2_000)
    assert :ok = perform_job(WorkspaceCloseWorker, args)
    refute Enum.any?(Fake.state().grants, fn {r, _login} -> r == name end)
    assert name in Fake.state().archived
  end

  test "on Gitea, a dry run's close takes every roster witness's read back and keeps the repository",
       ctx do
    on(ctx.values)
    repo = {:workspace, ctx.id}
    name = "#{Gitea.org(ctx.household)}/s-#{ctx.slug}-3"
    :ok = Gitea.ensure(repo)
    assert {name, Gitea.login(ctx.judge_witness.id)} in Fake.state().grants

    args = %{"workspace_id" => ctx.id, "outcome" => "remove"}
    assert :ok = perform_job(WorkspaceCloseWorker, args)
    refute Enum.any?(Fake.state().grants, fn {r, _login} -> r == name end)
    refute name in Map.get(Fake.state(), :deleted, [])
    refute name in Map.get(Fake.state(), :archived, [])
    assert name in Fake.state().repos
  end

  test "on disk, a dry run's close keeps its repository (sima-qian#77 as seshat#162 amends it)",
       ctx do
    repo = {:workspace, ctx.id}
    dir = Repos.Local.dir(repo)
    {:ok, _} = Repos.write(repo, [{:create, "a.md", "a"}], "one", Repos.platform())
    assert File.dir?(dir)

    :ok = Gaia.close_workspace(ctx.id, :remove, "the dry run ended", Actor.platform())
    args = %{"workspace_id" => ctx.id, "outcome" => "remove"}
    assert_enqueued([worker: WorkspaceCloseWorker, args: args], 2_000)
    assert :ok = perform_job(WorkspaceCloseWorker, args)
    assert File.dir?(dir)
    assert Repos.text(repo, "a.md") == "a"
  end

  test "with Gitea not set up, leaving queues nothing", ctx do
    :ok = Gaia.leave(ctx.id, {:witness, ctx.judge_witness.id}, "the judge left", Actor.platform())
    refute_enqueued([worker: WorkspaceReadersWorker], 300)
  end

  test "the household's sync, protection and travel never touch a workspace's repository", ctx do
    # The workspace's repository on disk, with a file in it.
    {:ok, _} =
      Repos.write(
        {:workspace, ctx.id},
        [{:create, "WORKSPACE.md", "the roster"}],
        "Open",
        Repos.platform()
      )

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "Plans", "content" => "For the week."})

    # Travel: her backup carries the house's files, none of the workspace's.
    staging = Path.join(System.tmp_dir!(), "ws-travel-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(staging) end)
    :ok = SimaQian.Household.travel(ctx.wren, staging)
    travelled = Path.wildcard(Path.join([staging, "household", "**"]))
    assert travelled != []
    refute Enum.any?(travelled, &String.ends_with?(&1, "WORKSPACE.md"))

    on(ctx.values)
    org = Gitea.org(ctx.household)
    workspace = "#{org}/s-#{ctx.slug}-3"

    assert {:ok, _} = Gitea.sync_household(ctx.household)
    assert Gitea.protect_all() == []

    state = Fake.state()
    assert "#{org}/house" in state.repos
    refute workspace in Map.get(state, :repos, [])
    refute workspace in Map.get(state, :protected, [])
    refute Enum.any?(Map.get(state, :grants, []), fn {r, _login} -> r == workspace end)
  end
end
