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
      Oneiroi.Kumbukumbu.Domains,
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

  defexport(bump(arg1, arg2), test: true, do: Weights.bump(arg1, arg2))

  defexport(cited_by_bookmark(arg1, arg2, arg3),
    test: true,
    do: Weights.cited_by_bookmark(arg1, arg2, arg3)
  )

  defexport(co_cited(arg1, arg2), test: true, do: Weights.co_cited(arg1, arg2))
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

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:edge_lambda_percent, "KUMBUKUMBU_EDGE_LAMBDA_PERCENT",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "λ in hundredths: how far the learned edges from the seed move a candidate's score beside its similarity; a guess"},
      # The numbers learning from use reads (kumbukumbu#160), in
      # thousandths: the witness's starting values, the ones the acceptance
      # examples are written in; settings, so retuning is a config change.
      {:edge_turn_permille, "KUMBUKUMBU_EDGE_TURN_PERMILLE",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "A in thousandths: the weight each of a used record's two turn connections is created at (kumbukumbu#158, #160); the witness's starting value"},
      {:edge_paid_permille, "KUMBUKUMBU_EDGE_PAID_PERMILLE",
       cast: :integer,
       default: "100",
       tag: :bound,
       usage:
         "B in thousandths: the step up on each walked learned connection through which something used was reached (kumbukumbu#160); the witness's starting value"},
      {:edge_couse_permille, "KUMBUKUMBU_EDGE_COUSE_PERMILLE",
       cast: :integer,
       default: "100",
       tag: :bound,
       usage:
         "D in thousandths: the step up on the learned connection of each ordered pair of records used in one turn, created if none exists (kumbukumbu#160); the witness's starting value"},
      {:edge_charged_permille, "KUMBUKUMBU_EDGE_CHARGED_PERMILLE",
       cast: :integer,
       default: "50",
       tag: :bound,
       usage:
         "E in thousandths: the step down on each walked learned connection through which nothing used and something returned and unused was reached, never under the flag or with no feedback call (kumbukumbu#160); the witness's starting value"},
      {:edge_tick_permille, "KUMBUKUMBU_EDGE_TICK_PERMILLE",
       cast: :integer,
       default: "900",
       tag: :bound,
       usage:
         "r in thousandths: the factor every learned connection on a recorded return path is multiplied by once a turn, before its outcome, positive and negative alike (kumbukumbu#160); the witness's starting value"},
      {:edge_citation_permille, "KUMBUKUMBU_EDGE_CITATION_PERMILLE",
       cast: :integer,
       default: "100",
       tag: :bound,
       usage:
         "B in thousandths: a citation's contribution to an edge (kumbukumbu#53): a bookmark citing another, B both ways; a document citing N bookmarks, B/(N-1) to each pair; never decayed; a guess"},
      {:edge_floor_permille, "KUMBUKUMBU_EDGE_FLOOR_PERMILLE",
       cast: :integer,
       default: "10",
       tag: :bound,
       usage:
         "ε in thousandths: a learned connection nearer neutral than this after a turn's learning is deleted, its citations untouched (kumbukumbu#160); a guess"}
    ]
  end
end
