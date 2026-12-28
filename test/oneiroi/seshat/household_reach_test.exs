defmodule Oneiroi.Seshat.HouseholdReachTest do
  @moduledoc """
  The household reach read (seshat/household#8): for her paths, each
  one's current committed version and its reach, `open`, `promotable` or
  `held`, by her promotion's own checks, writing nothing. The picker's
  examples 30, 32 and 35 (screen:next-shell) are held here and in
  `OneiroiWeb.HouseholdReachRoutesTest`.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands.LeaveHouseholdResident
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seal
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    {:ok, _} = Seshat.household_name(andrew, "rook-#{System.unique_integer([:positive])}")

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(garden))
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok, andrew: andrew, id: id, slug: slug, key: key, lily: Actor.new(:resident, id)}
  end

  defp write!(ctx, path, words) do
    {:ok, _} = Seshat.write(ctx.id, path, words, ctx.lily)
    {:ok, [%{commit: commit} | _]} = Repos.history({:resident, ctx.id}, path, 1)
    commit
  end

  defp reach(ctx, paths) do
    {:ok, rows} = Seshat.household_reach(ctx.id, paths)
    rows
  end

  defp run(ctx, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: "t-now",
        resident: ctx.lily
      })

  # A transcript turn in the garden domain, copied into her library: its
  # promotion is withheld by the file's domain (kumbukumbu#85).
  defp garden_copy!(ctx, path) do
    at = ~U[2026-12-01 10:00:00Z]

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        "t-g",
        at,
        [%{role: :user, content: "the roses", sent_at: at, actor: ctx.andrew}],
        ctx.lily
      )

    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "t-g", nil, "garden", ctx.andrew)
    from = "#{ctx.slug}:transcript/#{ctx.key}/t-g"
    run(ctx, "document_write", %{path: path, from: from})
  end

  # Example 30's and 32's server half.
  test "a promotable draft, a held one unnamed, then open once promoted, and a later draft promotable again",
       ctx do
    first = write!(ctx, "design/note.md", "---\ntitle: A note\n---\n\nFirst words.\n")
    {:ok, _} = Seshat.classify(ctx.id, "design/note.md", nil, nil, "common", ctx.lily)
    garden_copy!(ctx, "design/g.md")

    assert [
             %{path: "design/note.md", commit: ^first, reach: "promotable"},
             %{path: "design/g.md", commit: nil, reach: "held"}
           ] = reach(ctx, ["design/note.md", "design/g.md"])

    # Her promotion agrees with the read, both ways.
    assert run(ctx, "household_promote", %{path: "design/g.md"}) =~ "withheld by policy"
    refute run(ctx, "household_promote", %{path: "design/note.md"}) =~ "Not done"

    assert [%{commit: ^first, reach: "open"}] = reach(ctx, ["design/note.md"])

    later = write!(ctx, "design/note.md", "---\ntitle: A note\n---\n\nSecond words.\n")
    assert later != first
    assert [%{commit: ^later, reach: "promotable"}] = reach(ctx, ["design/note.md"])
  end

  test "a path she has no document at, human/ and books/ read held, as a refused one does", ctx do
    rows = reach(ctx, ["design/none.md", "books/a-book/notes.md", "human/x/a.md"])

    assert Enum.all?(rows, &(&1.reach == "held" and &1.commit == nil))

    assert Enum.map(rows, & &1.path) == [
             "design/none.md",
             "books/a-book/notes.md",
             "human/x/a.md"
           ]

    # Nothing in the answer names a check, a domain or a reason.
    assert Enum.all?(rows, &(Map.keys(&1) |> Enum.sort() == [:commit, :path, :reach]))
  end

  test "an unclassified draft reads held, as her promotion of it is withheld", ctx do
    write!(ctx, "design/note.md", "Words.\n")

    assert [%{reach: "held", commit: nil}] = reach(ctx, ["design/note.md"])
    assert run(ctx, "household_promote", %{path: "design/note.md"}) =~ "withheld by policy"
  end

  test "it writes nothing: no event, no row, no file", ctx do
    write!(ctx, "design/note.md", "Words.\n")
    {:ok, _} = Seshat.classify(ctx.id, "design/note.md", nil, nil, "common", ctx.lily)
    garden_copy!(ctx, "design/g.md")
    before = Seal.snapshot(ctx.id)

    reach(ctx, ["design/note.md", "design/g.md", "design/none.md"])

    Seal.assert_unchanged(before, ctx.id)
  end

  test "a malformed ask is refused: no paths, more than 50, or not strings", ctx do
    for paths <- [[], Enum.map(1..51, &"d/#{&1}.md"), [1], nil] do
      assert {:error, %{kind: :seshat_household_reach_paths}} =
               Seshat.household_reach(ctx.id, paths)
    end
  end

  test "once she has left her house, every path reads held", ctx do
    write!(ctx, "design/note.md", "Words.\n")
    {:ok, _} = Seshat.classify(ctx.id, "design/note.md", nil, nil, "common", ctx.lily)
    assert [%{reach: "promotable"}] = reach(ctx, ["design/note.md"])

    {:ok, _} =
      HouseholdRouter.dispatch(
        %LeaveHouseholdResident{
          actor: ctx.andrew,
          at: Clock.now(),
          id: Gaia.household_of(ctx.andrew),
          resident_id: ctx.id,
          note: "custody moved to another account"
        },
        consistency: ["gaia_household"],
        returning: :events
      )

    assert [%{reach: "held", commit: nil}] = reach(ctx, ["design/note.md"])
  end

  # 195.9: the promotion's recheck (kumbukumbu#215) leans on the follow
  # that reads a journal row by its day and number, never its day whole.
  test "a journal row is no copy's source; a copy of its day has none to read again, and the read agrees with her promotion",
       ctx do
    {:ok, _} = Seshat.journal_add(ctx.id, "2026-12-01", "note", "first row words", ctx.lily)
    {:ok, _} = Seshat.journal_add(ctx.id, "2026-12-01", "note", "second row words", ctx.lily)

    refused =
      run(ctx, "document_write", %{path: "design/r.md", from: "#{ctx.slug}:journal/2026-12-01/2"})

    assert refused =~ "nothing was written"
    assert Repos.text({:resident, ctx.id}, "design/r.md") == nil

    copied =
      run(ctx, "document_write", %{path: "design/j.md", from: "#{ctx.slug}:journal/2026-12-01"})

    assert copied =~ "Copied from #{ctx.slug}:journal/2026-12-01@"
    assert Repos.text({:resident, ctx.id}, "design/j.md") =~ "(2) second row words"
    assert Seshat.Citations.copy_source_sources(ctx.id, "design/j.md", nil) == []

    {:ok, _} = Seshat.classify(ctx.id, "design/j.md", nil, nil, "common", ctx.lily)
    assert [%{path: "design/j.md", reach: "promotable"}] = reach(ctx, ["design/j.md"])
    refute run(ctx, "household_promote", %{path: "design/j.md"}) =~ "Not done"
    assert [%{reach: "open"}] = reach(ctx, ["design/j.md"])
  end
end
