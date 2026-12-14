defmodule Oneiroi.TrussContract.Message do
  @moduledoc """
  What every message kind of the closed schema implements: its wire
  `type` (nil for a nested object), its fields in wire order with their
  types (`Oneiroi.TrussContract.Field`), and reading and writing its
  JSON object. A plain behaviour, no macro, so the kinds stay leaves of
  the compile graph.
  """

  @callback type() :: String.t() | nil
  @callback fields() :: [{atom(), Oneiroi.TrussContract.Field.t()}]
  @callback from_map(map()) :: {:ok, struct()} | {:error, String.t()}
  @callback to_map(struct()) :: map()
end
