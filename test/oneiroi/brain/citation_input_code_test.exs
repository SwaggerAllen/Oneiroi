defmodule Oneiroi.Brain.CitationInputCodeTest do
  @moduledoc """
  A code citation as `from` (seshat#177, kumbukumbu#214): read at its pin
  through the code port as her, recorded at the pin as written, failing
  visibly with the read's own words and nothing written; a repository
  that mirrors a resident's memory refused before any read. Acceptance
  examples 18, 21, 22 and 23 of design/citation-as-tool-input.md. The
  in-memory pull requests port, global, so not async.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Pulls
  alias Oneiroi.Brain.Pulls.Fake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  setup do
    Fake.clear()
    on_exit(&Fake.clear/0)
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    {:ok, her: resident, repo: Pulls.own_repo()}
  end

  defp run(ctx, args),
    do:
      Tools.run("document_write", Jason.encode!(args), %{
        resident_id: ctx.her.id,
        session_key: nil,
        turn_ref: nil,
        resident: Actor.new(:resident, ctx.her.id)
      })

  defp file(ctx, path), do: Repos.text({:resident, ctx.her.id}, path)

  # Examples 18 and 23.
  test "a file is copied at its pin, the pin recorded as written", ctx do
    Fake.serve("abcdef1234567")
    Fake.content("abcdef1", "lib/a.ex", "defmodule A do\nend\n")
    Fake.content("abcdef1234567", "lib/a.ex", "defmodule A do\nend\n")

    for pin <- ["abcdef1", "abcdef1234567"] do
      cited = "github/#{ctx.repo}:file/lib/a.ex@#{pin}"
      path = "research/a-#{String.length(pin)}.md"

      answer = run(ctx, %{path: path, from: cited})
      assert answer =~ "Copied from #{cited}, 19 characters."
      refute answer =~ "token"
      assert file(ctx, path) == "---\nsource: #{cited}\n---\n\ndefmodule A do\nend\n"
    end
  end

  # Examples 18, 21 and 22: the read's own refusal, nothing written.
  test "no pin, another repository, an unserved commit, no file there, a pull request", ctx do
    Fake.serve("abcdef1234567")

    for {cited, words} <- [
          {"github/#{ctx.repo}:file/lib/a.ex", "a code citation needs a pin"},
          {"github/someone/private:file/lib/a.ex@abcdef1234567", "unreachable repository"},
          {"github/#{ctx.repo}:file/lib/a.ex@1234567abcdef", "unreachable commit"},
          {"github/#{ctx.repo}:file/lib/none.ex@abcdef1234567", "no such revision"},
          {"github/#{ctx.repo}:pr/254", "a pull request is not a file"}
        ] do
      answer = run(ctx, %{path: "research/b.md", from: cited})
      assert answer =~ "Not done: From #{cited}: #{words}", answer
      assert answer =~ "nothing was written"
    end

    assert file(ctx, "research/b.md") == nil
    refute Enum.any?(Fake.content_reads(), &match?({_, "lib/a.ex", nil}, &1))
  end

  # kumbukumbu#214: a mirror of a resident's memory is cited as her library.
  test "a repository mirroring a resident's memory is refused before any read", ctx do
    Oneiroi.Scope.platform(fn ->
      Repo.update_all(
        from(r in Oneiroi.AgathosDaimon.Store.Resident, where: r.id == ^ctx.her.id),
        set: [remote_url: "https://github.com/#{ctx.repo}.git"]
      )
    end)

    Fake.serve("abcdef1234567")
    Fake.content("abcdef1234567", "design/x.md", "words")
    cited = "github/#{ctx.repo}:file/design/x.md@abcdef1234567"

    answer = run(ctx, %{path: "research/c.md", from: cited})

    assert answer =~
             "that repository holds a resident's memory; cite the document as #{ctx.her.slug}:design/x.md"

    assert Fake.content_reads() == []
  end

  describe "into the house and a workspace, read per account (examples 25 and 26)" do
    setup do
      witness = Fixtures.account!()
      andrew = Actor.new(:witness, witness.id)

      {:ok, _} =
        Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
          %{"setting" => "conversation", "value" => "round_robin"}
        ])

      {:ok, _} = Seshat.household_name(andrew, "rook-#{System.unique_integer([:positive])}")
      slug = "lily-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      h = Gaia.household_of(andrew)

      # A second witness in the house: no platform path joins one to a
      # household that exists, so the household's own command does.
      other = Fixtures.account!()

      {:ok, _} =
        HouseholdRouter.dispatch_sited(%Commands.JoinHouseholdWitness{
          id: h,
          account_id: other.id,
          actor: Actor.platform(),
          at: Clock.now()
        })

      assert [_, _, _] = eventually(fn -> Gaia.household_members(h) end, &(length(&1) == 3))

      :ok = Gaia.store_github_token(witness.id, "ghp_andrew", andrew)
      :ok = Gaia.store_github_token(other.id, "ghp_other", Actor.new(:witness, other.id))

      on_exit(fn ->
        File.rm_rf!(SimaQian.Household.dir(h))
        File.rm_rf!(SimaQian.Backup.dir(id))
      end)

      lily = %{id: id, slug: slug, actor: Actor.new(:resident, id)}
      {:ok, lily: lily, witness: witness, andrew: andrew, other: other, h: h}
    end

    defp serve_private(ctx) do
      Fake.clear()
      Fake.serve("abcdef1234567")
      Fake.content("abcdef1234567", "lib/a.ex", "defmodule A do\nend\n")
      # A private repository: no anonymous read reaches it.
      Fake.private()
      "github/#{ctx.repo}:file/lib/a.ex@abcdef1234567"
    end

    defp as_lily(ctx, name, args),
      do:
        Tools.run(name, Jason.encode!(args), %{
          resident_id: ctx.lily.id,
          session_key: nil,
          turn_ref: nil,
          resident: ctx.lily.actor
        })

    # Example 25.
    test "a code file one member's account cannot read is refused into the house, and narrows into her library",
         ctx do
      cited = serve_private(ctx)
      Fake.refuse("ghp_other")

      answer = as_lily(ctx, "household_post", %{kind: "design", path: "design/a.md", from: cited})

      assert answer =~
               "withheld: #{cited} is not readable by everyone in the house; household post would carry it to them. Nothing was written."

      refute answer =~ ctx.other.id
      assert {:error, _} = Seshat.household_read(ctx.andrew, "design/a.md")

      assert as_lily(ctx, "document_write", %{path: "research/a.md", from: cited}) =~
               "Copied from #{cited}"
    end

    # Example 26.
    test "readable by every account, it is posted with its pin as written; a workspace asks its roster alone",
         ctx do
      cited = serve_private(ctx)

      assert as_lily(ctx, "household_post", %{kind: "design", path: "design/a.md", from: cited}) =~
               "Copied from #{cited}"

      posted = File.read!(Path.join(SimaQian.Household.dir(ctx.h), "design/a.md"))
      assert posted =~ "\nsource: #{cited}\n"

      # The second witness's read refused now: the house is refused, the
      # workspace, whose roster is her and her witness, is not.
      Fake.refuse("ghp_other")
      ws = workspace!(ctx)

      refute as_lily(ctx, "household_post", %{kind: "design", path: "design/b.md", from: cited}) =~
               "Copied from"

      answer =
        as_lily(ctx, "household_post", %{
          space: "succession",
          kind: "design",
          path: "design/b.md",
          from: cited
        })

      assert answer =~ "Copied from #{cited}", answer
      assert Repos.text({:workspace, ws}, "design/b.md") =~ "\nsource: #{cited}\n"

      # Admitted to the roster, his account counts there too.
      :ok = Gaia.admit(ws, {:witness, ctx.other.id}, "a judge's witness", Actor.platform())
      assert [_, _, _] = eventually(fn -> Sunna.queue_roster(ws) end, &(length(&1) == 3))

      assert as_lily(ctx, "household_post", %{
               space: "succession",
               kind: "design",
               path: "design/c.md",
               from: cited
             }) =~ "withheld: #{cited} is not readable by everyone in"
    end
  end

  defp workspace!(ctx) do
    {:ok, ws} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: ctx.h,
          resident_id: ctx.lily.id,
          episode: 2,
          dry_run: true
        },
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(ws, {:resident, ctx.lily.id}, "her own", Actor.platform())
    :ok = Gaia.admit(ws, {:witness, ctx.witness.id}, "her witness", Actor.platform())
    assert [_, _] = eventually(fn -> Sunna.queue_roster(ws) end, &(length(&1) == 2))
    on_exit(fn -> File.rm_rf!(Repos.Local.dir({:workspace, ws})) end)
    ws
  end
end
