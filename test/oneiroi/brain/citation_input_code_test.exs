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

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.Pulls.Fake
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
      assert [%{occurrence: %{pin: ^pin}}] = Seshat.copy_sources(ctx.her.id, path, nil)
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

    test "a missing workspace stops both a direct copy and a promotion", ctx do
      cited = serve_private(ctx)
      args = %{space: "succession", path: "design/a.md"}

      assert as_lily(ctx, "household_post", Map.merge(args, %{kind: "design", from: cited})) =~
               "household post could not resolve the audience of the workspace"

      assert as_lily(ctx, "document_write", %{path: args.path, from: cited}) =~ "Copied from"

      assert as_lily(ctx, "household_promote", args) =~
               "household promote could not resolve the audience of the workspace"
    end

    test "a stripped code copy still checks the common room ceiling and each account at the pin",
         ctx do
      person = "account:" <> ctx.witness.id
      policy = %{"domain" => %{"person" => person, "domain" => "public"}, "default" => "allow"}

      {:ok, v} =
        AgathosDaimon.propose_contract(
          ctx.lily.id,
          %{"domain_policies" => [policy]},
          "A domain allowed to publish.",
          "declared",
          ctx.andrew
        )

      :ok = AgathosDaimon.agree_contract(ctx.lily.id, v, "yes", ctx.lily.actor)
      cited = serve_private(ctx)
      path = "design/code.md"
      assert as_lily(ctx, "document_write", %{path: path, from: cited}) =~ "Copied from"
      header = "---\nsource: #{cited}\n---\n\n"

      assert as_lily(ctx, "document_edit", %{path: path, edits: [%{old: header, new: ""}]}) =~
               path

      assert Repos.text({:resident, ctx.lily.id}, path) == "defmodule A do\nend\n"

      assert as_lily(ctx, "document_classify", %{path: path, domain: "public"}) =~
               "is a copy of #{cited}, whose labels are the common room"

      assert {:ok, _} =
               Seshat.propose_classification(ctx.lily.id, path, person, "public", nil, ctx.andrew)

      assert {:error, %{kind: :seshat_copy_past_source}} =
               Seshat.answer_classification(ctx.lily.id, path, true, nil, ctx.lily.actor)

      assert [%{occurrence: %{pin: "abcdef1234567"}}] =
               Seshat.copy_sources(ctx.lily.id, path, nil)

      Fake.refuse("ghp_other")

      for tool <- ~w(household_promote document_publish) do
        before = length(Fake.tokens())
        answer = as_lily(ctx, tool, %{path: path})

        assert answer =~
                 "#{String.replace(tool, "_", " ")} withheld: #{cited} is not readable by everyone in the house now.",
               answer

        assert "ghp_other" in Enum.drop(Fake.tokens(), before)
      end
    end

    test "a missing house stops a direct copy", ctx do
      cited = serve_private(ctx)

      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.delete_all(
          from(m in Oneiroi.Gaia.Store.HouseholdResident,
            where: m.resident_id == ^ctx.lily.id
          )
        )
      end)

      assert as_lily(ctx, "household_post", %{kind: "design", path: "design/a.md", from: cited}) =~
               "household post could not resolve the audience of the house"
    end

    # Exercise the interval after the delivery audience resolved, before
    # the roster or pinned lineage could be read.
    test "an empty roster stops widening", ctx do
      path = "design/a.md"

      assert as_lily(ctx, "document_write", %{path: path, from: serve_private(ctx)}) =~
               "Copied from"

      audience = %{kind: "household", id: Ecto.UUID.generate()}

      assert {:refused, words} =
               Tools.Copies.widening(
                 "document_publish",
                 path,
                 nil,
                 %{resident_id: ctx.lily.id},
                 audience
               )

      assert words =~ "document publish could not resolve the audience of the house"
    end

    test "a pin whose lineage cannot be placed stops widening", ctx do
      path = "design/a.md"

      assert as_lily(ctx, "document_write", %{path: path, from: serve_private(ctx)}) =~
               "Copied from"

      audience = %{kind: "household", id: ctx.h}

      assert {:refused, words} =
               Tools.Copies.widening(
                 "document_publish",
                 path,
                 "fffffff",
                 %{resident_id: ctx.lily.id},
                 audience
               )

      assert words =~ "document publish could not establish the lineage"
    end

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
