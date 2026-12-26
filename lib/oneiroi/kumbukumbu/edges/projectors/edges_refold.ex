defmodule Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRefold do
  @moduledoc """
  The cutover refold (kumbukumbu#162): every learned connection folded
  again from the log's first event under learning from use
  (kumbukumbu#160), by `Oneiroi.Kumbukumbu.Edges.Projectors.EdgeLearn`, into
  generation 4's tables, with each turn's learning record (kumbukumbu
  #161). The stored weights of generations 2 and 3 are set aside, never
  read by it; the citations are kept whole where they are and never
  folded here. Nothing reads its weights until the operator sets
  `KUMBUKUMBU_EDGES_REFOLD=swapped`; once swapped it is the live learner.

  Started only when `KUMBUKUMBU_EDGES_REFOLD` is `on` or `swapped`
  (`Oneiroi.Kumbukumbu.children/0`); `off`, the default, starts no
  subscription at all, so merging and deploying it does nothing.

  Eventual and from the origin, the deliberate rebuild conventions §16
  allows, run as kumbukumbu#129 runs one: it holds no dispatch while it
  replays, reads the store 100 events at a time, writes its position
  every 100 events or 5 s, pauses `KUMBUKUMBU_EDGES_REBUILD_PACE_MS`
  after each event it folds, and tells no client of what it folds.
  """
  use Oneiroi.Projection,
    name: "kumbukumbu_edges_4",
    consistency: :eventual,
    start_from: :origin,
    notices: false,
    pace: {:"Elixir.Oneiroi.Kumbukumbu.RetrievalStore", :edge_tables_pace_ms},
    subscription_opts: [max_size: 100, checkpoint_threshold: 100, checkpoint_after: 5_000]

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgeLearn
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.RetrievalStore

  fold(%Events.RetrievalRecorded{} = e, _metadata, fn multi ->
    Multi.run(multi, :learn, fn repo, _changes ->
      {:ok, EdgeLearn.retrieval(repo, e, RetrievalStore.edge_tables_of(4))}
    end)
  end)
end
