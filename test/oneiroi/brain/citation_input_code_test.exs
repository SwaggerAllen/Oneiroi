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
  alias Oneiroi.Brain.Pulls
  alias Oneiroi.Brain.Pulls.Fake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.SimaQian.Repos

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
end
