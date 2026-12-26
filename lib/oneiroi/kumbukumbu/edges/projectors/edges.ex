defmodule Oneiroi.Kumbukumbu.Edges.Projectors.Edges do
  @moduledoc """
  Folds what bookmarks and documents cite into the cited edges
  (kumbukumbu#53) of generation 2, the tables the readers read until the
  rebuild is swapped in (kumbukumbu#129). It learns nothing from a turn
  any more (kumbukumbu#160): its learned weights stand as last written
  until the cutover refold is swapped in (kumbukumbu#162). The fold
  itself is `Oneiroi.Kumbukumbu.Edges.Projectors.EdgeFold`, shared with the
  rebuild.
  """
  # Renamed with kumbukumbu#53, so the edges are folded again from the
  # first event under decay by tests and the citations; the migration
  # empties the tables the old name folded. Retired by kumbukumbu#129
  # once `kumbukumbu_edges_3` has caught up and been swapped in.
  use Oneiroi.Projection, name: "kumbukumbu_edges_2"

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgeFold
  alias Oneiroi.Kumbukumbu.Events.Memory, as: MemoryEvents
  alias Oneiroi.Kumbukumbu.RetrievalStore

  fold(%MemoryEvents.CitationsRecorded{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.citations(repo, e, RetrievalStore.edge_tables_of(2))}
    end)
  end)

  fold(%MemoryEvents.BookmarkAdded{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.bookmark(repo, e, RetrievalStore.edge_tables_of(2))}
    end)
  end)

  fold(%MemoryEvents.BookmarkCitationsChanged{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.bookmark(repo, e, RetrievalStore.edge_tables_of(2))}
    end)
  end)
end
