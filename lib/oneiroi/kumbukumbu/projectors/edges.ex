defmodule Oneiroi.Kumbukumbu.Projectors.Edges do
  @moduledoc """
  Folds what retrieval did, and what bookmarks and documents cite, into
  the learned and cited edges (kumbukumbu#46, #53) of generation 2, the
  tables the readers read until the rebuild is swapped in
  (kumbukumbu#129). The fold itself is
  `Oneiroi.Kumbukumbu.Projectors.EdgeFold`, shared with the rebuild.
  """
  # Renamed with kumbukumbu#53, so the edges are folded again from the
  # first event under decay by tests and the citations; the migration
  # empties the tables the old name folded. Retired by kumbukumbu#129
  # once `kumbukumbu_edges_3` has caught up and been swapped in.
  use Oneiroi.Projection, name: "kumbukumbu_edges_2"

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.EdgeTables
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.Events.Memory, as: MemoryEvents
  alias Oneiroi.Kumbukumbu.Projectors.EdgeFold

  fold(%Events.RetrievalRecorded{} = e, _metadata, fn multi ->
    Multi.run(multi, :edges, fn repo, _changes ->
      {:ok, EdgeFold.retrieval(repo, e, EdgeTables.of(2))}
    end)
  end)

  fold(%MemoryEvents.CitationsRecorded{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.citations(repo, e, EdgeTables.of(2))}
    end)
  end)

  fold(%MemoryEvents.BookmarkAdded{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.bookmark(repo, e, EdgeTables.of(2))}
    end)
  end)
end
