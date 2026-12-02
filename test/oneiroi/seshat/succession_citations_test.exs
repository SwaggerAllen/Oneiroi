defmodule Oneiroi.Seshat.SuccessionCitationsTest do
  @moduledoc """
  seshat#116: a succession workspace's citation,
  `succession/<her slug>-<episode>:doc/<path>[@sha]` or `:thread/<id>`,
  parsed and read as it stood, for a member on its roster alone; refused
  to anyone else, and to everyone once the workspace is removed.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  test "the form parses, a thread or a document, pinned or not, and is found in a text" do
    assert {:ok, %{succession: "wren-12-3", kind: "doc", path: "design/plan.md", at: "abcdef1"}} =
             Citations.succession("succession/wren-12-3:doc/design/plan.md@abcdef1")

    assert {:ok, %{succession: "wren-3", kind: "thread", path: "threads/2026-a", at: nil}} =
             Citations.succession("succession/wren-3:thread/2026-a")

    assert :error = Citations.succession("house/wren:thread/a")
    assert :error = Citations.succession("succession/wren:thread/a")
    assert :error = Seshat.house_citation("succession/wren-3:thread/a")

    assert [
             %{
               slug: "succession/wren-3",
               kind: "thread",
               target: "succession/wren-3:thread/x@abcdef1"
             }
           ] =
             Citations.extract("See succession/wren-3:thread/x@abcdef1.")
  end

  describe "read_cited" do
    setup do
      account = Fixtures.account!()
      andrew = Actor.new(:witness, account.id)
      {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
      slug = "wren-#{System.unique_integer([:positive])}"
      {:ok, wren_id} = AgathosDaimon.create("Wren", slug, account.id, andrew)
      household = Gaia.household_id(account.id)
      judge = Actor.new(:witness, Fixtures.account!().id)
      wren = Actor.new(:resident, wren_id)

      {:ok, id} =
        Gaia.open_workspace(
          %{
            kind: "succession",
            household_id: household,
            resident_id: wren_id,
            episode: 2,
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

      {:ok, %{path: thread}} =
        Seshat.household_post(wren, %{"title" => "Plans", "content" => "First words."},
          space: {:succession, id}
        )

      {:ok, %{cited_as: cited}} =
        Seshat.household_read(wren, thread, space: {:succession, id})

      {:ok,
       id: id, wren: wren, judge: judge, andrew: andrew, thread: thread, cited: cited, slug: slug}
    end

    test "a member reads it as it stood; a later reply is said, not shown", ctx do
      assert ctx.cited =~ ~r"^succession/#{ctx.slug}-2:thread/.+@[0-9a-f]{12}$"
      {:ok, cite} = Seshat.succession_citation(ctx.cited)

      {:ok, _} =
        Seshat.household_reply(ctx.wren, ctx.thread, %{"content" => "Later."},
          space: {:succession, ctx.id}
        )

      assert {:ok, %{path: path, replies: [], since: "1 reply since it was cited"}} =
               Seshat.household_read_cited(ctx.judge, cite)

      assert path == ctx.thread
    end

    test "anyone off the roster is refused, and everyone once it is removed", ctx do
      {:ok, cite} = Seshat.succession_citation(ctx.cited)

      assert {:error, %{kind: :seshat_workspace_not_member}} =
               Seshat.household_read_cited(ctx.andrew, cite)

      :ok = Gaia.close_workspace(ctx.id, :remove, "the dry run ended", Actor.platform())

      for reader <- [ctx.wren, ctx.judge],
          do:
            assert(
              {:error, %{kind: :seshat_workspace_removed}} =
                Seshat.household_read_cited(reader, cite)
            )
    end
  end
end
