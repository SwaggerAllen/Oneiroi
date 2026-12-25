defmodule Oneiroi.Seshat.SuccessionPrivacyTest do
  @moduledoc """
  seshat#115: every member of a succession's workspace reads its
  repository whole, she among them, so nothing sealed with the succession
  (her packet, the room, runs, baselines, judgments, blind letters,
  applied tags, the archive) is ever written to a `{:workspace, _}`
  repository, by any code path.

  Two holds. At runtime, `Household.Files` refuses a write to a
  workspace that names any path but its threads, shared copies, household
  documents, kind descriptors and WORKSPACE.md. In the source, nothing
  but the library's workspace front and Sima Qian's port names a
  `{:workspace, _}` repository, and Janus, which holds every sealed
  record, writes to no repository but hers and calls none of the house's
  writes.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  # What the succession seals, as a path a careless write might use.
  @sealed [
    "succession/packet.md",
    "packet/her-packet.md",
    "room/deliberation.md",
    "runs/3/answers.md",
    "baselines/q1.md",
    "judgments/judge-1.md",
    "letters/blind-a.md",
    "tags/applied.json",
    "archive/episode-1.md",
    "screening/run-1.md",
    # The room under a step thread's name, or its own (seshat#119).
    "threads/step-deliberation/trunk.md",
    "threads/step-room/replies/0001-oneiroi.md",
    "threads/deliberation/trunk.md",
    "shared/wren/succession/encounter-1-1.md",
    "notes.txt",
    "../outside.md"
  ]

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, wren_id} = AgathosDaimon.create("Wren", slug, account.id, andrew)
    household = Gaia.household_id(account.id)

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: wren_id,
          episode: 1,
          dry_run: false
        },
        "opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, wren_id}, "her own", Actor.platform())

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      {:ok, dir} = SimaQian.repository_dir(wren_id)
      File.rm_rf!(dir)
    end)

    {:ok, id: id, wren: Actor.new(:resident, wren_id)}
  end

  test "a write naming anything sealed is refused, and nothing of it lands", ctx do
    {:ok, w} = Core.workspace(ctx.wren, {:succession, ctx.id})
    {:ok, view} = Core.provision_for_write(w)

    for path <- @sealed do
      assert {:error, %{kind: :seshat_workspace_sealed}} =
               Files.commit(view, [{:create, path, "sealed words"}], "x", Repos.platform()),
             "#{path} was not refused"
    end

    # A whole commit is refused when any one path in it is sealed.
    assert {:error, %{kind: :seshat_workspace_sealed}} =
             Files.commit(
               view,
               [{:create, "threads/ok/trunk.md", "fine"}, {:create, "room/x.md", "sealed"}],
               "x",
               Repos.platform()
             )

    {:ok, tree} = Repos.tree({:workspace, ctx.id})
    paths = Enum.map(tree, & &1.path)
    assert "WORKSPACE.md" in paths
    refute Enum.any?(paths, &String.contains?(&1, "sealed"))
    assert Enum.all?(paths, &(&1 == "WORKSPACE.md" or String.starts_with?(&1, "threads/")))

    # What the house's code writes there still lands.
    assert {:ok, _} =
             Seshat.household_post(ctx.wren, %{"title" => "Fine", "content" => "words"},
               space: {:succession, ctx.id}
             )
  end

  test "a step thread takes the three steps alone: the room is never written there (seshat#119)",
       ctx do
    entry = %{seq: 1, kind: "event", event: "RoomPosted", party: nil, text: "the room's words"}

    for step <- ~w(deliberation room) do
      assert {:error, %{kind: :seshat_workspace_sealed}} =
               Seshat.succession_step_write(ctx.id, step, entry)
    end

    assert :ok =
             Seshat.succession_step_write(ctx.id, "c0", %{
               entry
               | event: "C0Selected",
                 text: "A record put in."
             })

    # Written once by its place in the stream.
    assert :ok =
             Seshat.succession_step_write(ctx.id, "c0", %{
               entry
               | event: "C0Selected",
                 text: "A record put in."
             })

    assert [%{seq: 1, text: "A record put in."}] = Seshat.succession_step_entries(ctx.id, "c0")
    {:ok, tree} = Repos.tree({:workspace, ctx.id})
    refute Enum.any?(tree, &String.contains?(&1.path, "room"))
  end

  test "the house's own repository is not held to the workspace's rule" do
    assert :ok = Files.unsealed({:household, Ecto.UUID.generate()}, [{:create, "room/x.md", ""}])
  end

  # ---- the source ----

  @lib Path.expand("../../../lib", __DIR__)

  defp sources(glob), do: Path.wildcard(Path.join(@lib, glob))

  defp rel(file), do: Path.relative_to(file, @lib)

  test "only the library's workspace front and Sima Qian's port name a {:workspace, _} repository" do
    naming =
      for file <- sources("**/*.ex"),
          File.read!(file) =~ ~r/\{:workspace,/,
          do: rel(file)

    allowed =
      MapSet.new([
        "oneiroi/seshat/household/workspace.ex",
        "oneiroi/seshat/household/core.ex",
        "oneiroi/seshat/household/files.ex",
        "oneiroi/sima_qian/repos.ex",
        "oneiroi/sima_qian/repos/local.ex",
        "oneiroi/sima_qian/repos/gitea.ex",
        "oneiroi/sima_qian/gitea.ex",
        "oneiroi/sima_qian/workspace_readers_worker.ex",
        "oneiroi/sima_qian/workspace_close_worker.ex"
      ])

    assert MapSet.subset?(MapSet.new(naming), allowed),
           "a {:workspace, _} repository named outside the workspace front: #{inspect(naming -- MapSet.to_list(allowed))}"
  end

  test "Janus, which holds every sealed record, writes to no repository but hers and calls none of the house's writes" do
    janus = sources("oneiroi/janus/**/*.ex") ++ sources("oneiroi/janus.ex")
    assert janus != []

    for file <- janus, text = File.read!(file) do
      refute text =~ ~r/\{:workspace\b/, "#{rel(file)} names a workspace repository"

      refute text =~
               ~r/household_(post|reply|promote|edit)\b|Household\.(post|reply|promote|edit)\b/,
             "#{rel(file)} writes through the house's code"

      for [_, target] <-
            Regex.scan(~r/Repos\.(?:write|copy|graft|archive|delete)\(\s*([^,\)]+)/, text) do
        assert target =~ ~r/\A\{:resident\z/,
               "#{rel(file)} writes to #{target}, not her own repository"
      end
    end
  end
end
