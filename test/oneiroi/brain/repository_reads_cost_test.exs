defmodule Oneiroi.Brain.RepositoryReadsCostTest do
  # The turn's repository reads (apsu#79): her registered documents'
  # words are read together by blob sha from one tree read, so the cost
  # does not grow with how many documents she has, and the noun book's
  # parse is held under its blob's sha.
  use Oneiroi.DataCase, async: true

  import Oneiroi.StatementBudget

  alias Oneiroi.{Actor, ContentCache, Fixtures, Kumbukumbu, Seshat}
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    r = Fixtures.resident!(witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    actor = Actor.new(:resident, r.id, "fake/model")
    user = Actor.new(:witness, witness.id)
    {:ok, _key} = Kumbukumbu.main_session(r.id, witness.id, user)
    %{id: r.id, slug: r.slug, actor: actor}
  end

  defp documents(c, range) do
    for n <- range do
      path = "wiki/page-#{n}.md"
      {:ok, _} = Seshat.write(c.id, path, "garden page #{n}", c.actor)
      {:ok, _} = Seshat.classify(c.id, path, nil, nil, "common", c.actor)
    end
  end

  defp reads(c),
    do: count_statements(fn -> Recall.repository_reads(%{resident_id: c.id}, c.slug) end)

  test "the documents' words cost the same at N documents and at 2N", c do
    documents(c, 1..3)
    reads(c)
    {small, n_small} = reads(c)
    documents(c, 4..6)
    reads(c)
    {large, n_large} = reads(c)

    assert length(small.documents) == 3
    assert length(large.documents) == 6

    assert Enum.sort(Enum.map(large.documents, & &1.words)) ==
             Enum.map(1..6, &"garden page #{&1}")

    assert n_small == n_large
  end

  test "the noun book's parse is held under her and its blob's sha", c do
    history = ~s([{"id": "observation/1", "op": "first", "noun": "person/ana"}])

    {:ok, _} =
      Repos.write(
        {:resident, c.id},
        [{:create, "nouns/history.json", history}],
        "Noun history",
        Repos.author(c.actor)
      )

    {:ok, %{"nouns/history.json" => sha} = files} = Seshat.repository_files(c.id)
    book = NounBook.load_at(c.id, {:ok, files})
    assert book == NounBook.load(c.id)
    assert {[%{"noun" => "person/ana"}], ^sha} = book
    assert ContentCache.get(:noun_book, c.id, sha) == elem(book, 0)
    assert ContentCache.get(:noun_book, "someone-else", sha) == nil
  end
end
