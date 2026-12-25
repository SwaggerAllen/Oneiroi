defmodule Oneiroi.Kumbukumbu.Edges.Weights do
  @moduledoc """
  The edges' weight arithmetic behind their facade,
  `Oneiroi.Kumbukumbu.Edges`: pure.
  """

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
