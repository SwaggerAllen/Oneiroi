defmodule Oneiroi.Brain.NeedsYou.Entry do
  @moduledoc """
  One thing waiting on the witness (brain#72, the queue abstraction):
  the contract every source's adapter returns. A struct with every key
  enforced, so an adapter that misses a field fails to compile rather
  than render wrong. `long` is the projection's, set once for all.
  """

  @enforce_keys [:kind, :ref, :since, :screen, :about]
  # `section`: nil for the time-sorted list, "backlog" for the house
  # queue's steps in the queue's own order (brain#161). `counted`: whether
  # it counts toward the bell's badge (brain#174); a task's post or line
  # notice is listed and pushed, never counted.
  defstruct [:kind, :ref, :since, :screen, :about, section: nil, counted: true]

  @type t :: %__MODULE__{
          kind: String.t(),
          ref: integer() | String.t(),
          since: DateTime.t(),
          screen: String.t(),
          about: map(),
          section: String.t() | nil,
          counted: boolean()
        }
end
