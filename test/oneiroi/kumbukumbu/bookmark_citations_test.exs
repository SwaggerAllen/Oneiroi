defmodule Oneiroi.Kumbukumbu.BookmarkCitationsTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks.Bookmarks
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Scope

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    witness = Actor.new(:witness, witness.id)
    author = Actor.new(:resident, resident.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, witness)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        resident.id,
        key,
        "anchor",
        at,
        [%{role: :user, content: "A moment", sent_at: at, actor: witness}],
        author
      )

    {:ok, id: resident.id, key: key, slug: resident.slug, author: author, witness: witness}
  end

  test "revoking the last citation removes only its contribution and restoration adds it back",
       ctx do
    configure(%{{:apsu, :server_name} => "home.example"})
    target = add(ctx, "Target")
    citation = "#{ctx.slug}:bookmark/#{target}"
    source = add(ctx, "Read #{citation}", "Again #{citation}")

    assert {:ok, row, _span} = Kumbukumbu.bookmark(ctx.id, source)
    assert row.line == "Read #{citation}"

    assert [
             %{"ordinal" => 1, "target" => ^target, "bound" => true},
             %{"ordinal" => 2, "target" => ^target, "bound" => true}
           ] = row.authored_citations

    opened =
      Bookmarks.call("bookmark_open", %{"number" => source}, %{
        resident_id: ctx.id,
        session_key: ctx.key,
        resident: ctx.author
      })
      |> Delivery.text()

    assert opened =~ "Citation 1: #{citation}"
    assert opened =~ "Citation 2: #{citation}"
    before = edges(ctx, source)
    assert [%{to_number: ^target, w: w}] = before
    assert w > 0

    assert {:error, %{kind: :kumbukumbu_citation_control_refused}} =
             Kumbukumbu.change_bookmark_citation(
               ctx.id,
               source,
               1,
               true,
               "Wrong memory",
               ctx.witness
             )

    assert :ok =
             Kumbukumbu.change_bookmark_citation(
               ctx.id,
               source,
               1,
               true,
               "Wrong memory",
               ctx.author
             )

    assert edges(ctx, source) == before
    assert splat_refs(ctx, ctx.key, source) == [target]
    assert {:ok, after_revoke, _span} = Kumbukumbu.bookmark(ctx.id, source)
    assert after_revoke.line == row.line

    assert [
             %{"revoked" => true, "revoked_at" => date, "revocation_note" => "Wrong memory"},
             %{"revoked" => false}
           ] = after_revoke.authored_citations

    assert {:ok, _, _} = DateTime.from_iso8601(date)

    canonical = "#{ctx.slug}@home.example:bookmark/#{target}"

    assert :ok =
             Kumbukumbu.change_bookmark_citation(
               ctx.id,
               source,
               canonical,
               true,
               "Both",
               ctx.author
             )

    assert edges(ctx, source) == []
    # Example 21 (kumbukumbu/retrieval#16): a revoked citation is not followed.
    assert splat_refs(ctx, ctx.key, source) == []

    assert :ok =
             Kumbukumbu.change_bookmark_citation(ctx.id, source, citation, false, nil, ctx.author)

    assert edges(ctx, source) == before
    assert splat_refs(ctx, ctx.key, source) == [target]
    assert {:ok, restored, _span} = Kumbukumbu.bookmark(ctx.id, source)

    assert [
             %{"revoked" => false, "revoked_at" => nil},
             %{"revoked" => false, "revoked_at" => nil}
           ] = restored.authored_citations
  end

  test "an accepted citation to an absent target cannot become bound after the target is made",
       ctx do
    citation = "#{ctx.slug}:bookmark/2"
    source = add(ctx, "See #{citation}")
    assert add(ctx, "Later target") == 2

    assert {:ok, source, _span} = Kumbukumbu.bookmark(ctx.id, source)

    assert [%{"citation" => ^citation, "target" => 2, "bound" => false}] =
             source.authored_citations
  end

  test "a target outside the writer's door keeps its score until revoked and never becomes a route",
       ctx do
    {:ok, private_key} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.author,
        private: true
      )

    at = Clock.now()

    assert :ok =
             Kumbukumbu.capture(
               ctx.id,
               private_key,
               "private-anchor",
               at,
               [%{role: :assistant, content: "Private", sent_at: at, actor: ctx.author}],
               ctx.author
             )

    assert {:ok, target} =
             Kumbukumbu.add_bookmark(
               ctx.id,
               %{session_key: private_key, anchor_ref: "private-anchor", line: "Private target"},
               ctx.author
             )

    citation = "#{ctx.slug}:bookmark/#{target}"
    source = add(ctx, "See #{citation}")

    assert {:ok, %{authored_citations: [%{"bound" => false}]}, _} =
             Kumbukumbu.bookmark(ctx.id, source)

    assert [%{to_number: ^target, w: weight}] = original = edges(ctx, source)
    assert weight > 0

    assert :ok =
             Kumbukumbu.change_bookmark_citation(ctx.id, source, 1, true, "Quiet it", ctx.author)

    assert [] == edges(ctx, source)

    assert :ok =
             Kumbukumbu.change_bookmark_citation(ctx.id, source, citation, false, nil, ctx.author)

    assert original == edges(ctx, source)

    assert splat_refs(ctx, private_key, source) == []
  end

  # What default context's splat out of `source` alone places
  # (kumbukumbu/retrieval#11, kumbukumbu/edges#2).
  defp splat_refs(ctx, key, source) do
    slug = Traversal.slug(ctx.id)
    anchor = %{citation: "#{slug}:bookmark/#{source}", why: "similar", similarity: 0.5}

    for %{citation: c} <- Kumbukumbu.memory_splat(ctx.id, key, [anchor]).placed do
      c |> String.split("/") |> List.last() |> String.to_integer()
    end
  end

  test "a source contributes no citation score to itself", ctx do
    source = add(ctx, "See #{ctx.slug}:bookmark/1")
    assert source == 1
    assert edges(ctx, source) == []
  end

  test "an occurrence that names another server cannot bind a local bookmark number", ctx do
    target = add(ctx, "The local bookmark")
    citation = "#{ctx.slug}@other.example:bookmark/#{target}"
    source = add(ctx, "See #{citation}")

    assert {:ok, row, _span} = Kumbukumbu.bookmark(ctx.id, source)

    assert [%{"citation" => ^citation, "target" => nil, "bound" => false}] =
             row.authored_citations

    assert edges(ctx, source) == []
  end

  test "a citation of another record she could open binds, and the control acts on it by any spelling of it",
       ctx do
    configure(%{{:apsu, :server_name} => "home.example"})

    Scope.resident(ctx.id, fn ->
      Oneiroi.Repo.insert!(%Oneiroi.Seshat.Store.JournalEntry{
        resident_id: ctx.id,
        day: "2026-12-01",
        number: 1,
        kind: "note",
        text: "a plan",
        at: Clock.now(),
        labels: []
      })
    end)

    citation = "#{ctx.slug}:journal/2026-12-01/1"
    canonical = "#{ctx.slug}@home.example:journal/2026-12-01/1"
    source = add(ctx, "See #{citation}", "Again #{canonical}")

    assert {:ok, row, _span} = Kumbukumbu.bookmark(ctx.id, source)

    assert [
             %{"record" => "journal/2026-12-01/1", "target" => nil, "bound" => true},
             %{"record" => "journal/2026-12-01/1", "bound" => true}
           ] = row.authored_citations

    # No bookmark score: a citation of another kind adds no bookmark edge.
    assert edges(ctx, source) == []

    assert :ok =
             Kumbukumbu.change_bookmark_citation(
               ctx.id,
               source,
               canonical,
               true,
               "Off",
               ctx.author
             )

    assert {:ok, %{authored_citations: [%{"revoked" => true}, %{"revoked" => true}]}, _} =
             Kumbukumbu.bookmark(ctx.id, source)

    assert :ok =
             Kumbukumbu.change_bookmark_citation(ctx.id, source, citation, false, nil, ctx.author)

    assert {:ok, %{authored_citations: [%{"revoked" => false}, %{"revoked" => false}]}, _} =
             Kumbukumbu.bookmark(ctx.id, source)
  end

  defp add(ctx, line, summary \\ "") do
    {:ok, number} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: "anchor", line: line, summary: summary},
        ctx.author
      )

    number
  end

  defp edges(ctx, source),
    do: Scope.resident(ctx.id, fn -> RetrievalStore.citation_edges_from([source]) end)
end
