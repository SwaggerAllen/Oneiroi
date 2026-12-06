defmodule Oneiroi.Brain.PullsTest do
  @moduledoc """
  brain#71 (the witness, 2026-11-08, through Lily's letter #365): two
  reads of the platform's pull requests. pr_meta is everything but the
  diffs, with the list of files changed; pr_diffs is the diffs of the
  files named, exactly those, so how much of a pull request is in her
  context is her conscious choice.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Brain.Pulls.Fake
  alias Oneiroi.Brain.Tools

  setup do
    witness = Oneiroi.Fixtures.account!()
    resident = Oneiroi.Fixtures.resident!(witness)

    Process.put(:witness, witness)

    Process.put(:turn, %{
      resident_id: resident.id,
      session_key: "k",
      turn_ref: "t",
      resident: Oneiroi.Actor.new(:resident, resident.id)
    })

    Fake.clear()

    Fake.put(
      70,
      %{
        "title" => "House 30: the library by address",
        "body" => "Routes and sorts.",
        "user" => %{"login" => "lily-builder"},
        "state" => "closed",
        "merged_at" => "2026-11-09T00:16:00Z",
        "draft" => false,
        "head" => %{"ref" => "claude/house-30", "sha" => "abc"},
        "base" => %{"ref" => "main"},
        "created_at" => "2026-11-08T19:30:00Z",
        "updated_at" => "2026-11-09T00:16:00Z"
      },
      [
        %{
          "filename" => "lib/oneiroi/seshat/kinds.ex",
          "status" => "modified",
          "additions" => 30,
          "deletions" => 2,
          "patch" => "@@ -1 +1 @@\n-old\n+" <> String.duplicate("x", 30)
        },
        %{
          "filename" => "client/src/screens/library/Library.tsx",
          "status" => "modified",
          "additions" => 80,
          "deletions" => 20,
          "patch" => "@@ client @@"
        },
        %{"filename" => "logo.png", "status" => "added", "additions" => 0, "deletions" => 0}
      ],
      [%{"name" => "gates", "status" => "completed", "conclusion" => "success"}]
    )

    on_exit(&Fake.clear/0)
    :ok
  end

  defp run(name, args), do: Tools.run(name, Jason.encode!(args), Process.get(:turn))

  test "pr_meta says everything but the diffs, and lists the files as the menu" do
    text = run("pr_meta", %{number: 70})
    assert text =~ "Pull request #70: House 30: the library by address"
    assert text =~ "By lily-builder, merged 2026-11-09T00:16:00Z; claude/house-30 into main"
    assert text =~ "Checks: gates success"
    assert text =~ "Routes and sorts."
    assert text =~ "3 files changed (pr_diffs reads the ones you name):"
    assert text =~ "- lib/oneiroi/seshat/kinds.ex (modified, +30 −2)"
    refute text =~ "@@"
  end

  test "pr_diffs reads exactly the files named, cuts a long one and says how to read on" do
    text =
      run("pr_diffs", %{number: 70, files: ["lib/oneiroi/seshat/kinds.ex", "nope.ex", "logo.png"]})

    assert text =~ "## lib/oneiroi/seshat/kinds.ex (modified, +30 −2)"
    assert text =~ "-old"
    refute text =~ "@@ client @@"
    assert text =~ "Pull request #70 does not change nope.ex"
    assert text =~ "GitHub gives no diff for this file"

    values = :persistent_term.get({Oneiroi.Config, :values})

    configure_values(Map.put(values, {:brain, :pulls_diff_chars}, 10))

    cut = run("pr_diffs", %{number: 70, files: ["lib/oneiroi/seshat/kinds.ex"]})

    # The read contract (brain#135): the header, and the exact next call.
    assert cut =~
             "[pr_diffs · path: lib/oneiroi/seshat/kinds.ex · from: 0 · next_from: 10 · total: "

    assert cut =~
             ~s|The next page: pr_diffs with number: 70, files: ["lib/oneiroi/seshat/kinds.ex"], from: 10.)|

    assert run("pr_diffs", %{number: 70, files: ["lib/oneiroi/seshat/kinds.ex"], from: 10_000}) =~
             "Not done: from 10000 is past the end of lib/oneiroi/seshat/kinds.ex's diff: it has "

    assert run("pr_diffs", %{number: 70, files: ["lib/oneiroi/seshat/kinds.ex"], from: -1}) =~
             "Not done: from -1 is not an offset"

    assert run("pr_diffs", %{number: 70, files: ["lib/oneiroi/seshat/kinds.ex"], from: 10}) =~
             "-old"
  end

  test "a bad number, no files, or an unknown pull request is refused in words" do
    assert run("pr_meta", %{number: 999}) =~ "Not done"
    assert run("pr_diffs", %{number: 70, files: []}) =~ "Not done"
    assert run("pr_diffs", %{number: 70}) =~ "Not done"
    assert "pr_meta" in Tools.reads() and "pr_diffs" in Tools.reads()
  end

  # gaia#24 (the witness, 2026-11-08, Lily's letter #368): the witness's
  # own read token, set from the client, is what the reads send; without
  # one they are anonymous.
  test "the reads send the witness's GitHub token when one is stored, and none after it is revoked" do
    witness = Process.get(:witness)
    me = Oneiroi.Actor.new(:witness, witness.id)
    _ = run("pr_meta", %{number: 70})
    assert Enum.uniq(Fake.tokens()) == [nil]

    assert {:error, %{kind: :gaia_github_token_required}} =
             Oneiroi.Gaia.store_github_token(witness.id, "  ", me)

    :ok = Oneiroi.Gaia.store_github_token(witness.id, "ghp_witness", me)
    assert %{present: true} = Oneiroi.Gaia.github_token_status(witness.id)
    Fake.clear()
    Fake.put(70, %{"head" => %{"sha" => "abc"}, "title" => "t"}, [])
    _ = run("pr_meta", %{number: 70})
    assert Enum.uniq(Fake.tokens()) == ["ghp_witness"]

    :ok = Oneiroi.Gaia.revoke_github_token(witness.id, me)
    assert %{present: false} = Oneiroi.Gaia.github_token_status(witness.id)

    assert {:error, %{kind: :gaia_no_github_token}} =
             Oneiroi.Gaia.revoke_github_token(witness.id, me)
  end

  test "an unset token reads anonymously, never a crash; a tool that raises answers in words (brain#85)" do
    alias Oneiroi.Brain.Pulls.GitHub
    alias Oneiroi.Config.Secret

    # Production's optional secret arrives wrapped around nothing.
    for token <- [nil, Secret.wrap(nil), Secret.wrap("")] do
      refute Enum.any?(GitHub.headers(token), fn {name, _} -> name == "authorization" end)
    end

    assert {"authorization", "Bearer tok"} in GitHub.headers(Secret.wrap("tok"))

    # A client that raises: the tool says so and the turn goes on.
    Fake.raise_on(99)
    out = Tools.run("pr_meta", ~s({"number": 99}), Process.get(:turn))
    assert out =~ "Not done:"
    assert out =~ "failed inside the platform"

    # The call's own reads before the tool runs raise into words too
    # (brain#93; 2026-11-13 22:31Z, the zone read found the pool full and
    # the free-time turn crashed): here a resident id that is none.
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        out = Tools.run("bookmark_list", "{}", %{Process.get(:turn) | resident_id: "not-an-id"})
        assert out =~ "failed inside the platform before it ran"
        assert out =~ "It did nothing, so it can be tried again."
      end)

    assert log =~ "brain_tools_run_raised" or log =~ "raised before it ran"
  end

  describe "a failed read names what failed, and a refused witness token falls back (brain#168)" do
    alias Oneiroi.Config.Secret

    defp logged(fun), do: ExUnit.CaptureLog.with_log([level: :warning], fun)

    test "each failure is its own refusal, logged with its status and site, never the token" do
      # GitHub's primary limit: none remain, the reset in epoch seconds.
      Fake.fail(70, %{
        status: 403,
        headers: %{"x-ratelimit-remaining" => ["0"], "x-ratelimit-reset" => ["1796601600"]},
        body: %{"message" => "API rate limit exceeded for 203.0.113.7."}
      })

      {out, log} = logged(fn -> run("pr_meta", %{number: 70}) end)

      assert out =~
               "Not done: GitHub rate-limited this anonymous read (status 403), until 2026-12-"

      assert out =~ "GitHub's rate limit refused the pull request read"
      assert out =~ "raises it to 5,000"
      assert log =~ "brain_pulls_rate_limited"
      assert log =~ "brain_pulls_github_rate_limited"
      assert log =~ "status 403"

      # The secondary limit says so in its message alone; 429 is a limit too.
      Fake.clear()

      Fake.fail(70, %{
        status: 403,
        headers: %{},
        body: %{"message" => "You have exceeded a secondary rate limit."}
      })

      assert run("pr_diffs", %{number: 70, files: ["a.ex"]}) =~
               "GitHub rate-limited this anonymous read (status 403)."

      Fake.clear()
      Fake.fail(70, %{status: 429, headers: %{"retry-after" => ["60"]}, body: ""})

      assert run("pr_meta", %{number: 70}) =~
               "GitHub rate-limited this anonymous read (status 429)."

      # A 403 that is no limit, and any other status, are named.
      Fake.clear()
      Fake.fail(70, %{status: 403, headers: %{}, body: %{"message" => "Resource not accessible"}})
      assert run("pr_meta", %{number: 70}) =~ "Not done: GitHub answered status 403."

      Fake.clear()
      Fake.fail(70, %{status: 502, headers: %{}, body: ""})
      {out, log} = logged(fn -> run("pr_meta", %{number: 70}) end)

      assert out =~
               "Not done: GitHub answered status 502. GitHub answered the pull request read with a status"

      assert log =~ "brain_pulls_status" and log =~ "status 502"

      # No answer at all.
      Fake.clear()
      Fake.fail(70, :timeout)
      {out, log} = logged(fn -> run("pr_meta", %{number: 70}) end)

      assert out =~
               "Not done: GitHub did not answer the pull request read: the connection failed or timed out"

      assert log =~ "brain_pulls_github_transport" and log =~ "status none"

      # The platform's own token refused: named as the platform's, and
      # nothing else to fall back on.
      Fake.clear()
      put_pull()
      configure(%{{:brain, :github_token} => Secret.wrap("ghp_platform")})
      Fake.refuse("ghp_platform")
      {out, log} = logged(fn -> run("pr_meta", %{number: 70}) end)
      assert out =~ "Not done: GitHub refused the platform's BRAIN_GITHUB_TOKEN (status 401)."
      assert out =~ "The witness replaces his GitHub read token in settings"
      assert log =~ "brain_pulls_token_refused" and log =~ "the platform's BRAIN_GITHUB_TOKEN"
      refute log =~ "ghp_platform"
    end

    test "a refused witness token reads again without it, once, and the answer says so" do
      witness = Process.get(:witness)
      me = Oneiroi.Actor.new(:witness, witness.id)
      :ok = Oneiroi.Gaia.store_github_token(witness.id, "ghp_expired", me)
      Fake.refuse("ghp_expired")

      {out, log} = logged(fn -> run("pr_meta", %{number: 70}) end)
      assert out =~ "Pull request #70: House 30: the library by address"

      assert out =~
               "(GitHub refused the witness's GitHub read token, so this was read anonymously. He can replace it in settings, under Connections.)"

      # Refused once, then the rest of the call without it.
      assert Fake.tokens() == ["ghp_expired", nil, nil, nil]
      assert log =~ "brain_pulls_token_refused" and log =~ "the witness's GitHub read token"
      refute log =~ "ghp_expired"

      # With the platform's token set, the read falls back to it.
      Fake.clear()
      put_pull()
      Fake.refuse("ghp_expired")
      configure(%{{:brain, :github_token} => Secret.wrap("ghp_platform")})

      out = run("pr_diffs", %{number: 70, files: ["client/src/screens/library/Library.tsx"]})
      assert out =~ "@@ client @@"
      assert out =~ "so this was read with the platform's token."
      assert Fake.tokens() == ["ghp_expired", "ghp_platform"]

      # The fallback refused too: the refusal names the platform's token.
      Fake.refuse("ghp_platform")

      assert run("pr_meta", %{number: 70}) =~
               "Not done: GitHub refused the platform's BRAIN_GITHUB_TOKEN"
    end
  end

  describe "pr_meta pages by its own from (brain#168, brain#135)" do
    test "a long meta is cut with the call that reads on, and a from past the end is refused" do
      whole = run("pr_meta", %{number: 70})
      [header, _] = String.split(whole, "\n", parts: 2)
      "[pr_meta · from: 0 · next_from: end · total: " <> total = header
      total = total |> String.trim_trailing(" characters]") |> String.to_integer()

      configure(%{{:brain, :pulls_diff_chars} => 50})

      first = run("pr_meta", %{number: 70})
      assert first =~ "[pr_meta · from: 0 · next_from: 50 · total: #{total} characters]"
      assert first =~ "Pull request #70"
      refute first =~ "logo.png"
      assert first =~ "The next page: pr_meta with number: 70, from: 50.)"

      last = run("pr_meta", %{number: 70, from: total - 30})

      assert last =~
               "[pr_meta · from: #{total - 30} · next_from: end · total: #{total} characters]"

      assert last =~ "logo.png"
      refute last =~ "Not the end"

      assert run("pr_meta", %{number: 70, from: total}) =~
               "Not done: from #{total} is past the end of pull request #70's meta: it has #{total} characters"

      assert run("pr_meta", %{number: 70, from: -1}) =~ "Not done: from -1 is not an offset"
    end

    test "every read the bound pages is offered the from its cut names" do
      by_name = Map.new(Tools.definitions(), &{&1.function.name, &1.function.parameters})

      for name <- ["pr_meta", "source_list", "queue_list", "repo_log"] do
        assert %{from: %{type: "integer", minimum: 0}} = by_name[name].properties, name
      end

      # A write is offered no from it does not take.
      refute Map.has_key?(by_name["letter_send"].properties, :from)
    end
  end

  defp put_pull do
    Fake.put(
      70,
      %{"title" => "t", "head" => %{"sha" => "abc"}},
      [
        %{
          "filename" => "client/src/screens/library/Library.tsx",
          "status" => "modified",
          "patch" => "@@ client @@"
        }
      ]
    )
  end
end
