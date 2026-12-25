defmodule Oneiroi.Seshat.CodeCitationsTest do
  @moduledoc """
  Code citations (seshat#146, #147): read only through the pull
  requests' port, the house's own repository access (brain#71), for the
  repository it serves. A file opens at its pin, says when it changed on
  the default branch since or is no longer there, and is never followed
  across a rename; a private or unserved repository reads "unreachable
  repository" with nothing of it, an unserved commit "unreachable
  commit", and a file needs its pin. The in-memory pull requests port;
  no network.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.Pulls.Fake
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat

  setup do
    Fake.clear()
    on_exit(&Fake.clear/0)
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    {:ok, her: %{id: resident.id, slug: resident.slug}, repo: Pulls.own_repo()}
  end

  test "a file opens at its pin, its lines anchored; the default branch's change, or its absence, is said",
       ctx do
    pin = "abcdef1234567"
    Fake.serve(pin)
    Fake.content(pin, "lib/a.ex", "one\ntwo\nthree\n")
    Fake.content(nil, "lib/a.ex", "one\ntwo\nthree\n")
    cite = "github/#{ctx.repo}:file/lib/a.ex@#{pin}#L2-L3"

    assert {:ok, %{label: label, notices: [], opens: opens, content: nil}} =
             Seshat.follow(ctx.her, cite, [])

    assert label == "lib/a.ex at #{String.slice(pin, 0, 12)} (#{ctx.repo})"
    assert opens.commit == pin and opens.path == "lib/a.ex"

    # The explicit read gives the file's words at the pin.
    assert {:ok, %{content: "one\ntwo\nthree\n"}} = Seshat.follow(ctx.her, cite, pinned: true)

    # Lines the file does not have: the whole file, said so.
    assert {:ok, %{notices: [%{reason: :anchor_not_found}]}} =
             Seshat.follow(ctx.her, "github/#{ctx.repo}:file/lib/a.ex@#{pin}#L40", [])

    # Changed on the default branch since the pin.
    Fake.content(nil, "lib/a.ex", "one\nTWO\n")

    assert {:ok, %{notices: [%{reason: :changed_since, words: words}]}} =
             Seshat.follow(ctx.her, cite, [])

    assert words == "cited at #{pin}; changed since on the default branch"

    # No longer at that path there: said, never followed to a new name.
    Fake.content(nil, "lib/a.ex", %{status: 404, headers: %{}, body: ""})

    assert {:ok, %{opens: %{path: "lib/a.ex"}, notices: [%{words: gone}]}} =
             Seshat.follow(ctx.her, cite, [])

    assert gone == "cited at #{pin}; changed since: no longer at lib/a.ex on the default branch"
  end

  test "an unserved repository, an unserved commit, a file with no pin: each in seshat#152's words",
       ctx do
    Fake.serve("abcdef1234567")

    assert {:unresolved, %{reason: :unreachable_repository, words: "unreachable repository"}} =
             Seshat.follow(ctx.her, "github/someone/private:file/lib/a.ex@abcdef1234567", [])

    assert {:unresolved, %{reason: :unreachable_commit, words: "unreachable commit"}} =
             Seshat.follow(ctx.her, "github/#{ctx.repo}:file/lib/a.ex@1234567abcdef", [])

    assert {:unresolved, %{reason: :code_needs_pin, words: "a code citation needs a pin"}} =
             Seshat.follow(ctx.her, "github/#{ctx.repo}:file/lib/a.ex", [])

    assert {:unresolved, %{reason: :no_such_revision}} =
             Seshat.follow(ctx.her, "github/#{ctx.repo}:file/lib/none.ex@abcdef1234567", [])

    # Nothing of a repository the access does not serve was read.
    refute Enum.any?(Fake.content_reads(), fn {path, _ref} -> path == "lib/a.ex" end)

    # A pull request of the served repository resolves; another's does not.
    assert {:ok, %{label: "pull request #7 (" <> _}} =
             Seshat.follow(ctx.her, "github/#{ctx.repo}:pr/7", [])

    assert {:unresolved, %{reason: :unreachable_repository}} =
             Seshat.follow(ctx.her, "github/someone/private:pr/7", [])
  end
end
