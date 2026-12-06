defmodule Oneiroi.Sunna.WorkDecision do
  @moduledoc """
  What a check of her work line does (sunna#33, #86), decided from what
  the check read and nothing else: no clock, no store, no effects. The
  check (`WorkLoop.check/1`) reads the facts, asks here, and does what
  it is told.

  In order: a run left behind is ended (#37, #70, #100, #164); with her
  places full (her N, #162) the runs go on; a stopped line waits to be
  resumed (#109, #165); care comes first while her free time is live
  (#75, #96); a paused house queue claims nothing (#94); her household's
  M full claims nothing (#162); activities out of runs are blocked
  (#106); with nothing ready, out of money or out of today's runs nothing
  is claimed (#92, #35, #53, #166); otherwise the first ready activity
  whose task has no live run is claimed (#163). The check says the rest
  only when no run of hers is live.
  """

  alias Oneiroi.Sunna.WorkRest

  @typedoc "What the check read."
  @type facts :: %{
          left_behind?: boolean(),
          running?: boolean(),
          stopped?: boolean(),
          care?: boolean(),
          house_running?: boolean(),
          household_full: pos_integer() | nil,
          card: map() | nil,
          spent: [map()],
          line: %{left: integer()} | nil,
          runs_today: non_neg_integer(),
          cap: non_neg_integer()
        }

  @typedoc "What the check does."
  @type action ::
          :end_stalled
          | :running
          | :stopped
          | {:rest, WorkRest.reason()}
          | {:block_spent, [map()]}
          | {:start, map()}

  @doc "The check's action for the facts it read."
  @spec decide(facts()) :: action()
  def decide(%{left_behind?: true}), do: :end_stalled
  def decide(%{running?: true}), do: :running
  def decide(%{stopped?: true}), do: :stopped
  def decide(%{care?: true}), do: {:rest, :care}
  def decide(%{house_running?: false}), do: {:rest, :paused}
  def decide(%{household_full: m}) when is_integer(m), do: {:rest, {:household_full, m}}
  def decide(%{spent: [_ | _] = spent}), do: {:block_spent, spent}
  def decide(%{card: nil}), do: {:rest, :nothing_ready}
  def decide(%{line: %{left: left} = line}) when left <= 0, do: {:rest, {:line_spent, line}}
  def decide(%{runs_today: runs, cap: cap}) when runs >= cap, do: {:rest, {:runs_spent, cap}}
  def decide(%{card: card}), do: {:start, card}
end
