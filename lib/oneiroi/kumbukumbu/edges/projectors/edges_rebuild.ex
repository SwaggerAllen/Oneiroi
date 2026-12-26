defmodule Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRebuild do
  @moduledoc """
  The edges folded again from the log's first event (kumbukumbu#129):
  the deliberate rebuild that clears the edges the bookmark bleed wrote
  before kumbukumbu#126 fixed the fold. Since kumbukumbu#160 it folds
  the citations alone, as the live projection does. The same fold as
  `kumbukumbu_edges_2` (`Oneiroi.Kumbukumbu.Edges.Projectors.EdgeFold`), into
  generation 3's tables, which nothing reads until the operator sets
  `KUMBUKUMBU_EDGES_REBUILD=swapped`.

  Started only when `KUMBUKUMBU_EDGES_REBUILD` is `on` or `swapped`
  (`Oneiroi.Kumbukumbu.children/0`); `off`, the default, starts no
  subscription at all, so merging and deploying it does nothing.

  Eventual and from the origin, the deliberate rebuild conventions §16
  allows: it holds no dispatch while it replays. It is paced so the
  replay does not flood the database: the store is read 100 events at a
  time, its position written every 100 events or 5 s, and each event it
  folds is followed by `KUMBUKUMBU_EDGES_REBUILD_PACE_MS`. It tells no
  client of what it folds: its rows are read by no page until the swap,
  and a notice for every old event would have every open page refetch.
  """
  use Oneiroi.Projection,
    name: "kumbukumbu_edges_3",
    consistency: :eventual,
    start_from: :origin,
    notices: false,
    pace: {:"Elixir.Oneiroi.Kumbukumbu.RetrievalStore", :edge_tables_pace_ms},
    subscription_opts: [max_size: 100, checkpoint_threshold: 100, checkpoint_after: 5_000]

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgeFold
  alias Oneiroi.Kumbukumbu.Events.Memory, as: MemoryEvents
  alias Oneiroi.Kumbukumbu.RetrievalStore

  fold(%MemoryEvents.CitationsRecorded{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.citations(repo, e, RetrievalStore.edge_tables_of(3))}
    end)
  end)

  fold(%MemoryEvents.BookmarkAdded{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.bookmark(repo, e, RetrievalStore.edge_tables_of(3))}
    end)
  end)

  fold(%MemoryEvents.BookmarkCitationsChanged{} = e, _metadata, fn multi ->
    Multi.run(multi, :citations, fn repo, _changes ->
      {:ok, EdgeFold.bookmark(repo, e, RetrievalStore.edge_tables_of(3))}
    end)
  end)
end
