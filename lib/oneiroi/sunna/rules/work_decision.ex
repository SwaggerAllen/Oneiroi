defmodule Oneiroi.Sunna.Rules.WorkDecision do
  @moduledoc """
  What a check of her work line does (sunna#33, #86), decided from what
  the check read and nothing else: no clock, no store, no effects. The
  check (`WorkLoop.check/1`) reads the facts, asks here, and does what
  it is told.

  In order: a run left behind is ended (#37, #70, #100, #164); with her
  places full (her N, #162) the runs go on; a stopped line waits to be
  resumed (#109, #165); then her hours, two holds read apart and named
  together: inside her quiet hours with her work in quiet hours held, the
  line claims nothing until they end (#173, #174), naming her free time
  too while it is live, and otherwise care comes first while her free
  time is live (#75, #96); a paused house queue claims nothing (#94); her
  household's M full claims nothing (#162); activities out of runs are
  blocked (#106); with nothing ready, out of money or out of today's runs
  nothing is claimed (#92, #35, #53, #166). The rest names steps resting
  on their own questions (#225) or the first ready step held back and why
  (#94, task #181). Otherwise the first ready
  activity whose task has no live run is claimed (#163). The check says
  the rest only when no run of hers is live. The quiet hold never
  shelters a run left behind, and once it lifts every brake after it is
  met as before.
  """

  alias Oneiroi.Sunna.Work.Rest

  @doc "The queue facts that hold a step back before its work line's limits apply."
  def step_hold(%{scheduled_checkin: true}), do: {:closed, :schedule}

  # A task in triage is worked by no one (sunna/queue#6); a step whose
  # close waits for triage or a spin-off has ended its run (sunna/queue#7,
  # #11).
  def step_hold(%{triage: "open", act: act}), do: {:triage, act}

  def step_hold(%{held_close: %{} = held, act: act}) when map_size(held) > 0,
    do: {:held_close, act, held["why"] || held[:why]}

  def step_hold(%{mark: m}) when is_map(m),
    do:
      {:questionable, "Questionable — #{m["marker_name"] || m["marker"]} asked #{m["question"]}"}

  def step_hold(%{view: view, rest: %{questions: [_ | _] = open}})
      when view in ["ready", "active"],
      do: {:questions, open}

  def step_hold(%{view: view, rest: %{waits_on: [task | _]}, act: act})
      when view in ["ready", "active"],
      do: {:task_waits, act, task}

  def step_hold(%{view: "ready", task_waits: [%{number: task} | _], act: act}),
    do: {:task_waits, act, task}

  def step_hold(%{view: "ready", slot_wait: %{words: words}, act: act}),
    do: {:slot, words, act}

  def step_hold(%{view: "ready", order: %{open: false}, act: act}),
    do: {:closed, act}

  def step_hold(%{view: view}) when view in ["ready", "active"], do: nil
  def step_hold(_card), do: :not_ready

  @typedoc """
  What the check read. `quiet` is the local `HH:MM` her quiet hours end,
  while they hold her line (her setting held and now inside them), else
  nil.
  """
  @type facts :: %{
          left_behind?: boolean(),
          running?: boolean(),
          stopped?: boolean(),
          care?: boolean(),
          quiet: String.t() | nil,
          house_running?: boolean(),
          household_full: pos_integer() | nil,
          card: map() | nil,
          held: {Rest.held(), non_neg_integer()} | nil,
          spent: [map()],
          resting: [map()],
          line: %{left: integer()} | nil,
          runs_today: non_neg_integer(),
          cap: non_neg_integer()
        }

  @typedoc "What the check does."
  @type action ::
          :end_stalled
          | :running
          | :stopped
          | {:rest, Rest.reason()}
          | {:block_spent, [map()]}
          | {:start, map()}

  @doc "The check's action for the facts it read."
  @spec decide(facts()) :: action()
  def decide(%{left_behind?: true}), do: :end_stalled
  def decide(%{running?: true}), do: :running
  def decide(%{stopped?: true}), do: :stopped

  def decide(%{quiet: until, care?: care}) when is_binary(until),
    do: {:rest, {:quiet, until, care}}

  def decide(%{care?: true}), do: {:rest, :care}
  def decide(%{house_running?: false}), do: {:rest, :paused}
  def decide(%{household_full: m}) when is_integer(m), do: {:rest, {:household_full, m}}
  def decide(%{spent: [_ | _] = spent}), do: {:block_spent, spent}

  def decide(%{card: nil, resting: [_ | _] = resting}),
    do: {:rest, {:on_questions, Enum.map(resting, &{&1.act, &1.rest.questions})}}

  def decide(%{card: nil, held: {held, more}}), do: {:rest, {:held_back, held, more}}
  def decide(%{card: nil}), do: {:rest, :nothing_ready}
  def decide(%{line: %{left: left} = line}) when left <= 0, do: {:rest, {:line_spent, line}}
  def decide(%{runs_today: runs, cap: cap}) when runs >= cap, do: {:rest, {:runs_spent, cap}}
  def decide(%{card: card}), do: {:start, card}
end
