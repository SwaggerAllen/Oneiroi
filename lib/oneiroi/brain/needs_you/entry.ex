defmodule Oneiroi.Brain.NeedsYou.Entry do
  @moduledoc """
  One thing waiting on the witness (brain#72, the queue abstraction):
  the contract every source's adapter returns. A struct with every key
  enforced, so an adapter that misses a field fails to compile rather
  than render wrong. `long` is the projection's, set once for all.
  """

  @enforce_keys [:kind, :ref, :since, :screen, :about]
  # `section`: nil for the time-sorted list, "backlog" for the house
  # queue's steps in the queue's own order (brain#161).
  defstruct [:kind, :ref, :since, :screen, :about, section: nil]

  @type t :: %__MODULE__{
          kind: String.t(),
          ref: integer() | String.t(),
          since: DateTime.t(),
          screen: String.t(),
          about: map(),
          section: String.t() | nil
        }
end
