defmodule Oneiroi.Sunna.Work.CheckinRun do
  @moduledoc """
  The one-turn runs of a scheduled task's steps on Work (sunna/checkins#5;
  the module keeps its first name, as its events do). A run with no turn
  ends `done` with its result (`thread` on one recorded before). A claimed run may record
  what its plugin's opening fixes (`opened`, its `data`) before its delivery, and a
  retry's claim carries the data of the run it follows, so a retry reads what the
  first run fixed (sunna/checkins#8). A claim compares its predecessor,
  including the initial nil; the platform's run, which takes no turn, may
  be followed once it has ended (sunna/checkins#12). Keep ended runs so a delayed duplicate gets
  the original turn and outcome even after a successful retry.
  """
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.CheckinRunChanged

  def decide(s, c) do
    current = s.checkin_steps[{c.household, c.act}]
    run = s.checkin_runs[c.run_id]

    cond do
      duplicate?(c, run) ->
        refuse(run)

      current != c.run_id ->
        refuse(s.checkin_runs[current] || %{run_id: c.run_id, state: "unreadable"})

      not is_nil(current) and is_nil(run) ->
        refuse(%{run_id: current, state: "unreadable"})

      c.action == "claim" ->
        claim(c, run)

      is_nil(run) ->
        refuse(%{run_id: c.run_id, state: "unreadable"})

      true ->
        transition(c, run)
    end
  end

  defp duplicate?(%{action: "start"}, %{turn: turn}) when is_binary(turn), do: true
  defp duplicate?(_, _), do: false

  defp claim(c, nil), do: claimed(c, 1)

  defp claim(c, %{state: state, number: n}) when state in ["cut", "failed", "blocked"],
    do: claimed(c, n + 1)

  # The platform's run on the household's own stream takes no turn: one
  # that ended reached nobody, so a step put back to waiting after it
  # claims its next run (sunna/checkins#12). A run under a turn keeps the
  # fence above.
  defp claim(%{id: h, household: h} = c, %{state: state, number: n, turn: nil})
       when state in ["done", "thread", "skipped"],
       do: claimed(c, n + 1)

  defp claim(_, run), do: refuse(run)

  defp claimed(c, n), do: event(%{c | run_id: "#{c.household}/#{c.task}/#{c.act}/#{n}"}, n)

  defp transition(%{action: "start", turn: turn} = c, %{state: "claimed"} = r)
       when is_binary(turn), do: event(c, r.number)

  defp transition(%{action: "opened", data: %{}} = c, %{state: "claimed"} = r),
    do: event(c, r.number)

  defp transition(%{action: a} = c, %{state: "claimed"} = r)
       when a in ["cut", "blocked", "skipped", "done", "thread"], do: event(c, r.number)

  defp transition(%{action: a, turn: t} = c, %{state: "running", turn: t} = r)
       when a in ["completed", "failed"], do: event(c, r.number)

  defp transition(_, run), do: refuse(run)

  defp event(c, n), do: struct!(CheckinRunChanged, Map.put(Map.from_struct(c), :number, n))

  def fold(s, e) do
    previous = s.checkin_steps[{e.household, e.act}]
    run = change(s.checkin_runs[previous], e)

    %{
      s
      | checkin_steps: Map.put(s.checkin_steps, {e.household, e.act}, e.run_id),
        checkin_runs: Map.put(s.checkin_runs, e.run_id, run)
    }
  end

  defp change(previous, %{action: "claim"} = e) do
    retries =
      case previous do
        %{state: "cut", retries: count} -> count + 1
        _ -> 0
      end

    # What the run it follows fixed, carried (sunna/checkins#8).
    data = if previous, do: Map.get(previous, :data)

    %{
      id: e.id,
      household: e.household,
      task: e.task,
      act: e.act,
      number: e.number,
      retries: retries,
      run_id: e.run_id,
      state: "claimed",
      turn: nil,
      started: nil,
      at: e.at,
      reason: e.reason,
      data: data,
      # Counted as a run of her line's (sunna/work#9), and its day: what
      # the claim's own data says, never carried from the run it follows.
      counted: match?(%{"counted" => true}, strings(e.data || %{})),
      day: strings(e.data || %{})["day"]
    }
  end

  # The store reads an event's maps back with atom keys; the run keeps
  # string keys either way.
  defp change(r, %{action: "opened"} = e), do: Map.put(r, :data, strings(e.data))
  defp change(r, %{action: "start"} = e), do: %{r | turn: e.turn, started: e.at, state: "running"}
  defp change(r, e), do: %{r | state: e.action, reason: e.reason, at: e.at}

  defp strings(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), strings(v)} end)

  defp strings(other), do: other

  def describe(%{state: "running"} = r),
    do:
      "Run #{r.run_id}, turn #{r.turn} started at #{DateTime.to_iso8601(r.started)}, running, end unrecorded"

  def describe(%{turn: t} = r) when is_binary(t), do: "Run #{r.run_id}, turn #{t} #{r.state}"
  def describe(r), do: "Run #{r.run_id} #{r.state}"

  def refuse(r),
    do: {:error, Error.new(:sunna_queue_not_ready, :sunna_checkin_run_fence, named: describe(r))}
end
