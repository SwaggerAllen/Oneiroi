defmodule Oneiroi.Kumbukumbu.Edges do
  @moduledoc """
  Learned retrieval edges (kumbukumbu#46, #160), the arithmetic alone,
  pure: what a turn's use teaches, and how citations add.

  An edge `from → to` reads "when `from` is in play, `to` is worth
  bringing". Its weight is a deviation from neutral (0), softly bounded
  in [-1, 1] so no clique or hub runs away. The stored weight is the
  weight (kumbukumbu#160): nothing decays on read, because days passed
  or because its source was a seed.

  Learning is from use alone (kumbukumbu#160): co-use (D) raises the
  learned connection of each ordered pair of records used in one turn,
  walked or not, creating it if none exists. Nothing is learned from
  being returned together, and no correction is exempt from anything.
  `Oneiroi.Kumbukumbu.Edges.Learning` plans the tick, bonus and charge from the
  recorded per-hop paths (kumbukumbu#159) and plans the connections for
  citable turns (kumbukumbu#158). `Oneiroi.Kumbukumbu.Edges.Projectors.EdgeLearn`
  applies the plan (kumbukumbu#160).

  Citations add apart from all this (kumbukumbu#53, position #64): a
  bookmark citing another gives `B` both ways; a document citing `N`
  bookmarks gives `B/(N-1)` to each ordered pair, so a survey is not N
  strong statements. A citation's contribution never changes with
  learning and is removed exactly when the citation goes; the edge read
  at ranking is the learned weight plus the citations', bounded in
  [-1, 1].
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu.Audience,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.Store
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :edges, dynamic: [:children]

  alias Oneiroi.Kumbukumbu.Edges.BookmarkCitations
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Edges.Weights
  alias Oneiroi.Kumbukumbu.Store

  @type change :: Weights.change()

  defexport(below_floor?(arg1, arg2), span: false, do: Weights.below_floor?(arg1, arg2))

  defexport(bookmark_citations_authored(arg1, arg2, arg3),
    do: BookmarkCitations.authored(arg1, arg2, arg3)
  )

  defexport(bookmark_citations_change(arg1, arg2, arg3, arg4, arg5),
    span: false,
    do: BookmarkCitations.change(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(bookmark_citations_normalize(arg1),
    span: false,
    do: BookmarkCitations.normalize(arg1)
  )

  defexport(bookmark_citations_selectable?(arg1, arg2),
    span: false,
    do: BookmarkCitations.selectable?(arg1, arg2)
  )

  defexport(bookmark_citations_selector(arg1, arg2),
    span: false,
    do: BookmarkCitations.selector(arg1, arg2)
  )

  defexport(bump(arg1, arg2), span: false, do: Weights.bump(arg1, arg2))

  defexport(cited_by_bookmark(arg1, arg2, arg3),
    span: false,
    do: Weights.cited_by_bookmark(arg1, arg2, arg3)
  )

  defexport(co_cited(arg1, arg2), span: false, do: Weights.co_cited(arg1, arg2))
  defexport(combined(arg1, arg2), span: false, do: Weights.combined(arg1, arg2))
  defexport(learning_run(arg1, arg2, arg3), span: false, do: Learning.run(arg1, arg2, arg3))
  defexport(learning_steps(arg1), span: false, do: Learning.steps(arg1))

  # A system registry (apsu#93): its projector, and the rebuild
  # (kumbukumbu#129) and cutover refold (kumbukumbu#162) only while the
  # operator has started them: off, no process and no subscription row
  # exist, gathered by `Oneiroi.Kumbukumbu`.
  @doc false
  def children do
    [Oneiroi.Kumbukumbu.Edges.Projectors.Edges] ++
      if(Store.edge_tables_rebuilding?(),
        do: [Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRebuild],
        else: []
      ) ++
      if(Store.edge_tables_refolding?(),
        do: [Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRefold],
        else: []
      )
  end
end
