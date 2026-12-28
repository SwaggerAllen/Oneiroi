defmodule Oneiroi.Sunna.Work.StepRun do
  @moduledoc """
  A step's run on the holder's work stream (sunna/work#9, #10), whoever
  started it: claimed once per number, given its task's folder, set up,
  opened and rendered before any turn, and its turns fenced one by one.

  Every change is one serialized command on the stream, checked against
  the run's own record: a claim names the run it follows (the initial
  nil included), so two racing claims of one step claim it once; turn 1
  starts only from a claimed run; turn k+1 only from a live run whose
  turn k ended with its rounds spent, no turn k+1 recorded and k+1
  within the run's bound; a second start of a turn is refused as a
  second first start is (sunna/work#10). A run that reached her (a turn
  started) is never cut; a cut, failed or blocked one is followed by a
  new claim, never restarted. The platform's close (sunna/queue#40)
  closes the run to writes, records its pin, then completes it.

  Ended runs are kept, so a delayed duplicate is refused against what
  happened rather than taken for a first.
  """
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.StepRunChanged

  @retryable ~w(cut failed blocked)
  @before_turn ~w(setup opened rendered session)
  @live ~w(claimed running closing)

  @doc "Decides one change of a step's run on the holder's stream."
  def decide(s, c) do
    current = s.step_latest[{c.household, c.act}]
    run = s.step_runs[c.run_id]

    cond do
      c.action == "claim" -> claim(c, current, s.step_runs[current])
      is_nil(run) -> refuse(%{run_id: c.run_id, state: "unreadable"})
      current != c.run_id -> refuse(s.step_runs[current] || run)
      true -> transition(c, run)
    end
  end

  # A claim names the run it follows: nil for the first, else the
  # latest, which must have ended without reaching her or failed.
  defp claim(c, current, latest) do
    cond do
      c.run_id != current -> refuse(latest || %{run_id: current, state: "unreadable"})
      is_nil(latest) -> claimed(c, 1)
      latest.state in @retryable -> claimed(c, latest.number + 1)
      # A step returned to waiting and ready again (a gate added in front
      # of it, sunna/queue#29) is run anew: its last run had completed.
      latest.state == "completed" -> claimed(c, latest.number + 1)
      true -> refuse(latest)
    end
  end

  defp claimed(c, n),
    do: event(%{c | run_id: "#{c.household}/#{c.task}/#{c.act}/#{n}"}, n)

  defp transition(%{action: a} = c, %{state: "claimed"} = r) when a in @before_turn,
    do: event(c, r.number)

  defp transition(%{action: "start", turn: 1} = c, %{state: "claimed"} = r),
    do: event(c, r.number)

  defp transition(%{action: "start", turn: k} = c, %{state: "running"} = r)
       when is_integer(k) and k > 1 do
    previous = r.turns[k - 1]

    if is_nil(r.turns[k]) and k <= r.bound and is_map(previous) and
         previous.cause == "rounds_spent",
       do: event(c, r.number),
       else: refuse(r)
  end

  defp transition(%{action: "turn_ended", turn: k} = c, %{state: state} = r)
       when state in ["running", "closing"] do
    case r.turns[k] do
      %{cause: nil} -> event(c, r.number)
      _ -> refuse(r)
    end
  end

  # The opening may finish the step with no turn (sunna/work#10 (3)), so
  # a claimed run closes as a running one does.
  defp transition(%{action: "close"} = c, %{state: state} = r)
       when state in ["claimed", "running"],
       do: event(c, r.number)

  defp transition(%{action: "pinned"} = c, %{state: "closing", pin: nil} = r),
    do: event(c, r.number)

  defp transition(%{action: "completed"} = c, %{state: state} = r)
       when state in ["running", "closing"],
       do: event(c, r.number)

  defp transition(%{action: "failed"} = c, %{state: "running"} = r), do: event(c, r.number)

  defp transition(%{action: a} = c, %{state: "claimed"} = r)
       when a in ["cut", "blocked", "skipped"],
       do: event(c, r.number)

  defp transition(_c, run), do: refuse(run)

  defp event(c, n), do: struct!(StepRunChanged, Map.put(Map.from_struct(c), :number, n))

  @doc "Folds one change into the holder's stream state."
  def fold(s, e) do
    # The store reads an event's maps back with atom keys; the run's data
    # is kept with string keys either way.
    run = change(s.step_runs[e.run_id], %{e | data: strings(e.data)})

    %{
      s
      | step_latest: Map.put(s.step_latest, {e.household, e.act}, e.run_id),
        step_runs: Map.put(s.step_runs, e.run_id, run)
    }
  end

  defp change(_none, %{action: "claim"} = e),
    do: %{
      id: e.id,
      household: e.household,
      task: e.task,
      act: e.act,
      plugin: e.plugin,
      number: e.number,
      run_id: e.run_id,
      state: "claimed",
      bound: e.bound || 1,
      folder: e.folder,
      session_key: e.session_key,
      setup: nil,
      opened: nil,
      rendered: nil,
      turns: %{},
      pin: nil,
      files: nil,
      closed: false,
      at: e.at,
      reason: e.reason,
      # Counted as a run of her line's (sunna/work#9), and its day.
      counted: match?(%{"counted" => true}, strings(e.data || %{})),
      day: strings(e.data || %{})["day"]
    }

  defp change(r, %{action: "setup"} = e), do: %{r | setup: e.data, at: e.at}
  defp change(r, %{action: "opened"} = e), do: %{r | opened: e.data, at: e.at}
  defp change(r, %{action: "rendered"} = e), do: %{r | rendered: e.data, at: e.at}
  defp change(r, %{action: "session"} = e), do: %{r | session_key: e.session_key, at: e.at}

  defp change(r, %{action: "start", turn: k} = e),
    do: %{
      r
      | state: "running",
        at: e.at,
        turns: Map.put(r.turns, k, %{ref: e.turn_ref, started: e.at, cause: nil})
    }

  defp change(r, %{action: "turn_ended", turn: k} = e),
    do: %{r | at: e.at, turns: Map.update!(r.turns, k, &%{&1 | cause: e.cause || "other"})}

  defp change(r, %{action: "close"} = e),
    do: %{r | state: "closing", closed: true, at: e.at, reason: e.reason}

  defp change(r, %{action: "pinned"} = e),
    do: %{r | pin: e.data["pin"], files: e.data["files"], at: e.at}

  defp change(r, %{action: "completed"} = e),
    do: %{r | state: "completed", closed: true, at: e.at, reason: e.reason || r.reason}

  defp change(r, e), do: %{r | state: e.action, closed: true, at: e.at, reason: e.reason}

  defp strings(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), strings(v)} end)

  defp strings(list) when is_list(list), do: Enum.map(list, &strings/1)
  defp strings(other), do: other

  @doc """
  Her live runs counted as her line's (sunna/work#9): her plugin steps
  of tasks with a backlog place, claimed and not ended, a check-in's run
  (`CheckinRun`, a check-in opened by hand) among them.
  """
  def counted_live(%{step_runs: runs} = s),
    do: Enum.count(all_runs(runs, s), fn r -> counted?(r) and r.state in @live end)

  def counted_live(_state), do: 0

  @doc """
  Her runs counted as her line's (sunna/work#9) on her local `day`: a
  run cut before it reached her gives its day's run back, as a line run
  does (sunna#172).
  """
  def counted_on(%{step_runs: runs} = s, day) when is_binary(day),
    do:
      Enum.count(all_runs(runs, s), fn r ->
        counted?(r) and r.day == day and r.state != "cut"
      end)

  def counted_on(_state, _day), do: 0

  defp counted?(r), do: Map.get(r, :counted) == true

  # Her step runs and her check-in runs (a check-in run's live states,
  # claimed and running, are among `@live`).
  defp all_runs(runs, s), do: Map.values(runs) ++ Map.values(Map.get(s, :checkin_runs, %{}))

  @doc "Whether a run still takes writes (sunna/queue#39, #40): live and not closed."
  def writable?(%{state: state, closed: false}) when state in ["claimed", "running"], do: true
  def writable?(_run), do: false

  @doc "The last turn a run recorded, or nil."
  def last_turn(%{turns: turns}) when map_size(turns) > 0, do: Enum.max(Map.keys(turns))
  def last_turn(_run), do: nil

  @doc "A run in words, for a refusal or a note."
  def describe(%{state: "running"} = r),
    do: "Run #{r.run_id}, turn #{last_turn(r)} of #{r.bound}, running"

  def describe(r), do: "Run #{r.run_id} #{r.state}"

  @doc "The start fence's refusal, naming the run as it stands (sunna/work#10)."
  def refuse(r),
    do: {:error, Error.new(:sunna_queue_not_ready, :sunna_step_run_fence, named: describe(r))}
end
