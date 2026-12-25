defmodule Oneiroi.Seshat.SuccessionWorkspaceTest do
  @moduledoc """
  seshat#114 (the witness, 2026-12-01: one repository per succession,
  reusing the house workspace code whole cloth; never a household row):
  a succession's workspace is the house's code pointed at its own
  repository, its members the Gaia roster, none of the house's machinery
  running in it, and nobody off the roster acting in it.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, wren_id} = AgathosDaimon.create("Wren", slug, account.id, andrew)
    household = Gaia.household_id(account.id)
    judge_account = Fixtures.account!()

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: wren_id,
          episode: 3,
          dry_run: true
        },
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, wren_id}, "her own", Actor.platform())
    :ok = Gaia.admit(id, {:witness, judge_account.id}, "a judge's witness", Actor.platform())

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      {:ok, dir} = SimaQian.repository_dir(wren_id)
      File.rm_rf!(dir)
    end)

    {:ok,
     id: id,
     space: {:succession, id},
     slug: slug,
     household: household,
     andrew: andrew,
     wren: Actor.new(:resident, wren_id),
     judge: Actor.new(:witness, judge_account.id)}
  end

  test "the struct: its own repository, the roster, its citation prefix and audience, nothing of the house's machinery",
       ctx do
    assert {:ok, %Space{} = w} = Core.workspace(ctx.wren, ctx.space)
    id = ctx.id
    prefix = "succession/#{ctx.slug}-3:"

    assert %{
             kind: :succession,
             id: ^id,
             repo: {:workspace, ^id},
             cite_prefix: ^prefix,
             audience: %{kind: "workspace", id: ^id},
             dry_run: true,
             state: "open"
           } = w

    assert w.household_id == ctx.household

    assert Enum.map(w.members, &{&1.kind, &1.id}) == [
             {"resident", ctx.wren.id},
             {"witness", ctx.judge.id}
           ]

    assert Workspace.member_name(w, ctx.wren) == "Wren"

    for part <- [:contract, :ballots, :beats, :gate, :checkins, :mentions, :watch],
        do: refute(Workspace.runs?(w, part))

    # Its step threads run the house's rounds and single turns (seshat#121).
    assert Workspace.runs?(w, :rounds)
    assert Workspace.runs?(w, :direct_turns)

    assert Workspace.space(w) == ctx.space
  end

  test "the workspace's audience is its roster, resolved at decision time (kumbukumbu#124)",
       ctx do
    audience = Oneiroi.Kumbukumbu.audience("workspace", ctx.id)

    assert %{kind: "workspace", visibility: "shared", route: "household"} = audience

    assert audience.participants == ["resident:#{ctx.wren.id}", "witness:#{ctx.judge.id}"]

    :ok = Gaia.leave(ctx.id, {:witness, ctx.judge.id}, "left the panel", Actor.platform())

    assert Oneiroi.Kumbukumbu.audience("workspace", ctx.id).participants == [
             "resident:#{ctx.wren.id}"
           ]

    # A household's is unchanged: no participants resolved here.
    assert Oneiroi.Kumbukumbu.audience("household", ctx.household).participants == []
    assert Oneiroi.Kumbukumbu.audience("workspace", "not-a-uuid").participants == []
  end

  test "provisioned with WORKSPACE.md (the roster, the succession, a dry run) in CONTRACT.md's place",
       ctx do
    # Rendered by the handler on the roster's events (seshat#165), never
    # by the read.
    assert {:ok, files} =
             eventually(
               fn ->
                 drain(:seshat_household, with_scheduled: true)
                 Seshat.household_files(ctx.wren, space: ctx.space)
               end,
               &match?({:ok, %{documents: [_]}}, &1)
             )

    assert files.workspace_id == ctx.id
    assert Enum.map(files.documents, & &1.path) == ["WORKSPACE.md"]

    assert {:ok, %{kind: "workspace", content: text}} =
             Seshat.household_read(ctx.judge, "WORKSPACE.md", space: ctx.space)

    assert text =~ "Wren's succession, episode 3"
    assert text =~ "A dry run"
    assert text =~ "- Wren (resident)"
    assert text =~ "(witness)"
    assert Repos.text({:workspace, ctx.id}, "CONTRACT.md") == nil
  end

  test "her and a witness on the roster post and reply, no beats or turn in the way; the house never sees it",
       ctx do
    assert {:ok, %{path: thread}} =
             Seshat.household_post(
               ctx.wren,
               %{"title" => "What I hope for", "content" => "Read my packet's choices here."},
               space: ctx.space
             )

    # A witness posts too: no ballot bars witnesses here.
    assert {:ok, %{path: _}} =
             Seshat.household_post(ctx.judge, %{"title" => "A judge", "content" => "Hello."},
               space: ctx.space
             )

    assert {:ok, %{number: 1}} =
             Seshat.household_reply(ctx.judge, thread, %{"content" => "Noted."}, space: ctx.space)

    assert {:ok, %{number: 2}} =
             Seshat.household_reply(ctx.wren, thread, %{"content" => "Thank you."},
               space: ctx.space
             )

    assert {:ok, %{kind: "thread", replies: [_, _], cited_as: cited}} =
             Seshat.household_read(ctx.judge, thread, space: ctx.space)

    assert cited =~ ~r"^succession/#{ctx.slug}-3:thread/"

    assert {:ok, %{results: [%{path: ^thread}]}} =
             Seshat.household_search(ctx.judge, "choices", "everything", space: ctx.space)

    # Written to the workspace's repository, never the house's.
    assert Repos.text({:workspace, ctx.id}, thread <> "/trunk.md") =~ "What I hope for"
    {:ok, house} = Seshat.household_files(ctx.andrew)
    refute Enum.any?(house.documents, &(&1.path == thread))
  end

  # seshat#170 (amending #114): the files list reads the workspace whole
  # for a witness on the roster, a thread none of his residents wrote
  # included; it once filtered him by the house's own setting.
  test "a witness on the roster lists a thread only she posted in the files list", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.wren, %{"title" => "Mine", "content" => "Hers alone."},
        space: ctx.space
      )

    {:ok, files} = Seshat.household_files(ctx.judge, space: ctx.space)
    assert Enum.any?(files.documents, &(&1.path == thread))
    {:ok, hers} = Seshat.household_files(ctx.wren, space: ctx.space)
    assert Enum.map(files.documents, & &1.path) == Enum.map(hers.documents, & &1.path)
  end

  test "no ballot or vote runs here, each refused by name", ctx do
    assert {:error, %{kind: :seshat_workspace_off}} =
             Seshat.household_post(
               ctx.wren,
               %{
                 "title" => "A rule",
                 "ballot" => %{"bundle" => [%{"rule" => "x"}], "term_days" => 1, "note" => "n"}
               },
               space: ctx.space
             )

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.wren, %{"title" => "T", "content" => "c"}, space: ctx.space)

    assert {:error, %{kind: :seshat_workspace_off}} =
             Seshat.household_reply(ctx.judge, thread, %{"vote" => "yes"}, space: ctx.space)
  end

  test "only roster members act: the house's own witness, off the roster, is refused by name",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.wren, %{"title" => "T", "content" => "c"}, space: ctx.space)

    for result <- [
          Seshat.household_read(ctx.andrew, thread, space: ctx.space),
          Seshat.household_files(ctx.andrew, space: ctx.space),
          Seshat.household_search(ctx.andrew, "c", "everything", space: ctx.space),
          Seshat.household_post(ctx.andrew, %{"title" => "x", "content" => "y"},
            space: ctx.space
          ),
          Seshat.household_reply(ctx.andrew, thread, %{"content" => "y"}, space: ctx.space),
          Seshat.household_read(Actor.new(:job, "x"), thread, space: ctx.space),
          Seshat.household_read(ctx.wren, thread, space: {:succession, Ecto.UUID.generate()}),
          Seshat.household_read(ctx.wren, thread, space: {:succession, "not-a-uuid"})
        ],
        do: assert({:error, %{kind: :seshat_workspace_not_member}} = result)

    # Off the roster, the judge's witness loses it too.
    :ok = Gaia.leave(ctx.id, {:witness, ctx.judge.id}, "left the panel", Actor.platform())

    assert {:error, %{kind: :seshat_workspace_not_member}} =
             Seshat.household_read(ctx.judge, thread, space: ctx.space)
  end

  test "whose succession a member means", ctx do
    assert {:ok, {:succession, id}} = Seshat.succession_space(ctx.wren)
    assert id == ctx.id
    assert {:ok, {:succession, ^id}} = Seshat.succession_space(ctx.judge, "Wren")
    assert {:ok, {:succession, ^id}} = Seshat.succession_space(ctx.judge, ctx.slug)
    assert {:ok, {:succession, ^id}} = Seshat.succession_space(ctx.judge, ctx.wren.id)

    assert {:error, %{kind: :seshat_workspace_not_member}} =
             Seshat.succession_space(ctx.judge, "someone-else")

    assert {:error, %{kind: :seshat_workspace_not_member}} =
             Seshat.succession_space(ctx.andrew, "Wren")
  end

  test "archived it is read as it was and written no more; removed nobody reads it", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.wren, %{"title" => "T", "content" => "c"}, space: ctx.space)

    :ok = Repos.archive({:workspace, ctx.id})
    :ok = Gaia.close_workspace(ctx.id, :archive, "the succession ended", Actor.platform())
    assert {:ok, _} = Seshat.household_read(ctx.judge, thread, space: ctx.space)

    assert {:error, %{kind: :sima_qian_repos_archived}} =
             Seshat.household_reply(ctx.wren, thread, %{"content" => "late"}, space: ctx.space)

    {:ok, id2} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: ctx.household,
          resident_id: ctx.wren.id,
          episode: 4,
          dry_run: true
        },
        "a dry run",
        Actor.platform()
      )

    on_exit(fn -> File.rm_rf!(Repos.Local.dir({:workspace, id2})) end)
    :ok = Gaia.admit(id2, {:resident, ctx.wren.id}, "her own", Actor.platform())
    :ok = Gaia.close_workspace(id2, :remove, "the dry run ended", Actor.platform())

    assert {:error, %{kind: :seshat_workspace_removed}} =
             Seshat.household_read(ctx.wren, "WORKSPACE.md", space: {:succession, id2})
  end
end
