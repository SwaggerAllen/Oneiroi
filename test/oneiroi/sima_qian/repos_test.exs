defmodule Oneiroi.SimaQian.ReposTest do
  @moduledoc """
  The repositories' port (sima-qian#57): one commit of several changes,
  each held to its condition, refused whole when one no longer holds; a
  file read with its blob; the tree; history; a blob by its sha. Run on
  the local adapter always, and on a real Gitea when one is named
  (`ONEIROI_GITEA_TEST_URL` and `ONEIROI_GITEA_TEST_TOKEN`, an admin's;
  never in CI, which runs no network).
  """
  # Sync: drives the Gitea client or its fake, one for the whole node.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Repos

  @store {Oneiroi.Config, :values}
  @lily %{name: "Lily", email: "lily@oneiroi.invalid"}

  setup do
    values = :persistent_term.get(@store)
    on_exit(fn -> :persistent_term.put(@store, values) end)
    witness = Fixtures.account!()
    actor = Actor.new(:witness, witness.id)

    {:ok, _} =
      Oneiroi.Seshat.household_propose_contract(actor, "We share this house.", "founding")

    household = Gaia.household_id(witness.id)
    on_exit(fn -> File.rm_rf!(Repos.Local.dir({:household, household})) end)
    {:ok, values: values, household: household}
  end

  defp on_gitea(values) do
    :persistent_term.put(
      @store,
      Map.merge(values, %{
        {:sima_qian, :repos_client} => Repos.Gitea,
        {:sima_qian, :gitea_client} => Oneiroi.SimaQian.Gitea.HTTP,
        {:sima_qian, :gitea_url} => System.get_env("ONEIROI_GITEA_TEST_URL"),
        {:sima_qian, :gitea_token} => Secret.wrap(System.get_env("ONEIROI_GITEA_TEST_TOKEN"))
      })
    )
  end

  defp contract(repo) do
    assert {:ok, first} =
             Repos.write(
               repo,
               [
                 {:create, "threads/plans/trunk.md", "For the week."},
                 {:create, "threads/.kind", "thread"}
               ],
               "Post: Plans",
               @lily
             )

    assert is_binary(first)
    assert {:ok, ^first} = Repos.head(repo)
    assert {:ok, "For the week.", sha} = Repos.read(repo, "threads/plans/trunk.md")
    assert {:error, %{kind: :sima_qian_repos_absent}} = Repos.read(repo, "threads/nothing.md")

    # An append never overwrites: the same path again is a conflict, and
    # nothing of the commit lands.
    assert {:error, %{kind: :sima_qian_repos_conflict}} =
             Repos.write(
               repo,
               [
                 {:create, "threads/plans/replies/0001.md", "Yes."},
                 {:create, "threads/plans/trunk.md", "x"}
               ],
               "Reply",
               @lily
             )

    assert {:error, %{kind: :sima_qian_repos_absent}} =
             Repos.read(repo, "threads/plans/replies/0001.md")

    # An update holds to the blob it read; a stale one is a conflict.
    assert {:ok, _} =
             Repos.write(
               repo,
               [{:put, "threads/plans/trunk.md", "For the month.", sha}],
               "Edit",
               @lily
             )

    assert {:error, %{kind: :sima_qian_repos_conflict}} =
             Repos.write(repo, [{:put, "threads/plans/trunk.md", "Stale.", sha}], "Edit", @lily)

    assert {:ok, _} = Repos.write(repo, [{:put, "notes.md", "any", :any}], "Note", @lily)
    assert {:ok, _} = Repos.write(repo, [{:put, "notes.md", "any again", :any}], "Note", @lily)

    assert {:ok, files} = Repos.tree(repo)
    paths = Enum.map(files, & &1.path)
    assert Enum.all?(["notes.md", "threads/.kind", "threads/plans/trunk.md"], &(&1 in paths))
    assert {:ok, [%{path: "threads/plans/trunk.md"}]} = Repos.list(repo, "threads/plans")

    assert {:ok, [%{subject: "Note", author: "Lily"} | _]} = Repos.log(repo, nil, 10)

    assert {:ok, [%{subject: "Edit", blob: now}, %{subject: "Post: Plans", blob: ^sha}]} =
             Repos.history(repo, "threads/plans/trunk.md", 10)

    assert {:ok, "For the month."} = Repos.blob(repo, now)
    assert {:ok, "For the week."} = Repos.blob(repo, sha)

    assert {:ok, _} = Repos.write(repo, [{:delete, "notes.md", :any}], "Gone", @lily)
    assert {:error, %{kind: :sima_qian_repos_absent}} = Repos.read(repo, "notes.md")

    # A commit pins what stood then (sima-qian#61), by its full sha or a
    # short one: the first commit had the week, not the month, and no notes.
    for pin <- [first, String.slice(first, 0, 12)] do
      assert {:ok, then} = Repos.snapshot_at(repo, pin)
      assert Repos.at(repo, then, "threads/plans/trunk.md") == "For the week."
      refute Map.has_key?(then, "notes.md")
    end

    assert {:ok, head} = Repos.head(repo)
    refute head == first
    assert {:error, %{kind: :sima_qian_repos_absent}} = Repos.snapshot_at(repo, "deadbeefdead")
    assert {:error, %{kind: :sima_qian_repos_absent}} = Repos.snapshot_at(repo, "not a sha")

    # A short sha resolves to its one commit (sima-qian#89), by 7, 12 or
    # 40 characters; one no commit begins with is absent, and anything
    # not 7 to 40 hex characters is refused as absent too.
    for prefix <- [String.slice(first, 0, 7), String.slice(first, 0, 12), first] do
      assert {:ok, ^first} = Repos.resolve(repo, prefix)
    end

    assert {:ok, ^head} = Repos.resolve(repo, String.slice(head, 0, 9))
    absent = absent_prefix(repo)

    assert {:error, %{kind: :sima_qian_repos_absent, details: d}} = Repos.resolve(repo, absent)
    assert d[:sha] == absent

    for bad <- ["abc12", "ABCDEF1", "not a sha", nil] do
      assert {:error, %{kind: :sima_qian_repos_absent}} = Repos.resolve(repo, bad)
    end
  end

  # A prefix of 7 that no commit of the repository begins with.
  defp absent_prefix(repo) do
    {:ok, log} = Repos.log(repo, nil, 100)
    taken = Enum.map(log, & &1.sha)

    Enum.find(
      ["0000000", "1111111", "2222222", "3333333"],
      fn p -> not Enum.any?(taken, &String.starts_with?(&1, p)) end
    )
  end

  # Neither adapter can make two commits sharing 7 hex characters in a
  # test, so the ambiguity both answer is held on the matching they share.
  test "a prefix two commits begin with is ambiguous, never absent (sima-qian#89)" do
    a = "abcdef1" <> String.duplicate("0", 33)
    b = "abcdef1" <> String.duplicate("1", 33)
    c = "1234567" <> String.duplicate("2", 33)

    assert {:error, %{kind: :sima_qian_repos_ambiguous, details: d}} =
             Repos.Adapter.one_commit("abcdef1", [a, b, c])

    assert d[:sha] == "abcdef1"
    assert d[:commits] == 2
    assert {:ok, ^a} = Repos.Adapter.one_commit("abcdef10", [a, b, c])

    assert {:error, %{kind: :sima_qian_repos_absent}} =
             Repos.Adapter.one_commit("fffffff", [a, b])
  end

  test "the adapters implement every callback forwarded by repository probes" do
    for adapter <- [Repos.Local, Repos.Gitea] do
      assert Repos.Adapter.behaviour_info(:callbacks) -- adapter.__info__(:functions) == []
    end
  end

  test "a local snapshot names the commit whose tree it returns, even with edits on disk" do
    repo = {:household, Ecto.UUID.generate()}
    dir = Repos.Local.dir(repo)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert Repos.snapshot_with_head(repo) == {:ok, %{}, nil}
    assert {:ok, commit} = Repos.write(repo, [{:create, "note.md", "First"}], "Note", @lily)
    File.write!(Path.join(dir, "note.md"), "Uncommitted")
    assert {:ok, %{"note.md" => sha}, ^commit} = Repos.snapshot_with_head(repo)
    assert {:ok, "First"} = Repos.blob(repo, sha)
    assert {:ok, digest} = Repos.blob_hash(repo, sha, "prefix")
    assert digest == :crypto.hash(:sha256, "prefixFirst")
  end

  test "the local adapter holds every condition", ctx do
    contract({:household, ctx.household})
  end

  test "Gitea holds the same conditions", ctx do
    if System.get_env("ONEIROI_GITEA_TEST_URL") do
      on_gitea(ctx.values)
      contract({:household, ctx.household})
    else
      IO.puts("skipped: no Gitea named (ONEIROI_GITEA_TEST_URL, ONEIROI_GITEA_TEST_TOKEN)")
    end
  end

  test "Gitea: a tree past one page is listed whole, its last page's null ending the walk (sima-qian#63)",
       ctx do
    if System.get_env("ONEIROI_GITEA_TEST_URL") do
      repo = {:household, ctx.household}
      dir = Repos.Local.dir(repo)
      File.mkdir_p!(Path.join(dir, "many"))
      for i <- 1..1500, do: File.write!(Path.join([dir, "many", "#{i}.md"]), "#{i}\n")
      {:ok, _} = Git.commit(dir, ["."], "Many")

      on_gitea(ctx.values)
      assert {:ok, :sent} = Gitea.sync_household(ctx.household)

      assert {:ok, files} = Repos.tree(repo)
      assert Enum.count(files, &String.starts_with?(&1.path, "many/")) == 1500
    else
      IO.puts("skipped: no Gitea named (ONEIROI_GITEA_TEST_URL, ONEIROI_GITEA_TEST_TOKEN)")
    end
  end
end
