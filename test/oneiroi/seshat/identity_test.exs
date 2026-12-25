defmodule Oneiroi.Seshat.IdentityTest do
  @moduledoc """
  The identity data layer (seshat#143, #144): every document a lineage
  and every scope an append-only path history; the derivation the
  identity rebuild runs over a resident's stream; the lineage that held
  a path at a commit; a citation's occurrence kept apart from its target,
  with its pin, anchor and count; cited-by by identity; and the house's
  own lineages, copies and occurrences. The suite's own scratch
  repositories; no network.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Citations.PathHistory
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

    {:ok, andrew: andrew, wren: Actor.new(:resident, id), id: id, slug: slug}
  end

  defp lineage(id, path), do: Enum.find(Seshat.documents(id), &(&1.path == path)).lineage

  defp head(id) do
    {:ok, [%{sha: sha} | _]} = SimaQian.repo_log({:resident, id}, nil, 1)
    sha
  end

  defp events(rows), do: Enum.map(rows, &{&1.path, &1.event})

  test "a lineage is given at registration and kept through a move; a reused path is a new one; removal and archive end one (seshat#144)",
       ctx do
    id = ctx.id
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# A\n\nFirst.\n", ctx.wren)
    a = lineage(id, "scratch/a.md")
    assert is_binary(a)

    # A version is no act of the path history.
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# A\n\nSecond.\n", ctx.wren)
    assert lineage(id, "scratch/a.md") == a
    assert [%{event: "written", lineage: ^a}] = PathHistory.rows(id, "scratch/a.md")

    # Moved, it keeps its lineage; the old path, written again, is a new one.
    {:ok, _} = Seshat.move(id, "scratch/a.md", "writing/a.md", ctx.wren)
    assert lineage(id, "writing/a.md") == a
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# Another\n", ctx.wren)
    b = lineage(id, "scratch/a.md")
    assert is_binary(b) and b != a

    assert [
             %{lineage: ^a, opened: %{event: "written"}, closed: %{event: "moved_out"}},
             %{lineage: ^b, opened: %{event: "written"}, closed: nil}
           ] = PathHistory.intervals(id, "scratch/a.md")

    assert events(PathHistory.lineage(id, a)) == [
             {"scratch/a.md", "written"},
             {"scratch/a.md", "moved_out"},
             {"writing/a.md", "moved_in"}
           ]

    assert PathHistory.now(id, a) == {:held, "writing/a.md"}

    # Removed, it ends as removed, by whom.
    :ok = Seshat.remove(id, "scratch/a.md", ctx.wren)
    assert {:removed, %{actor_kind: "resident"}} = PathHistory.now(id, b)

    # Archived, it goes to archive/<path> and ends; the old path's file is
    # a tombstone and no lineage, and a write there starts a new one.
    {:ok, _} = Seshat.archive(id, "writing/a.md", "done with it", ctx.wren)

    assert {:archived, %{other_path: "archive/writing/a.md", why: "done with it"}} =
             PathHistory.now(id, a)

    assert PathHistory.tombstones(id) == ["writing/a.md"]
    {:ok, _} = Seshat.write(id, "writing/a.md", "# A third\n", ctx.wren)
    c = lineage(id, "writing/a.md")
    assert c not in [a, b]
    assert PathHistory.tombstones(id) == []

    assert events(PathHistory.rows(id, "writing/a.md")) == [
             {"writing/a.md", "moved_in"},
             {"writing/a.md", "archived"},
             {"writing/a.md", "written"}
           ]
  end

  test "the derivation reconstructs the projector's lineages and rows from the stream, and from events with no lineage in them (seshat#144, #149)",
       ctx do
    id = ctx.id
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# A\n", ctx.wren)
    {:ok, _} = Seshat.move(id, "scratch/a.md", "writing/a.md", ctx.wren)
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# B\n", ctx.wren)
    :ok = Seshat.remove(id, "scratch/a.md", ctx.wren)
    {:ok, _} = Seshat.write(id, "scratch/c.md", "# C\n", ctx.wren)
    {:ok, _} = Seshat.archive(id, "scratch/c.md", "kept apart", ctx.wren)

    recorded = Commanded.EventStore.stream_forward(Oneiroi.Commanded, "library-" <> id)
    recorded = Enum.to_list(recorded)

    projected =
      for path <- ["scratch/a.md", "writing/a.md", "scratch/c.md", "archive/scratch/c.md"],
          r <- PathHistory.rows(id, path),
          do: {r.position, r.path, r.lineage, r.event}

    derived = Lineages.derive(id, recorded)
    shape = fn rows -> rows |> Enum.map(&{&1.position, &1.path, &1.lineage, &1.event}) end
    assert Enum.sort(shape.(derived.rows)) == Enum.sort(projected)

    # An event from before this build carries no lineage: the fold mints
    # the one it was given, so the rebuild agrees with every live id.
    legacy =
      Enum.map(recorded, fn r ->
        %{r | data: r.data |> Map.put(:lineage, nil) |> Map.put(:registers, nil)}
      end)

    assert Enum.sort(shape.(Lineages.derive(id, legacy).rows)) == Enum.sort(projected)

    # Its rows land once: a row the projector holds is never written twice.
    assert PathHistory.insert_derived(id, Lineages.derive(id, legacy).rows) == 0
  end

  test "a lineage at a commit: the one whose interval at the path holds it, and none where no document held the path (seshat#145's read)",
       ctx do
    id = ctx.id
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# A\n", ctx.wren)
    a = lineage(id, "scratch/a.md")
    c1 = head(id)
    {:ok, _} = Seshat.move(id, "scratch/a.md", "writing/a.md", ctx.wren)
    c2 = head(id)
    {:ok, _} = Seshat.write(id, "scratch/a.md", "# B\n", ctx.wren)
    b = lineage(id, "scratch/a.md")
    c3 = head(id)

    assert PathHistory.lineage_at(id, "scratch/a.md", c1) == {:ok, a}
    assert PathHistory.lineage_at(id, "scratch/a.md", c2) == :none
    assert PathHistory.lineage_at(id, "scratch/a.md", c3) == {:ok, b}
    assert PathHistory.lineage_at(id, "writing/a.md", c1) == :none
    assert PathHistory.lineage_at(id, "writing/a.md", c3) == {:ok, a}

    assert {:error, %{kind: :seshat_no_such_commit}} =
             PathHistory.lineage_at(id, "scratch/a.md", "0000000")
  end

  test "each distinct string is one occurrence with its pin, anchor and count; cited-by finds every one by identity (seshat#143)",
       ctx do
    id = ctx.id
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Garden\n", ctx.wren)
    pin = head(id)
    s = ctx.slug

    text = """
    # Notes

    See #{s}:writing/garden and #{s}:writing/garden again, then
    #{s}:writing/garden.md@#{pin} and #{s}:writing/garden#Garden.
    The bookmark #{s}:bookmark/3, twice: #{s}:bookmark/3.
    """

    {:ok, _} = Seshat.write(id, "writing/notes.md", text, ctx.wren)
    refs = Seshat.references(id, "writing/notes.md")

    assert Enum.map(refs, &Map.take(&1, [:target, :count, :pin, :anchor, :identity])) == [
             %{target: "#{s}:writing/garden", count: 2, pin: nil, anchor: nil, identity: nil},
             %{
               target: "#{s}:writing/garden.md@#{pin}",
               count: 1,
               pin: pin,
               anchor: nil,
               identity: nil
             },
             %{
               target: "#{s}:writing/garden#Garden",
               count: 1,
               pin: nil,
               anchor: "Garden",
               identity: nil
             },
             %{target: "#{s}:bookmark/3", count: 2, pin: nil, anchor: nil, identity: "3"}
           ]

    # Cited by: every spelling, pin and anchor of the document, one
    # target; the string as written stays on each.
    cited = Seshat.cited_by(id, "#{s}:writing/garden.md")

    assert Enum.map(cited, & &1.target) == [
             "#{s}:writing/garden",
             "#{s}:writing/garden.md@#{pin}",
             "#{s}:writing/garden#Garden"
           ]

    assert Enum.all?(cited, &(&1.from_path == "writing/notes.md" and &1.scope == nil))
    assert [%{count: 2}] = Seshat.cited_by(id, "#{s}:bookmark/3")
  end

  test "cited-by of a session lists its own citers and, apart, each cited turn (seshat#143)",
       ctx do
    id = ctx.id
    s = ctx.slug

    {:ok, _} =
      Seshat.write(id, "writing/one.md", "Whole: #{s}:transcript/main-1.\n", ctx.wren)

    {:ok, _} =
      Seshat.write(
        id,
        "writing/two.md",
        "A turn: #{s}:transcript/main-1/t9, and another: #{s}:transcript/main-1#t2.\n",
        ctx.wren
      )

    assert [
             %{from_path: "writing/one.md", turn: nil},
             %{from_path: "writing/two.md", turn: "t2"},
             %{from_path: "writing/two.md", turn: "t9"}
           ] =
             id
             |> Seshat.cited_by("#{s}:transcript/main-1")
             |> Enum.map(&Map.take(&1, [:from_path, :turn]))

    assert [%{turn: "t9"}] = Seshat.cited_by(id, "#{s}:transcript/main-1/t9")
  end

  test "a house document is a lineage of the house's own; a promotion is a copy edge to hers at its commit; the house's posts hold occurrences (seshat#58, #99, #143, #144)",
       ctx do
    id = ctx.id
    {:ok, _} = Seshat.write(id, "design/note.md", "---\ntitle: A note\n---\n\nWords.\n", ctx.wren)
    hers = lineage(id, "design/note.md")

    {:ok, %{path: copy}} = Seshat.household_promote(ctx.wren, "design/note.md", %{})
    household = Oneiroi.Gaia.household_of(ctx.andrew)
    repo = {:household, household}

    assert [%{event: "written", lineage: house_lineage, commit: commit}] =
             PathHistory.house_rows(repo, copy)

    assert house_lineage != hers and is_binary(commit)
    assert PathHistory.house_lineage(repo, copy) == house_lineage
    assert PathHistory.house_lineage_at(repo, copy, commit) == {:ok, house_lineage}

    assert [
             %{
               act: "promotion",
               source_scope_kind: "resident",
               source_scope_id: ^id,
               source_lineage: ^hers,
               source_path: "design/note.md"
             }
           ] = PathHistory.copies(repo, house_lineage)

    assert [%{lineage: ^house_lineage}] = PathHistory.copies_of({:resident, id}, hers)

    # Promoted again, the same copy and lineage, a new source commit's edge.
    {:ok, _} = Seshat.write(id, "design/note.md", "---\ntitle: A note\n---\n\nMore.\n", ctx.wren)
    {:ok, _} = Seshat.household_promote(ctx.wren, "design/note.md", %{})
    assert [%{event: "written"}] = PathHistory.house_rows(repo, copy)
    assert length(PathHistory.copies(repo, house_lineage)) == 2

    # A post citing her document: an occurrence in the house's own scope,
    # no edge in her library, and in her cited-by under the house's name.
    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "On the note",
        "content" => "Read #{ctx.slug}:design/note and #{ctx.slug}:design/note#Words."
      })

    # The copy's own `source:` names her document at its commit, and is
    # an occurrence of the house's too.
    cited = Seshat.cited_by(id, "#{ctx.slug}:design/note.md")
    assert Enum.all?(cited, &(&1.scope == "house"))

    assert [{^copy, pinned}, {"threads/" <> _, plain}, {"threads/" <> _, anchored}] =
             Enum.map(cited, &{&1.from_path, &1.target})

    assert pinned =~ "#{ctx.slug}:design/note.md@"
    assert plain == "#{ctx.slug}:design/note"
    assert anchored == "#{ctx.slug}:design/note#Words"
    assert Seshat.references(id, "design/note.md") == []
  end
end
