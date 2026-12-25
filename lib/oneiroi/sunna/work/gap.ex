defmodule Oneiroi.Sunna.Work.Gap do
  @moduledoc """
  Why a work run's turn runs, and the time it waited before it
  (sunna#210): folded from the run's events on her work stream, never
  from the run's projection, whose hold is closed and cleared before the
  note renders and whose hold start a resume rebases (sunna#186).

  Two anchors. The cause is the run's `ActivityRunTurnEnded` for turn
  n−1, read from it alone. The gap window opens at the last
  `ActivityRunTurned` for that turn and runs to the render. In it, each
  pause is paired with the first resume after it and told only when that
  resume comes after the cause anchor; each hold opened on the run's
  activity is paired with the first close after it, its kinds from the
  open and each move that changed them. A pause with no resume, or a hold
  with no close, tells nothing: no time is filled in. The wrap is anchored
  on the run's last `ActivityRunTurnEnded`, whatever its turn.

  The words are sunna#210's. A stop is told as a stop, never whose.
  """

  alias Oneiroi.Sunna.Events

  @app Oneiroi.Commanded

  @rounds_spent "Your last turn stopped because its tool rounds ran out, not because you were done; carry on from where you were."
  @outlasted "Your last turn ran longer than the platform waited for it, and has since ended; it may have finished or stopped mid-work. Read where it got to before doing anything, and if the work is done, record it."
  @check "Things may have moved while it waited: check the live record before acting on what you knew."

  @typedoc "A gap told: a pause's two instants, or a hold's span and kinds."
  @type gap ::
          %{kind: :paused, paused_at: DateTime.t(), resumed_at: DateTime.t()}
          | %{
              kind: :held,
              opened_at: DateTime.t(),
              closed_at: DateTime.t(),
              kinds: [[String.t()]]
            }

  @doc """
  The continuing note's facts for turn `n` of a run (n ≥ 2), read from her
  work stream: `cause` (`"rounds_spent"`, `"outlasted"`, `"other"`, or
  `"rounds_spent"` for a run whose turn n−1 ended before the event
  existed) and its `gaps`, in order of their first instant.
  """
  def continuing(resident_id, run_id, act, n) when is_integer(n),
    do: continuing_facts(events(resident_id), run_id, act, n)

  @doc """
  The wrap's facts: its gaps, anchored on the run's last turn end
  (sunna#210), and that end's `cause` (nil when no turn end was
  recorded), which tells a run she ended herself (`"other"`) from one cut
  by its rounds or the platform's wait (sunna#225).
  """
  def wrap(resident_id, run_id, act), do: wrap_facts(events(resident_id), run_id, act)

  @doc "The continuing note's facts from a list of her work events, oldest first."
  def continuing_facts(events, run_id, act, n) do
    indexed = Enum.with_index(events)

    case last(indexed, &turn_ended?(&1, run_id, n - 1)) do
      nil -> %{cause: "rounds_spent", gaps: []}
      {anchor, at} -> %{cause: anchor.cause, gaps: gaps(indexed, run_id, act, anchor, at)}
    end
  end

  @doc "The wrap's facts from a list of her work events, oldest first."
  def wrap_facts(events, run_id, act) do
    indexed = Enum.with_index(events)

    case last(indexed, &turn_ended?(&1, run_id, :any)) do
      nil -> %{cause: nil, gaps: []}
      {anchor, at} -> %{cause: anchor.cause, gaps: gaps(indexed, run_id, act, anchor, at)}
    end
  end

  @doc "The cause sentence for a continuing note (sunna#210)."
  def cause_words("outlasted"), do: @outlasted
  def cause_words(_rounds_spent), do: @rounds_spent

  @doc """
  The gap as the prompt's `{{gap}}`: empty with no gap, else a leading
  space, each gap's sentence in order and the check line.
  """
  def gap_words([]), do: ""

  def gap_words(gaps),
    do: " " <> Enum.map_join(gaps, " ", &sentence/1) <> " " <> @check

  defp sentence(%{kind: :paused} = g),
    do:
      "This run was paused at #{stamp(g.paused_at)} by a stop on another of your runs, and taken up at #{stamp(g.resumed_at)}."

  defp sentence(%{kind: :held} = g),
    do:
      "This turn was held from #{stamp(g.opened_at)} to #{stamp(g.closed_at)} by #{kinds(g.kinds)}."

  defp kinds(sets), do: Enum.map_join(sets, ", then ", &holds/1)

  defp holds(set) do
    case {"quiet" in set, "care" in set} do
      {true, true} -> "quiet hours and your free time"
      {true, false} -> "quiet hours"
      {false, true} -> "your free time"
      {false, false} -> "a hold"
    end
  end

  defp stamp(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  # ---- the fold ----

  defp events(resident_id) do
    case Commanded.EventStore.stream_forward(@app, "work-" <> resident_id) do
      {:error, _none} -> []
      stream -> Enum.map(stream, & &1.data)
    end
  end

  defp turn_ended?(%Events.ActivityRunTurnEnded{run_id: id, turn: turn}, id, want),
    do: want == :any or same_turn?(turn, want)

  defp turn_ended?(_event, _id, _want), do: false

  # A turn's number, as recorded or as a decoded log has it.
  defp same_turn?(turn, want), do: to_string(turn) == to_string(want)

  defp last(indexed, pred) do
    indexed |> Enum.filter(fn {e, _i} -> pred.(e) end) |> List.last()
  end

  # The window opens at the last `ActivityRunTurned` for the anchor's turn
  # before the anchor; it runs to the render, the stream's end.
  defp gaps(indexed, run_id, act, anchor, anchor_at) do
    opened =
      indexed
      |> Enum.filter(fn {e, i} -> i < anchor_at and turned?(e, run_id, anchor.turn) end)
      |> List.last()

    case opened do
      nil ->
        []

      {_turned, from} ->
        window = Enum.filter(indexed, fn {_e, i} -> i > from end)

        (pauses(window, run_id, anchor_at) ++ holds_in(window, act))
        |> Enum.sort_by(fn {g, i} -> {DateTime.to_unix(first_instant(g), :microsecond), i} end)
        |> Enum.map(&elem(&1, 0))
    end
  end

  defp turned?(%Events.ActivityRunTurned{run_id: id, turn: turn}, id, want),
    do: same_turn?(turn, want)

  defp turned?(_event, _id, _want), do: false

  defp first_instant(%{kind: :paused, paused_at: at}), do: at
  defp first_instant(%{kind: :held, opened_at: at}), do: at

  # Each pause with the first resume after it, told when that resume
  # comes after the cause anchor: a pause resumed before the turn's
  # result held nothing back.
  defp pauses(window, run_id, anchor_at) do
    for {%Events.ActivityRunPaused{run_id: ^run_id} = p, i} <- window,
        {r, j} <- [first_after(window, i, &resumed?(&1, run_id))],
        j > anchor_at,
        do: {%{kind: :paused, paused_at: p.at, resumed_at: r.at}, i}
  end

  defp resumed?(%Events.ActivityRunResumed{run_id: id}, id), do: true
  defp resumed?(_event, _id), do: false

  defp first_after(window, i, pred),
    do: Enum.find(window, {nil, -1}, fn {e, j} -> j > i and pred.(e) end)

  # Each hold opened on the run's activity, with the moves until its first
  # close: a run holds its activity alone (sunna#176, #186), and the window
  # opens after this run's own turn began.
  defp holds_in(window, act) do
    for {%Events.QuietHoldOpened{act: ^act} = o, i} <- window,
        {c, j} <- [first_after(window, i, &closed?(&1, act))],
        j > 0,
        do:
          {%{
             kind: :held,
             opened_at: o.at,
             closed_at: c.at,
             kinds: kinds_between(window, act, o, i, j)
           }, i}
  end

  defp closed?(%Events.QuietHoldClosed{act: act}, act), do: true
  defp closed?(_event, _act), do: false

  defp kinds_between(window, act, opened, i, j) do
    moves =
      for {%Events.QuietHoldMoved{act: ^act} = m, k} <- window, k > i and k < j, do: m.holds

    Enum.reduce([opened.holds | moves], [], fn set, acc ->
      set = Enum.sort(List.wrap(set))

      case acc do
        [^set | _] -> acc
        _changed -> [set | acc]
      end
    end)
    |> Enum.reverse()
  end
end
