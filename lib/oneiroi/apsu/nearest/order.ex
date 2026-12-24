defmodule Oneiroi.Apsu.Nearest.Order do
  @moduledoc """
  The order of a background vector index (apsu#83), as a query macro: a
  leaf with no runtime dependency, so a store that requires it compiles
  against nothing else (the compile-connected ratchet).
  """

  @doc """
  The cosine distance of the vectors at half precision, the expression
  every background vector index is built on, so a query ordering by it
  reads the index.
  """
  defmacro distance(field, vector) do
    quote do
      fragment(
        "(?::halfvec(1536)) <=> ((?::vector)::halfvec(1536))",
        unquote(field),
        unquote(vector)
      )
    end
  end
end
