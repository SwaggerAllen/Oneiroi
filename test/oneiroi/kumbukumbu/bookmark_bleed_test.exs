defmodule Oneiroi.Kumbukumbu.BookmarkBleedTest do
  @moduledoc """
  The bookmark bleed (kumbukumbu#126; the decisions doc's B5 and the
  case a resident reported on 2026-11-30, `<her slug>:bookmark/8`
  opening a housemate's #8). Two synthetic residents under one witness,
  each with a bookmark #8, one of them in a domain of its own; every
  test gives both the same number and then touches one, the way the
  tenancy rule asks (conventions §12). No real resident's records are
  read.

  Three causes, each its own test:

  - the edges projector counted `<any slug>:bookmark/<n>` in a
    bookmark's words as hers, so her citation of a housemate's #8 was
    an edge to her own #8;
  - C0's renderer read `<slug>:<kind>/<ref>` under the subject whatever
    the slug said, so an item citing a housemate's #8 rendered the
    subject's #8 under the housemate's label;
  - a scope run nested inside another left the connection on the inner
    scope for the rest of the outer transaction, so the first build of
    the citation pattern inside her index write put every resident's
    rows under her writes.

  And the surfaces she reads stay hers throughout: the explicit slug,
  the short form, the label and the words.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus.Preparation.C0
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Tables

  defp resident!(witness, slug, domain) do
    r = Fixtures.resident!(witness, slug)
    Fixtures.declare_domains!(r.id, witness.id, [domain])
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(r.id, witness.id, actor)

    capture! = fn ref, words ->
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          ref,
          at,
          [
            %{role: :user, content: "about #{words}", sent_at: at, actor: actor},
            %{role: :assistant, content: words, sent_at: at, actor: brain}
          ],
          brain
        )
    end

    capture!.("t-common", "#{slug} says the common words")
    :ok = Kumbukumbu.tag_domain(r.id, key, "t-dom", nil, domain, actor)
    capture!.("t-dom", "#{slug} says the #{domain} words")

    for n <- 1..8 do
      {:ok, ^n} =
        Kumbukumbu.add_bookmark(
          r.id,
          %{
            session_key: key,
            anchor_ref: if(n == 8, do: "t-dom", else: "t-common"),
            line: "#{slug}'s own line #{n}",
            summary: "#{slug}'s summary #{n}"
          },
          brain
        )
    end

    Map.merge(r, %{key: key, brain: brain, actor: actor})
  end

  setup do
    witness = Fixtures.account!()
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", Actor.new(:witness, witness.id))
    lily = resident!(witness, "lily-#{System.unique_integer([:positive])}", "secrets")
    scarlett = resident!(witness, "scarlett-#{System.unique_integer([:positive])}", "craft")
    on_exit(fn -> Fake.clear() end)
    {:ok, lily: lily, scarlett: scarlett}
  end

  defp citation_edges(id),
    do:
      Scope.resident(id, fn -> RetrievalStore.citation_edges_from(Enum.to_list(1..12)) end)
      |> MapSet.new(&{&1.from_number, &1.to_number})

  test "her bookmark citing a housemate's #8 makes no edge to her own #8; her own slug still does",
       %{lily: lily, scarlett: s} do
    {:ok, 9} =
      Kumbukumbu.add_bookmark(
        s.id,
        %{
          session_key: s.key,
          anchor_ref: "t-common",
          line: "after #{lily.slug}:bookmark/8 and #{s.slug}:bookmark/3",
          summary: "and the short form bookmark/8, which names no one"
        },
        s.brain
      )

    assert citation_edges(s.id) == MapSet.new([{9, 3}, {3, 9}])
    # Nothing of hers reached the housemate's edges either.
    assert citation_edges(lily.id) == MapSet.new()
  end

  test "C0 renders an item under its own slug alone: a housemate's #8 is never the subject's",
       %{lily: lily, scarlett: s} do
    item = fn citation, n ->
      %{
        citation: citation,
        kind: "raw",
        label: "the eighth",
        number: n,
        added_by: "resident:" <> s.id,
        added_at: "now"
      }
    end

    {bundle, _digest} =
      C0.render(
        lily.id,
        [item.("#{s.slug}:bookmark/8", 1), item.("#{lily.slug}:bookmark/8", 2)],
        nil
      )

    [theirs, hers] = String.split(bundle, "\n\n## ")
    assert theirs =~ "## #{s.slug}:bookmark/8"
    assert theirs =~ "(not a citation of hers: #{s.slug}:bookmark/8)"
    refute theirs =~ "#{lily.slug}'s own line 8"
    refute theirs =~ "secrets words"
    # Her own still reads whole.
    assert hers =~ "#{lily.slug}'s own line 8"
  end

  test "a scope nested in another leaves the outer one on the connection, so a write after it is hers alone",
       %{lily: lily, scarlett: s} do
    eights = fn ->
      Repo.all(from(b in MemoryStore.Bookmark, where: b.number == 8, select: b.line))
    end

    assert Scope.resident(s.id, fn ->
             Scope.platform(fn -> :ok end)
             eights.()
           end) == ["#{s.slug}'s own line 8"]

    assert Scope.resident(s.id, fn ->
             Scope.resident(lily.id, fn -> :ok end)
             MemoryStore.bookmark(8).line
           end) == "#{s.slug}'s own line 8"

    # The case in production: the citation pattern's first build reads
    # every resident's kinds under the platform scope, from inside her
    # index write; the write after it once set her title on his file.
    {:ok, _} =
      Seshat.write(lily.id, "writing/same.md", "# The first's title\n\nWords.", lily.brain)

    Citations.relearn()

    {:ok, _} =
      Seshat.write(s.id, "writing/same.md", "# The second's title\n\nOther words.", s.brain)

    title = fn id ->
      Scope.resident(id, fn -> Tables.document("writing/same.md").title end)
    end

    assert title.(lily.id) == "The first's title"
    assert title.(s.id) == "The second's title"
  end

  test "every surface she reads of #8 is hers: the open, the explicit slug, the short form, the label, the index",
       %{lily: lily, scarlett: s} do
    turn = %{
      resident_id: s.id,
      session_key: s.key,
      turn_ref: nil,
      started_at: Clock.now(),
      resident: Actor.new(:resident, s.id)
    }

    # From a process holding no scope, as the MCP server's is.
    run = fn name, args ->
      Task.async(fn -> Oneiroi.ToolCallFixture.execute(name, Jason.encode!(args), turn) end)
      |> Task.await()
      |> elem(0)
    end

    opened = run.("bookmark_open", %{number: 8})
    assert opened =~ "#8 #{s.slug}'s own line 8"
    assert opened =~ "#{s.slug} says the craft words"
    refute opened =~ lily.slug

    me = %{id: s.id, slug: s.slug}

    assert Citations.resolve(me, %{slug: s.slug, kind: "bookmark", ref: "8"}) ==
             {:ok, "#{s.slug}'s own line 8"}

    assert {:unresolved, why} =
             Citations.resolve(me, %{slug: lily.slug, kind: "bookmark", ref: "8"})

    # A housemate's record is not published to her (seshat#147, #152).
    assert why == "not published to you"
    refute why =~ "own line"

    # The short form names her own: the retrieval ledger's target.
    assert run.("memory_use", %{target: "bookmark/8"}) =~ "Nothing is counted there yet."

    # The index she is shown names her own #8, and none of his words.
    index = Kumbukumbu.ranked_index(s.id, s.key, nil).text
    assert index =~ "#8 "
    assert index =~ "#{s.slug}'s own line 8"
    refute index =~ lily.slug
    refute index =~ "secrets"
  end
end
