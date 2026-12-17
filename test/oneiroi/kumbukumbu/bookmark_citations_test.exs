defmodule Oneiroi.Kumbukumbu.BookmarkCitationsTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Store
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
    target = add(ctx, "Target")
    citation = "#{ctx.slug}:bookmark/#{target}"
    source = add(ctx, "Read #{citation}", "Again #{citation}")

    assert {:ok, row, _span} = Kumbukumbu.bookmark(ctx.id, source)
    assert row.line == "Read #{citation}"
    assert [%{"ordinal" => 1, "target" => ^target, "bound" => true}] = row.authored_citations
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

    assert edges(ctx, source) == []
    assert {:ok, after_revoke, _span} = Kumbukumbu.bookmark(ctx.id, source)
    assert after_revoke.line == row.line

    assert [%{"revoked" => true, "revoked_at" => date, "revocation_note" => "Wrong memory"}] =
             after_revoke.authored_citations

    assert {:ok, _, _} = DateTime.from_iso8601(date)

    assert :ok =
             Kumbukumbu.change_bookmark_citation(ctx.id, source, citation, false, nil, ctx.author)

    assert edges(ctx, source) == before
    assert {:ok, restored, _span} = Kumbukumbu.bookmark(ctx.id, source)
    assert [%{"revoked" => false, "revoked_at" => nil}] = restored.authored_citations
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
    do: Scope.resident(ctx.id, fn -> Store.citation_edges_from([source]) end)
end
