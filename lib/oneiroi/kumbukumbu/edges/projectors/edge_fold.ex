defmodule Oneiroi.Kumbukumbu.Edges.Projectors.EdgeFold do
  @moduledoc """
  The citations' fold (kumbukumbu#53, #126), written once and run by
  both projections that fold it (kumbukumbu#129): `kumbukumbu_edges_2`
  into generation 2's tables and the rebuild, `kumbukumbu_edges_3`, into
  generation 3's (`Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables`). The same events give
  the same rows in either set; only the tables differ.

  Neither learns any more (kumbukumbu#160): the learned connections are
  learned from use by `Oneiroi.Kumbukumbu.Edges.Projectors.EdgeLearn`, into
  the cutover refold's generation (kumbukumbu#162), and the learned
  weights these generations hold stand as they were last written until
  the refold is swapped in. Neither reads a correction register.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Edges.BookmarkCitations
  alias Oneiroi.Kumbukumbu.Edges.Weights
  alias Oneiroi.Kumbukumbu.RetrievalStore.CitationEdge
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Ref

  # A document's citations (kumbukumbu#53): what it contributed before is
  # removed whole and what it cites now is added, so an edit that drops
  # a citation unwinds exactly its part and nothing learned is touched.
  @doc "A document's citations recorded: its contributions replaced whole."
  @spec citations(Ecto.Repo.t(), struct(), EdgeTables.t()) :: :ok
  def citations(repo, e, tables),
    do: cite(repo, tables, e.id, e.source, Weights.co_cited(e.numbers, citation_b()))

  # A bookmark citing others in its own words: `B` each way, her own
  # alone (kumbukumbu#126).
  @doc "A bookmark added: its citations of her own bookmarks, `B` each way."
  @spec bookmark(Ecto.Repo.t(), struct(), EdgeTables.t()) :: :ok
  def bookmark(repo, %{authored_citations: occurrences} = e, tables) when is_list(occurrences),
    do: cite_bookmark(repo, e, tables, BookmarkCitations.scored(occurrences))

  def bookmark(repo, e, tables),
    do: cite_bookmark(repo, e, tables, cited_bookmarks("#{e.line} #{e.summary}", e.id))

  defp cite_bookmark(repo, e, tables, cited) do
    cite(
      repo,
      tables,
      e.id,
      Ref.target("bookmark", e.number),
      Weights.cited_by_bookmark(e.number, cited, citation_b())
    )
  end

  defp cite(repo, tables, resident_id, source, changes) do
    repo.delete_all(
      from(c in {tables.citation, CitationEdge},
        where: c.resident_id == ^resident_id and c.source == ^source
      )
    )

    rows =
      for {from, to, w} <- changes,
          do: %{resident_id: resident_id, source: source, from_number: from, to_number: to, w: w}

    if rows != [], do: repo.insert_all({tables.citation, CitationEdge}, rows)
    :ok
  end

  # `<slug>:bookmark/<n>` in a bookmark's own words, under her own slug
  # (kumbukumbu#126). The slug was not checked here once, so her citation
  # of a housemate's bookmark #8 made an edge to her own #8, and lifted
  # it into her index as a door. Her slug is read from the resident's
  # record, which never changes it; a resident with none cites nothing.
  defp cited_bookmarks(text, resident_id) do
    case Ref.bookmark_numbers(text) do
      [] -> []
      cited -> own(cited, AgathosDaimon.fetch(resident_id))
    end
  end

  defp own(cited, {:ok, %{slug: slug}}), do: for({^slug, n} <- cited, do: n)
  defp own(_cited, _gone), do: []

  defp citation_b, do: Config.fetch!(:kumbukumbu, :edge_citation_permille) / 1000
end
