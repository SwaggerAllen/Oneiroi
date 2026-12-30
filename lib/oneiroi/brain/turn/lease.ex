defmodule Oneiroi.Brain.Turn.Lease do
  @moduledoc """
  A work turn's lease deadline as the turn reads it (sunna/work#13): an
  `:atomics` the session moves with each renewal of its step's lease, on
  this node's own clock. The turn starts no model call and no tool call
  once it has passed; a queue write that finds the lease gone passes it
  at once.
  """

  @doc "Whether the turn's lease deadline has passed; false for a turn with no lease."
  @spec lapsed?(map()) :: boolean()
  def lapsed?(%{lease: deadline}) when is_reference(deadline),
    do: System.monotonic_time(:millisecond) >= :atomics.get(deadline, 1)

  def lapsed?(_turn), do: false

  @doc "Passes the turn's lease deadline at once."
  @spec lapse(map()) :: :ok
  def lapse(%{lease: deadline}) when is_reference(deadline), do: :atomics.put(deadline, 1, 0)
  def lapse(_turn), do: :ok

  @doc "What a tool call the deadline refused answers."
  @spec refusal() :: String.t()
  def refusal,
    do:
      "Not done: this turn's lease on its step has run out, so it starts no further call. Nothing was recorded."
end
