defmodule Oneiroi.Seshat.IndexTest do
  @moduledoc "The index run: re-embed only on a hash or model change, three statements and no model call when nothing changed, a missing file, a failing provider, search, no bleed between residents, the nightly job."
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Repo
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Sources.IndexWorker
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    Model.clear()
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, witness: witness, id: resident.id, actor: actor, brain: brain, dir: dir}
  end

  defp embeddings_spent(id) do
    id
    |> Nisaba.budgets(:witness)
    |> Enum.find(&(&1.purpose == :embeddings))
    |> Map.fetch!(:spent_nanos)
  end

  test "the nightly re-cut pins the record and a metadata change retains its embeddings", ctx do
    path = "wiki/paragraphs.md"
    assert {:ok, _} = Seshat.write(ctx.id, path, "First\n\nSecond", ctx.brain)
    {:ok, head} = Repos.head({:resident, ctx.id})
    assert is_binary(head)
    assert {:ok, hits, :exact} = Seshat.search(ctx.id, "First", ctx.brain)
    assert length(hits) == 2
    assert Enum.all?(hits, &(&1.path == path and &1.commit == head and is_binary(&1.lineage)))

    Oneiroi.Scope.resident(ctx.id, fn ->
      Repo.update_all(Document, set: [paragraph_digest: nil])
    end)

    assert {:ok, %{embedded: 1, chunks: 2}} = Seshat.index(ctx.id, ctx.actor)
    assert {:ok, %{embedded: 0}} = Seshat.index(ctx.id, ctx.actor)
    spent = embeddings_spent(ctx.id)

    assert {:ok, _} =
             Seshat.write(ctx.id, path, "---\ntitle: New\n---\nFirst\n\nSecond", ctx.brain)

    assert {:ok, %{embedded: 0}} = Seshat.index(ctx.id, ctx.actor)
    assert embeddings_spent(ctx.id) == spent
    assert [%{title: "New", indexed_commit: ^head}] = Seshat.documents(ctx.id)
    {:ok, _} = Seshat.move(ctx.id, path, "wiki/moved.md", ctx.brain)
    assert {:ok, %{embedded: 0}} = Seshat.index(ctx.id, ctx.actor)
    assert {:ok, [hit | _], :exact} = Seshat.search(ctx.id, "First", ctx.brain)
    assert hit.path == "wiki/moved.md" and hit.indexed_path == path and hit.commit == head
  end

  test "a file is re-embedded only when its hash or the model changes; a run with nothing changed is three statements and no model call",
       ctx do
    id = ctx.id

    assert {:ok, %{indexed: true}} =
             Seshat.write(id, "writing/one.md", "# One\n\nFirst words.", ctx.brain)

    assert {:ok, %{indexed: true}} =
             Seshat.write(id, "wiki/two.md", "# Two\n\nSecond words.", ctx.brain)

    spent = embeddings_spent(id)
    assert spent > 0

    {{:ok, figures}, statements} = statements(fn -> Seshat.index(id, ctx.actor) end)
    assert %{scanned: 2, embedded: 0, chunks: 0, missing: 0} = figures

    assert length(statements) == 3,
           "expected three statements beyond the scope's own, got:\n" <>
             Enum.join(statements, "\n")

    assert Enum.at(statements, 0) =~ ~r/SELECT .* FROM "seshat_document"/
    assert Enum.at(statements, 1) =~ ~r/DELETE FROM "seshat_reference"/
    assert Enum.at(statements, 2) =~ ~r/INSERT INTO "seshat_index_run"/
    assert embeddings_spent(id) == spent

    # A hand edit to the file: the hash changed, the file alone is re-embedded.
    File.write!(
      Path.join(ctx.dir, "writing/one.md"),
      "# One\n\nFirst words, revised.\n\nShort and still a separate chunk."
    )

    assert {:ok, %{embedded: 1, chunks: 3}} = Seshat.index(id, ctx.actor)
    assert embeddings_spent(id) > spent
    spent = embeddings_spent(id)
    assert %{hash: hash} = Enum.find(Seshat.documents(id), &(&1.path == "writing/one.md"))

    assert hash ==
             :crypto.hash(:sha256, File.read!(Path.join(ctx.dir, "writing/one.md")))
             |> Base.encode16(case: :lower)

    # The model changed since the row was embedded: re-embedded on the next run, the other file too.
    Oneiroi.Scope.platform(fn -> Repo.update_all(Document, set: [embedded_with: "old/model"]) end)
    assert {:ok, %{embedded: 2}} = Seshat.index(id, ctx.actor)
    assert embeddings_spent(id) > spent
    assert Enum.all?(Seshat.documents(id), &(&1.embedded_with == "openai/text-embedding-3-small"))

    assert [%{outcome: "ok", by_kind: "witness"} | _] = Seshat.index_runs(id, 10)
  end

  # The index run reads a document's status and title from its own
  # frontmatter, words whose length nothing upstream bounds: a long
  # `status:` overflowed varchar(255) on the seshat_document row and the
  # fetched endpoint answered 500 (2026-12-12).
  test "a document whose status and title run past 255 characters is indexed with both whole",
       ctx do
    status = String.duplicate("under review by the witness; ", 12) |> String.trim()
    title = String.duplicate("A very long title ", 20) |> String.trim()
    assert String.length(status) > 300 and String.length(title) > 300

    assert {:ok, %{indexed: true}} =
             Seshat.write(
               ctx.id,
               "writing/long.md",
               "---\nstatus: #{status}\ntitle: #{title}\n---\n\n# Heading\n\nWords.",
               ctx.brain
             )

    assert %{status: ^status, title: ^title} =
             Enum.find(Seshat.documents(ctx.id), &(&1.path == "writing/long.md"))

    heading = String.duplicate("Heading ", 50) |> String.trim()

    assert {:ok, %{indexed: true}} =
             Seshat.write(ctx.id, "wiki/long.md", "# #{heading}\n\nWords.", ctx.brain)

    assert %{title: ^heading} =
             Enum.find(Seshat.documents(ctx.id), &(&1.path == "wiki/long.md"))
  end

  # Lily's library is about 549,000 tokens in about a thousand chunks;
  # one request carried them all until the import was sized.
  test "a library larger than a request is embedded in batches, each metered, its vectors in order",
       ctx do
    id = ctx.id
    since = ~U[2026-01-01 00:00:00Z]

    words = ~w(rye spelt barley oats millet)

    # On disk first and adopted at once, as an import lands a library.
    File.mkdir_p!(Path.join(ctx.dir, "writing"))

    for w <- words,
        do: File.write!(Path.join(ctx.dir, "writing/#{w}.md"), "# #{w}\n\nAll about #{w}.")

    before = calls(id, since)
    assert {:ok, %{adopted: [_, _, _, _, _], indexed: true}} = Seshat.adopt_all(id, ctx.actor)

    # Ten paragraphs at two inputs a request.
    assert calls(id, since) - before == 5

    for w <- words do
      assert {:ok, [%{path: path} | _], :exact} = Seshat.search(id, "all about #{w}", ctx.brain)
      assert path == "writing/#{w}.md"
    end
  end

  # A re-cut (kumbukumbu#229) re-embeds every file of a library on the
  # run after any write; held whole, a library's vectors took the request
  # past the instance's memory, and the next try started again from none.
  test "a re-cut writes each group of files as it is embedded, and a failure keeps what was written",
       ctx do
    id = ctx.id
    words = ~w(rye spelt barley oats millet sorghum teff emmer einkorn quinoa fonio kamut)
    File.mkdir_p!(Path.join(ctx.dir, "writing"))

    for w <- words,
        do: File.write!(Path.join(ctx.dir, "writing/#{w}.md"), "# #{w}\n\nAll about #{w}.")

    # Twenty-four paragraphs at two inputs a request: groups of eight
    # chunks, four requests each. The second group's first request fails.
    Model.embed_fail_after(4, :transport)
    assert {:ok, %{adopted: adopted, indexed: false}} = Seshat.adopt_all(id, ctx.actor)
    assert length(adopted) == 12
    assert [%{outcome: "failed", embedded: 4, chunks: 8} | _] = Seshat.index_runs(id, 10)

    indexed = id |> Seshat.documents() |> Enum.reject(&is_nil(&1.indexed_at))
    assert length(indexed) == 4
    assert Enum.all?(indexed, &(&1.chunks == 2))

    Model.clear()
    assert {:ok, %{embedded: 8, chunks: 16}} = Seshat.index(id, ctx.actor)
    assert {:ok, %{embedded: 0}} = Seshat.index(id, ctx.actor)
  end

  test "groups hold at most so many chunks, a larger file alone, an empty one with its neighbours" do
    alias Oneiroi.Seshat.Library.Index

    assert Index.groups([], 4) == []
    entries = [{:a, [1, 2]}, {:b, [3]}, {:c, []}, {:d, [4, 5, 6, 7, 8]}, {:e, [9]}]

    assert Index.groups(entries, 4) == [
             [{:a, [1, 2]}, {:b, [3]}, {:c, []}],
             [{:d, [4, 5, 6, 7, 8]}],
             [{:e, [9]}]
           ]
  end

  test "batches hold at most so many texts and so many characters, a long text alone" do
    alias Oneiroi.Seshat.Library.Index
    assert Index.batches([], 2, 10) == []
    assert Index.batches(~w(a b c d e), 2, 100) == [~w(a b), ~w(c d), ~w(e)]
    assert Index.batches(["aaaa", "bbbb", "cc"], 10, 8) == [["aaaa", "bbbb"], ["cc"]]
    long = String.duplicate("x", 20)
    assert Index.batches(["a", long, "b"], 10, 8) == [["a"], [long], ["b"]]
  end

  defp calls(id, since) do
    case Enum.find(
           Nisaba.spend(id, :witness, :purpose, since),
           &(&1.key in [:embeddings, "embeddings"])
         ) do
      nil -> 0
      row -> row.calls
    end
  end

  test "a provider that fails writes nothing but the failed run; the next run tries again", ctx do
    id = ctx.id
    assert {:ok, _} = Seshat.write(id, "writing/one.md", "# One\n\nWords.", ctx.brain)
    File.write!(Path.join(ctx.dir, "writing/one.md"), "# One\n\nOther words.")
    Model.embed_fail(:transport)

    assert {:error, %Seshat.Error{kind: :seshat_index_failed}} = Seshat.index(id, ctx.actor)
    assert [%{outcome: "failed", reason: reason} | _] = Seshat.index_runs(id, 10)
    assert reason =~ "provider"
    assert %{title: "One", chunks: 2} = hd(Seshat.documents(id))

    # The failed run wrote nothing: the index still answers from the old text.
    Model.clear()

    assert {:ok, [%{text: "Words."}, %{text: "# One"}], :exact} =
             Seshat.search(id, "words", ctx.brain)

    assert {:ok, %{embedded: 1}} = Seshat.index(id, ctx.actor)

    assert {:ok, [%{text: "Other words."}, %{text: "# One"}], :exact} =
             Seshat.search(id, "words", ctx.brain)
  end

  test "search ranks the nearest chunk first, an empty library calls no model, and nothing bleeds between residents",
       ctx do
    id = ctx.id
    spent = embeddings_spent(id)
    assert {:ok, [], :exact} = Seshat.search(id, "anything", ctx.brain)
    assert embeddings_spent(id) == spent

    assert {:ok, _} =
             Seshat.write(
               id,
               "writing/garden.md",
               "# Garden\n\nRoses by the gate and beans in rows.",
               ctx.brain
             )

    assert {:ok, _} =
             Seshat.write(
               id,
               "wiki/sea.md",
               "# Sea\n\nSalt water, gulls and a long grey tide.",
               ctx.brain
             )

    assert {:ok, [first | rest], :exact} = Seshat.search(id, "roses beans gate", ctx.brain)

    assert first.path == "writing/garden.md" and first.kind == "writing" and
             first.title == "Garden"

    assert Enum.count(rest, &(&1.path == "wiki/sea.md")) == 2
    assert first.distance < hd(rest).distance

    other_witness = Fixtures.account!()
    other = Fixtures.resident!(other_witness)
    other_actor = Actor.new(:witness, other_witness.id)
    :ok = Oneiroi.Gaia.store_key(other_witness.id, "sk-or-test", other_actor)
    {:ok, other_dir} = Oneiroi.SimaQian.repository_dir(other.id)
    on_exit(fn -> File.rm_rf!(other_dir) end)

    assert {:ok, _} =
             Seshat.write(
               other.id,
               "writing/theirs.md",
               "# Theirs\n\nRoses too, but theirs.",
               other_actor
             )

    assert {:ok, hits, :exact} = Seshat.search(other.id, "roses", other_actor)
    assert Enum.map(hits, & &1.path) == List.duplicate("writing/theirs.md", 2)
    assert Enum.map(Seshat.documents(id), & &1.path) == ["wiki/sea.md", "writing/garden.md"]
    assert Seshat.unadopted(other.id) == []
  end

  test "the nightly job runs every active resident's index under the platform scope", ctx do
    id = ctx.id
    assert {:ok, _} = Seshat.write(id, "writing/one.md", "# One\n\nWords.", ctx.brain)
    File.write!(Path.join(ctx.dir, "writing/one.md"), "# One\n\nChanged by hand.")
    # The sandbox's leaked scope, pinned elsewhere first (CLAUDE.md).
    other = Fixtures.resident!(Fixtures.account!())
    Oneiroi.Scope.resident(other.id, fn -> :ok end)
    :ok = Oneiroi.Scope.put(:platform)
    assert :ok = IndexWorker.run(%{})
    assert [%{outcome: "ok", by_kind: "job", embedded: 1} | _] = Seshat.index_runs(id, 10)
  end
end
