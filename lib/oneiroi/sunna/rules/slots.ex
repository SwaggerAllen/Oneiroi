defmodule Oneiroi.Sunna.Rules.Slots do
  @moduledoc """
  Her Claude Code's two caps (sunna#215): a step it holds is code or
  docs by its type, and is ready for her handoff only while its class
  has a free slot. A load throttle, not an invariant: the count is read
  from the steps' statuses each time, with no record kept beside them,
  and a race that takes a class past its cap is accepted.

  Pure: the reads (`Oneiroi.Sunna.Queue.Reads.coder_holdings/1`)
  give it her Claude Code's steps in the one order and her caps; it
  says which count, which are ready and which wait, and in what words.
  """

  alias Oneiroi.Sunna.Rules.Input
  alias Oneiroi.Sunna.Rules.Plugins
  alias Oneiroi.Sunna.Rules.WorkDecision

  # The rule's default, not a platform setting (sunna#215).
  @default 4
  @classes [:code, :docs]

  @doc "Each cap until her witness sets it (sunna#215)."
  def default, do: @default

  @doc "The two classes, code first."
  def classes, do: @classes

  @doc """
  A step's class by its type (sunna#215): a decision-transfer is docs;
  an implement, a resolve-conflicts and any other type her Claude Code
  holds are code, the expensive class.
  """
  def class(type) when is_binary(type) or is_nil(type), do: class(%{type: type})

  # Read from its plugin's manifest (sunna/queue#27): a decision-transfer's
  # is docs, every other's code.
  def class(act), do: Plugins.slot_class(act)

  @doc "Her caps from her work line's row (nil before any is set): each the witness's, else the default."
  def caps(%{code_cap: code, docs_cap: docs}),
    do: %{code: code || @default, docs: docs || @default}

  def caps(_none), do: %{code: @default, docs: @default}

  @doc """
  Whether a step counts against its class (sunna/coder#5): handed off and
  still in progress, its status ready or active, and not waiting on input:
  neither resting on an open question of its own (sunna#225) nor its
  finish recorded and held by a filing in triage (sunna/queue#7), the one
  test `Input.step/1` the waiting-on-input read takes too. Never a step
  back to waiting, done, skipped, failed or blocked, whatever its handoff
  flag still says: the flag alone counts nothing.
  """
  def counted?(step), do: live?(step) and not Input.frees_slot?(step)

  @doc "A step handed off and in progress, its status ready or active, waiting on input or not."
  def live?(%{view: view, handed_off: true}) when view in ["ready", "active"], do: true
  def live?(_step), do: false

  @doc """
  Whether a step competes for a slot: ready, not handed off, in a task
  waiting on nothing (sunna#144) and not the platform's to settle.
  """
  def candidate?(%{view: "ready"} = s),
    do:
      s.handed_off != true and is_nil(WorkDecision.step_hold(s)) and
        Map.get(s, :awaiting_merge) != true and Map.get(s, :awaiting_release) != true

  def candidate?(_step), do: false

  @doc """
  Each class's holdings (sunna/coder#5): `held`, every ready or active
  step of hers; `candidates`, those competing for a slot, already in the
  one order (sunna#265). Per class: its cap, its count and the steps
  counted, the handed-off steps waiting on input and so not counted
  (`input`), and of its candidates the first `cap - count` ready, the
  rest waiting.
  A count past the cap (a race, the deploy, a lowering) readies none.
  """
  def allocate(held, candidates, caps) do
    for class <- @classes, into: %{} do
      {counted, input} =
        held |> Enum.filter(&(class(&1) == class and live?(&1))) |> Enum.split_with(&counted?/1)

      cap = Map.fetch!(caps, class)
      free = max(cap - length(counted), 0)
      {ready, waiting} = candidates |> Enum.filter(&(class(&1) == class)) |> Enum.split(free)

      {class,
       %{
         cap: cap,
         count: length(counted),
         counted: counted,
         input: input,
         ready: ready,
         waiting: waiting
       }}
    end
  end

  @doc "A waiting step's words (sunna#148, #215): its class, the count and the cap."
  def words(class, count, cap), do: "waiting for a #{class} slot (#{count} of #{cap})"

  @doc """
  The slot wait of each waiting step, by `{queue, act}`: its class, the
  class's count and cap, and its words.
  """
  def waits(holdings) do
    for {class, h} <- holdings, s <- h.waiting, into: %{} do
      {{s.queue, s.act},
       %{
         class: Atom.to_string(class),
         count: h.count,
         cap: h.cap,
         holders: for(holder <- h.counted, holder.queue == s.queue, do: holder.act),
         words: words(class, h.count, h.cap)
       }}
    end
  end

  @doc """
  Her Claude Code's read in one line (sunna/coder#5): per class the count
  against the cap with the steps counted and the steps waiting on input
  it does not count, then the steps waiting for each class's slot in
  order. `name` names a step (its act id, a queue
  other than her household's before it).
  """
  def line(holdings, name) do
    counts =
      for class <- @classes, h = holdings[class] do
        steps = if h.counted == [], do: "", else: " (#{Enum.map_join(h.counted, ", ", name)})"
        input = Map.get(h, :input, [])

        uncounted =
          if input == [],
            do: "",
            else: ", not counting #{Enum.map_join(input, ", ", name)} (waiting on input)"

        "#{class}: #{h.count} of #{h.cap}#{steps}#{uncounted}"
      end

    waiting =
      for class <- @classes, h = holdings[class], h.waiting != [] do
        "waiting for #{class}: #{Enum.map_join(h.waiting, ", ", name)}"
      end

    Enum.join(counts ++ waiting, "; ")
  end
end
