defmodule Oneiroi.Seshat.BindingTest do
  @moduledoc """
  Binding by time (seshat#145) and the identity rebuild (seshat#149): an
  occurrence binds to the lineage that held its path at its moment,
  never the current holder; moved, removed and archived lineages are
  followed and said; unbound, ambiguous and pins that bind nothing say
  so in seshat#152's words; a rewrite recorded in a map carries the
  binding; a carried string keeps its binding; the rebuild is
  idempotent, marks its scopes, and derives a house's lineages from its
  repository's history. The suite's own scratch repositories; no
  network.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    {:ok, andrew: andrew, wren: Actor.new(:resident, id), id: id, s: slug}
  end

  defp lineage(id, path), do: Enum.find(Seshat.documents(id), &(&1.path == path)).lineage

  defp head(id) do
    {:ok, [%{sha: sha} | _]} = SimaQian.repo_log({:resident, id}, nil, 1)
    sha
  end

  defp by_target(id, path), do: id |> Seshat.references(path) |> Map.new(&{&1.target, &1})

  test "an occurrence binds to the lineage that held its path when its string first appeared, never the current holder; a moved one is followed (seshat#145, #149)",
       ctx do
    %{id: id, s: s} = ctx
    {:ok, _} = Seshat.write(id, "scratch/pad.md", "pad\n", ctx.wren)
    before = head(id)
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Garden\n", ctx.wren)
    a = lineage(id, "writing/garden.md")
    at_a = head(id)
    {:ok, _} = Seshat.write(id, "writing/notes.md", "See #{s}:writing/garden here.\n", ctx.wren)

    # Before the rebuild nothing is bound: the path's history is not whole.
    refute RebuildMark.done?({:resident, id})
    assert %{binding: nil} = by_target(id, "writing/notes.md")["#{s}:writing/garden"]

    # The document moves, and a new one is written at its old path.
    {:ok, _} = Seshat.move(id, "writing/garden.md", "writing/flowers.md", ctx.wren)
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Another garden\n", ctx.wren)
    b = lineage(id, "writing/garden.md")
    assert b != a

    # An occurrence whose citing record has no history to read: its
    # moment can't be placed.
    Scope.resident(id, fn ->
      Repo.insert_all(Store.Reference, [
        %{
          resident_id: id,
          from_path: "writing/ghost.md",
          ordinal: 1,
          from_kind: "writing",
          target: "#{s}:writing/garden",
          slug: s,
          kind: "writing",
          ref: "garden"
        }
      ])
    end)

    assert {:ok, %{"bound" => 1, "ambiguous" => 1}} = IdentityRebuild.run_resident(id)
    assert RebuildMark.done?({:resident, id})

    # Bound to the lineage the path held then, which moved: followed, said
    # from where; its identity the lineage.
    notes = by_target(id, "writing/notes.md")

    assert %{binding: ^a, identity: ^a, resolved: true, label: label} =
             notes["#{s}:writing/garden"]

    assert label =~ "followed from writing/garden.md" and label =~ "moved to writing/flowers.md"

    # Never guessed: the ambiguous one says how many have held the path.
    assert [%{binding: "ambiguous", resolved: false, reason: reason}] =
             Seshat.references(id, "writing/ghost.md")

    assert reason ==
             "ambiguous: 2 documents have held this path: writing/flowers.md, writing/garden.md"

    # Since the rebuild, a new string binds when it is extracted; a pin
    # binds to what held the path at the pin, whenever it was written.
    {:ok, _} =
      Seshat.write(
        id,
        "writing/later.md",
        "Now #{s}:writing/garden, then #{s}:writing/garden.md@#{at_a}, " <>
          "#{s}:writing/garden.md@#{before} and #{s}:writing/garden.md@0000000.\n",
        ctx.wren
      )

    later = by_target(id, "writing/later.md")
    assert %{binding: ^b, resolved: true, label: "Another garden"} = later["#{s}:writing/garden"]
    assert %{binding: ^a} = later["#{s}:writing/garden.md@#{at_a}"]

    assert %{binding: "no_such_revision", reason: no_revision} =
             later["#{s}:writing/garden.md@#{before}"]

    assert no_revision == "no such revision: writing/garden.md held nothing at #{before}"

    assert %{binding: "no_such_commit", reason: "no such commit"} =
             later["#{s}:writing/garden.md@0000000"]

    # A string carried unchanged keeps its binding through an edit.
    {:ok, _} =
      Seshat.write(id, "writing/notes.md", "See #{s}:writing/garden here.\n\nMore.\n", ctx.wren)

    assert %{binding: ^a} = by_target(id, "writing/notes.md")["#{s}:writing/garden"]

    # The rebuild again changes nothing it bound, and writes no row twice.
    assert {:ok, %{"path_history_rows" => 0}} = IdentityRebuild.run_resident(id)
    assert %{binding: ^a} = by_target(id, "writing/notes.md")["#{s}:writing/garden"]
  end

  test "unbound, never held, removed and archived are each said; a pin after the archive binds nothing; the owner's report lists what did not bind (seshat#145, #149, #152)",
       ctx do
    %{id: id, s: s} = ctx
    {:ok, _} = Seshat.write(id, "scratch/gone.md", "# Gone\n", ctx.wren)
    {:ok, _} = Seshat.write(id, "writing/old.md", "# Old\n", ctx.wren)

    {:ok, _} =
      Seshat.write(
        id,
        "writing/early.md",
        "Cites #{s}:writing/later, #{s}:writing/never, #{s}:scratch/gone and #{s}:writing/old.\n",
        ctx.wren
      )

    :ok = Seshat.remove(id, "scratch/gone.md", ctx.wren)
    {:ok, _} = Seshat.archive(id, "writing/old.md", "kept apart", ctx.wren)
    after_archive = head(id)
    {:ok, _} = Seshat.write(id, "writing/later.md", "# Later\n", ctx.wren)

    {:ok, _} = IdentityRebuild.run_resident(id)
    early = by_target(id, "writing/early.md")

    # A later document at the path never captures an occurrence from
    # before it.
    assert %{binding: "unbound", reason: "no document held this path when cited"} =
             early["#{s}:writing/later"]

    assert %{binding: "unbound", reason: "no such document"} = early["#{s}:writing/never"]

    assert %{resolved: false, reason: "removed on " <> removed} = early["#{s}:scratch/gone"]
    assert removed =~ "by the resident"

    assert %{resolved: true, label: archived} = early["#{s}:writing/old"]
    assert archived =~ "archived to archive/writing/old.md" and archived =~ "kept apart"

    # A pin after the archive, before any reuse: no such revision, though
    # the tombstone's bytes stand there.
    {:ok, _} =
      Seshat.write(id, "writing/pin.md", "At #{s}:writing/old.md@#{after_archive}.\n", ctx.wren)

    assert %{binding: "no_such_revision"} =
             by_target(id, "writing/pin.md")["#{s}:writing/old.md@#{after_archive}"]

    report = IdentityRebuild.report({:resident, id})

    assert Enum.sort(Enum.map(report, &{&1.from_path, &1.binding})) == [
             {"writing/early.md", "unbound"},
             {"writing/early.md", "unbound"},
             {"writing/pin.md", "no_such_revision"}
           ]
  end

  test "a rewrite recorded in a map carries the binding to the new string; without the map the new string is a new occurrence (seshat#149)",
       ctx do
    %{id: id, s: s} = ctx
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Garden\n", ctx.wren)
    a = lineage(id, "writing/garden.md")
    {:ok, _} = Seshat.write(id, "writing/mapped.md", "See #{s}:writing/garden here.\n", ctx.wren)
    {:ok, _} = Seshat.write(id, "writing/plain.md", "See #{s}:writing/garden here.\n", ctx.wren)
    {:ok, _} = Seshat.move(id, "writing/garden.md", "writing/flowers.md", ctx.wren)
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Another garden\n", ctx.wren)
    b = lineage(id, "writing/garden.md")

    # The same respelling in both; only one is recorded as a rewrite.
    respelled = "See #{s}:writing/garden.md here.\n"
    {:ok, _} = Seshat.write(id, "writing/mapped.md", respelled, ctx.wren)

    assert 1 ==
             Seshat.record_rewrite_map(
               {:resident, id},
               head(id),
               [
                 %{
                   old: "#{s}:writing/garden",
                   new: "#{s}:writing/garden.md",
                   file: "writing/mapped.md",
                   line: 1
                 }
               ],
               "migration",
               "the migration"
             )

    {:ok, _} = Seshat.write(id, "writing/plain.md", respelled, ctx.wren)
    old = "#{s}:writing/garden"
    assert [%{act: "migration", old: ^old}] = Seshat.rewrite_map({:resident, id})

    {:ok, _} = IdentityRebuild.run_resident(id)
    assert %{binding: ^a} = by_target(id, "writing/mapped.md")["#{s}:writing/garden.md"]
    assert %{binding: ^b} = by_target(id, "writing/plain.md")["#{s}:writing/garden.md"]
  end

  test "the rebuild derives a house's lineages from its repository's history, records its files' occurrences and binds them, once (seshat#144, #149)",
       ctx do
    {:ok, _} =
      Seshat.write(ctx.id, "design/note.md", "---\ntitle: A note\n---\n\nWords.\n", ctx.wren)

    {:ok, %{path: copy}} = Seshat.household_promote(ctx.wren, "design/note.md", %{})
    household = Oneiroi.Gaia.household_of(ctx.andrew)
    repo = {:household, household}
    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(ctx.andrew, house)

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "On the note",
        "content" => "Read house/#{house}:doc/#{copy} please."
      })

    # As if from before this build: no lineage, no occurrence recorded.
    {kind, scope_id} = key = PathHistory.key(repo)

    Scope.platform(fn ->
      Repo.delete_all(
        from(h in Store.HousePathHistory,
          where: h.scope_kind == ^kind and h.scope_id == ^scope_id
        )
      )

      Repo.delete_all(
        from(r in Store.HouseReference, where: r.scope_kind == ^kind and r.scope_id == ^scope_id)
      )
    end)

    assert PathHistory.house_rows(repo, copy) == []

    # The copy and the post, each citing.
    assert {:ok, %{"files_recorded" => 2, "unbound" => 0, "ambiguous" => 0}} =
             IdentityRebuild.run_house(repo)

    assert [%{event: "written", lineage: lineage}] = PathHistory.house_rows(repo, copy)
    assert PathHistory.house_lineage(repo, copy) == lineage

    assert [%{binding: ^lineage, identity: ^lineage}] =
             Scope.platform(fn -> Tables.house_scope_references(key) end)
             |> Enum.filter(&(&1.target == "house/#{house}:doc/#{copy}"))

    # Again: the same lineage, no row twice.
    assert {:ok, %{"path_history_rows" => 0}} = IdentityRebuild.run_house(repo)
    assert [%{lineage: ^lineage}] = PathHistory.house_rows(repo, copy)
    assert RebuildMark.done?(repo)

    # Since the rebuild, a new post's citation binds at its commit.
    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "Again",
        "content" => "And house/#{house}:doc/#{copy}#Words too."
      })

    assert [%{binding: ^lineage}] =
             Scope.platform(fn -> Tables.house_scope_references(key) end)
             |> Enum.filter(&(&1.target == "house/#{house}:doc/#{copy}#Words"))
  end
end
