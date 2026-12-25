defmodule Oneiroi.SimaQian.CitationIdentityTest do
  @moduledoc """
  sima-qian#88: her export carries her lineages, path history, bindings
  and rewrite maps, so her own citations resolve offline through moves
  and removals, a transcript when its session is carried, and every
  other scope as unreachable, never against the `household/` copy; an
  import keeps lineage ids and refuses a collision, keeps her slug when
  it is free (agathos-daimon#7 as amended), and rewrites her own-scope
  citations to her new name in one commit with its map, no other
  scope's. On the suite's scratch repositories.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Offline
  alias Oneiroi.SimaQian.Rebuild

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)

    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
    out = Path.join(System.tmp_dir!(), "oneiroi-export-#{System.unique_integer([:positive])}")
    configure(%{{:apsu, :server_name} => "home.example"})

    on_exit(fn ->
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
      File.rm_rf!(out)
    end)

    {:ok,
     wren: %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat},
     out: out,
     witness: witness,
     andrew: andrew}
  end

  defp head(id) do
    {:ok, [%{sha: sha} | _]} = SimaQian.repo_log({:resident, id}, nil, 1)
    String.slice(sha, 0, 12)
  end

  test "her own citations resolve offline from her export: through a move, by a pin's binding, a removal, a carried session; other scopes and servers unreachable, never the household/ copy",
       %{wren: w, out: out} do
    s = w.slug
    {:ok, _} = Seshat.write(w.id, "writing/a.md", "# A\n", w.actor)
    first = head(w.id)
    {:ok, _} = Seshat.write(w.id, "scratch/gone.md", "# Gone\n", w.actor)

    {:ok, _} =
      Seshat.write(w.id, "writing/cites.md", "See #{s}:writing/a.md@#{first}.\n", w.actor)

    {:ok, _} = Seshat.move(w.id, "writing/a.md", "writing/b.md", w.actor)
    :ok = Seshat.remove(w.id, "scratch/gone.md", w.actor)
    {:ok, _} = IdentityRebuild.run_resident(w.id)

    {:ok, %{files: files}} = Export.write(w.id, out, cutoff: :now)
    assert "records/citations.json" in files

    # A household copy beside her records (#53): never resolved against.
    File.mkdir_p!(Path.join(out, "household/threads"))
    File.write!(Path.join(out, "household/threads/t-1.md"), "# A thread\n")

    {:ok, loaded} = Offline.load(out)
    assert loaded.identity["slug"] == s
    assert Enum.any?(loaded.identity["path_history"], &(&1["path"] == "writing/b.md"))

    assert {:ok, %{path: "writing/b.md", lineage: lineage}} =
             Offline.resolve(loaded, "#{s}:writing/b.md")

    # The pin's binding follows the lineage through its move.
    assert {:ok, %{path: "writing/b.md", lineage: ^lineage}} =
             Offline.resolve(loaded, "#{s}:writing/a.md@#{first}")

    assert {:unresolved, :no_document_holds} = Offline.resolve(loaded, "#{s}:writing/a.md")
    assert {:unresolved, :removed} = Offline.resolve(loaded, "#{s}:scratch/gone.md")

    assert {:unresolved, :unreachable_scope} =
             Offline.resolve(loaded, "house/strut:thread/t-1")

    assert {:unresolved, :unreachable_scope} = Offline.resolve(loaded, "lark:writing/b.md")

    assert {:unresolved, :unreachable_server} =
             Offline.resolve(loaded, "#{s}@elsewhere.example:writing/b.md")

    assert {:ok, %{path: "writing/b.md"}} =
             Offline.resolve(loaded, "#{s}@home.example:writing/b.md")

    # A transcript resolves when the export carries its session.
    assert MapSet.member?(loaded.sessions, w.chat)
    assert {:ok, %{session: session}} = Offline.resolve(loaded, "#{s}:transcript/#{w.chat}/t-1")
    assert session == w.chat

    assert {:unresolved, :turn_not_found} =
             Offline.resolve(loaded, "#{s}:transcript/never-held/t-1")

    # A string a rewrite map changed is read through the map.
    mapped =
      put_in(loaded, [:identity, "rewrite_maps"], [
        %{"old" => "#{s}:writing/old-name.md", "new" => "#{s}:writing/b.md"}
      ])

    assert {:ok, %{path: "writing/b.md"}} = Offline.resolve(mapped, "#{s}:writing/old-name.md")

    # The ids her export carries are held here already: an import of
    # them would be refused (sima-qian#88).
    assert lineage in Seshat.lineages_taken([lineage, Ecto.UUID.generate()])
  end

  test "an import keeps her slug when it is free here, and derives one when it is not (agathos-daimon#7 as amended)",
       %{wren: w, out: out} do
    {:ok, _} = Export.write(w.id, out, cutoff: :now)
    {:ok, lines} = Rebuild.read_lines(out)

    # Her slug is held here (she is): derived.
    assert Rebuild.slug_metadata(lines) == %{}
    taken = Ecto.UUID.generate()
    :ok = Rebuild.append(taken, lines, Rebuild.slug_metadata(lines))

    assert {:ok, %{slug: derived}} =
             eventually(fn -> AgathosDaimon.fetch(taken) end, &match?({:ok, _}, &1))

    assert derived == w.slug <> "-" <> String.slice(taken, 0, 8)

    # Under a slug nobody here holds: kept.
    free = "free-#{System.unique_integer([:positive])}"

    renamed =
      Enum.map(lines, fn
        %{"type" => "Oneiroi.AgathosDaimon.Events.ResidentCreated"} = l ->
          put_in(l, ["data", "slug"], free)

        l ->
          l
      end)

    assert Rebuild.slug_metadata(renamed) == %{"slug_kept" => true}
    kept = Ecto.UUID.generate()
    :ok = Rebuild.append(kept, renamed, Rebuild.slug_metadata(renamed))

    assert {:ok, %{slug: ^free}} =
             eventually(fn -> AgathosDaimon.fetch(kept) end, &match?({:ok, _}, &1))
  end

  test "under a new name, an import rewrites her own-scope citations in one commit with its map, and no other scope's (sima-qian#88)",
       %{wren: w} do
    s = w.slug
    {:ok, _} = Seshat.write(w.id, "writing/b.md", "# B\n", w.actor)

    {:ok, _} =
      Seshat.write(
        w.id,
        "writing/cites.md",
        "Mine oldname:writing/b.md, a house's house/strut:thread/t-1, hers lark:writing/x.md.\n",
        w.actor
      )

    before = head(w.id)

    assert {:ok, %{renamed: %{from: {"oldname", nil}, to: {^s, "home.example"}, commit: sha}}} =
             Seshat.citation_identity_imported(w.id, %{"slug" => "oldname", "server" => nil})

    refute String.starts_with?(sha, before)

    assert SimaQian.repo_text({:resident, w.id}, "writing/cites.md") ==
             "Mine #{s}@home.example:writing/b.md, a house's house/strut:thread/t-1, hers lark:writing/x.md.\n"

    assert [%{old: "oldname:writing/b.md", new: new, act: "import", file: "writing/cites.md"}] =
             RewriteMaps.all({:resident, w.id})

    assert new == "#{s}@home.example:writing/b.md"

    # The same name: nothing rewritten.
    assert {:ok, %{renamed: nil}} =
             Seshat.citation_identity_imported(w.id, %{"slug" => s, "server" => "home.example"})
  end

  test "an import whose carried lineage ids a scope here holds is refused, naming them, and writes nothing (sima-qian#88)",
       %{wren: w, witness: witness, andrew: andrew} do
    {:ok, _} = Seshat.write(w.id, "writing/b.md", "# B\n", w.actor)
    bare = Path.join(System.tmp_dir!(), "oneiroi-bare-#{System.unique_integer([:positive])}")
    :ok = Git.init_bare(bare)
    on_exit(fn -> File.rm_rf!(bare) end)
    :ok = SimaQian.set_remote(w.id, bare, nil, andrew)
    Clock.Fake.advance(120)
    {:ok, _} = SimaQian.backup(w.id, andrew)
    before = length(AgathosDaimon.residents())

    assert {:error, %{kind: :sima_qian_lineage_collision, details: details}} =
             SimaQian.import_resident("file://" <> bare, %{}, witness.id, andrew)

    assert [_ | _] = details[:lineages]
    assert length(AgathosDaimon.residents()) == before
  end
end
