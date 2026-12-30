defmodule Oneiroi.Brain.Turn.Lease do
  @moduledoc """
  A work turn's lease deadline as the turn reads it (sunna/work#13): an
  `:atomics` the session moves with each renewal of its step's lease, on
  this node's own clock. The turn starts no model call and no tool call
  once it has passed; a queue write that finds the lease gone or marked
  passes it at once, as the session's kill does.

  Passing it writes `passed/0`, a value below any monotonic reading (the
  monotonic clock is normally large and negative, so 0 is in its future),
  and a passed deadline stays passed: `move/2` never lifts it.
  """

  # The least signed 64-bit integer: no monotonic reading is below it.
  @passed -9_223_372_036_854_775_808

  @doc "The value a passed deadline holds: below any monotonic reading."
  @spec passed() :: integer()
  def passed, do: @passed

  @doc "Whether the turn's lease deadline has passed; false for a turn with no lease."
  @spec lapsed?(map()) :: boolean()
  def lapsed?(%{lease: deadline}) when is_reference(deadline),
    do: System.monotonic_time(:millisecond) >= :atomics.get(deadline, 1)

  def lapsed?(_turn), do: false

  @doc "Passes the turn's lease deadline at once, for good."
  @spec lapse(map() | reference()) :: :ok
  def lapse(%{lease: deadline}) when is_reference(deadline), do: lapse(deadline)
  def lapse(deadline) when is_reference(deadline), do: :atomics.put(deadline, 1, @passed)
  def lapse(_turn), do: :ok

  @doc "Moves the deadline to `to`, unless it has been passed: a passed deadline stays passed."
  @spec move(reference(), integer()) :: :ok | :passed
  def move(deadline, to) when is_reference(deadline) and is_integer(to) do
    case :atomics.get(deadline, 1) do
      @passed ->
        :passed

      current ->
        case :atomics.compare_exchange(deadline, 1, current, to) do
          :ok -> :ok
          _moved -> move(deadline, to)
        end
    end
  end

  @doc "What a tool call the deadline refused answers."
  @spec refusal() :: String.t()
  def refusal,
    do:
      "Not done: this turn's lease on its step has run out, so it starts no further call. Nothing was recorded."
end
