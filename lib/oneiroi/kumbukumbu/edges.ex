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
      Oneiroi.Kumbukumbu,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu.Audience
    ],
    exports: [
      BookmarkCitations,
      EdgeTables,
      Learning,
      Projectors.Edges,
      Projectors.EdgesRebuild,
      Projectors.EdgesRefold
    ]

  @type change :: {pos_integer(), pos_integer(), float()}

  @doc "The learned weight and the citations' together, bounded in [-1, 1]."
  @spec combined(float(), float()) :: float()
  def combined(learned, cited), do: (learned + cited) |> max(-1.0) |> min(1.0)

  @doc "A document's co-citation: each ordered pair of the `numbers` it cites, `b/(n-1)` each."
  @spec co_cited([pos_integer()], float()) :: [change()]
  def co_cited(numbers, b) do
    numbers = Enum.uniq(numbers)

    case length(numbers) do
      n when n < 2 -> []
      n -> for x <- numbers, y <- numbers, x != y, do: {x, y, b / (n - 1)}
    end
  end

  @doc "A bookmark citing others: `b` each way."
  @spec cited_by_bookmark(pos_integer(), [pos_integer()], float()) :: [change()]
  def cited_by_bookmark(number, cited, b),
    do:
      for(c <- Enum.uniq(cited), c != number, edge <- [{number, c, b}, {c, number, b}], do: edge)

  @doc "`w` moved by `delta`, softly bounded in [-1, 1]: up `w + Δ(1−w)`, down `w − Δ(1+w)`."
  @spec bump(float(), float()) :: float()
  def bump(w, delta) when delta >= 0, do: w + delta * (1 - w)
  def bump(w, delta), do: w + delta * (1 + w)

  @doc "Whether a weight is nearer neutral than the floor ε, and so deleted (kumbukumbu#160)."
  @spec below_floor?(float(), float()) :: boolean()
  def below_floor?(w, floor), do: abs(w) < floor
end
