defmodule Oneiroi.Kumbukumbu.Records do
  @moduledoc """
  The records port (kumbukumbu#127): whether a row another system owns
  exists, for a tag or a revision that targets it (`Oneiroi.Ref.Kinds`'s
  taggable kinds that are not memory's own: a position, a prediction, a
  date, a figure, a document, a journal day or row, a habit, a seed).

  A port for the tree port's reason (`Oneiroi.Kumbukumbu.Tree`): the
  owners read memory, so a call back would be the cycle Boundary and the
  cycles gate refuse. The implementation is named in
  `KUMBUKUMBU_RECORDS` and read at the call.
  """

  @doc "`:ok` when the row exists for the resident, `:absent` when it does not."
  @callback exists(resident_id :: String.t(), kind :: String.t(), id :: String.t()) ::
              :ok | :absent
end
