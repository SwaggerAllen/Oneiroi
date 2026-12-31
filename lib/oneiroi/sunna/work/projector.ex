defmodule Oneiroi.Sunna.Work.Projector do
  @moduledoc """
  Folds the work streams (sunna#33) into her live runs, each by its run
  id (sunna#169), one row of the line's state and her runs of each
  activity, each run's one hold and held time with it (sunna#176, #186:
  quiet hours or her free time, whichever holds, and which hold now). The
  line's `running_*` and `held_*` are the oldest live run, kept for the
  clients of before. The retired items' events (sunna#102) are folded no
  more (sunna#122): their rows stay as they were written.

  A stream written before run ids replays as the one run of N = 1: its
  start's run id is its key (the event's upcaster), and an end that names
  no run id ends the live run of its activity (sunna#169).
  """
  use Oneiroi.Projection, name: "sunna_work"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Store.HistoryReplay
  alias Oneiroi.Sunna.Store.Queue
  alias Oneiroi.Sunna.Store.{WorkActivityRuns, WorkLine, WorkRun, WorkSession}
  alias Oneiroi.Sunna.Work.Rest

  @doc "Operator replay of this writer's history for a household (sunna/queue#50)."
  def replay_history(h) do
    if Oneiroi.Gaia.household_members(h) == [],
      do: raise(ArgumentError, "a house queue is required")

    HistoryReplay.run(h, :work, &source?/1, &handle/2)
  end

  defp source?(%{stream_uuid: "work-" <> _}), do: true
  defp source?(_), do: false

  # A house queue activity's run on her line (sunna#86, #163): counted in
  # the day's runs at its claim, its own row among her live runs.
  fold(%Events.ActivityRunStarted{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:day_runs, fn repo, _ ->
      row = row_of(repo, e.id)
      {:ok, if(row && row.run_day == e.day, do: row.runs_on_day + 1, else: 1)}
    end)
    |> Multi.run(:act_runs, fn repo, _ ->
      repo.insert(%WorkActivityRuns{resident_id: e.id, act: e.act, runs: 1},
        on_conflict: [inc: [runs: 1]],
        conflict_target: [:resident_id, :act]
      )
    end)
    |> Multi.run(:run, fn repo, _ ->
      seq =
        repo.one(from(r in WorkRun, where: r.resident_id == ^e.id, select: max(r.seq))) || 0

      repo.insert(
        %WorkRun{
          resident_id: e.id,
          run_id: e.run_id || e.session_key,
          key: e.session_key,
          household: e.household,
          task: e.task,
          act: e.act,
          since: e.at,
          clock_at: e.at,
          state: "running",
          seq: seq + 1
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :run_id]
      )
    end)
    |> Multi.run(:queue, fn repo, %{day_runs: runs} ->
      upsert(repo, e.id, rested_reason: nil, rested_at: nil, run_day: e.day, runs_on_day: runs)
    end)
    |> running(e.id)
  end)

  fold(%Events.ActivityRunEnded{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:ended, fn repo, _ -> {:ok, ended(repo, e)} end)
    |> Multi.run(:delete, fn repo, %{ended: run} ->
      if run,
        do:
          {:ok,
           repo.delete_all(
             from(r in WorkRun, where: r.resident_id == ^e.id and r.run_id == ^run.run_id)
           )},
        else: {:ok, nil}
    end)
    |> Multi.run(:act_runs, fn repo, _ -> {:ok, act_runs(repo, e)} end)
    |> Multi.run(:queue, fn repo, %{ended: run} ->
      row = row_of(repo, e.id)

      upsert(
        repo,
        e.id,
        cut(e, run, row) ++
          given_back(e, row) ++
          if(e.stopped,
            do: [rested_reason: Rest.text(:stopped), rested_at: e.at] ++ stopped(e, run, row),
            else: []
          )
      )
    end)
    |> running(e.id)
  end)

  # Her task session (sunna#188): its row, and its claim's one-line
  # receipt in the task's history, hers, beside every other receipt the
  # witness reads there. Nothing goes to her chat.
  fold(%Events.WorkSessionOpened{} = e, metadata, fn multi ->
    multi
    |> Multi.insert(
      :work_session,
      %WorkSession{
        resident_id: e.id,
        session_key: e.session_key,
        space: e.space,
        task: e.task,
        act: e.act,
        opened_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :session_key]
    )
    |> session_receipt(e, metadata.event_number, e.act, "session claimed", nil)
  end)

  # A turn in the session ended (sunna/work#4): its instant, the latest
  # kept, and the pins it saw, for the next turn's summary.
  fold(%Events.WorkSessionTurnEnded{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :work_session_turn,
      from(s in WorkSession,
        where:
          s.resident_id == ^e.id and s.session_key == ^e.session_key and
            (is_nil(s.last_turn_ended_at) or s.last_turn_ended_at <= ^e.at)
      ),
      set: [last_turn_ended_at: e.at, pins_seen: e.pins]
    )
  end)

  # Released at the task's close (sunna#188): the row kept, ended, and the
  # release's receipt in the task's history.
  fold(%Events.WorkSessionReleased{} = e, metadata, fn multi ->
    multi
    |> Multi.update_all(
      :work_session,
      from(s in WorkSession,
        where:
          s.resident_id == ^e.id and s.session_key == ^e.session_key and is_nil(s.released_at)
      ),
      set: [released_at: e.at, released_reason: e.reason]
    )
    |> session_receipt(e, metadata.event_number, nil, "session released", e.reason)
  end)

  # A turn begun (brain#119): the run shows where it is.
  fold(%Events.ActivityRunTurned{} = e, _metadata, fn multi ->
    run(multi, e, turn: to_string(e.turn))
  end)

  # Paused by a stop on another run (sunna#165): its stale clock stops.
  fold(%Events.ActivityRunPaused{} = e, _metadata, fn multi ->
    run(multi, e, state: "paused", paused_at: e.at)
  end)

  fold(%Events.ActivityRunHeld{} = e, _metadata, fn multi ->
    run(multi, e, held_turn: to_string(e.turn))
  end)

  # Taken up by the resume (sunna#165): its stale clock starts again, and
  # a hold open at the pause goes on from the resume's instant: a fresh
  # hold baseline (sunna#186).
  fold(%Events.ActivityRunResumed{} = e, _metadata, fn multi ->
    multi
    |> run(e, state: "running", paused_at: nil, clock_at: e.at, held_seconds: 0)
    |> Multi.update_all(
      :rebased,
      from(r in WorkRun,
        where: r.resident_id == ^e.id and r.run_id == ^e.run_id and not is_nil(r.held_since)
      ),
      set: [held_since: e.at]
    )
    |> running(e.id)
  end)

  # Her yes to her witness reading her work sessions (sunna/work#3): when,
  # by whose hand (hers, or the platform recording a yes she gave), and
  # where she gave it.
  fold(%Events.WorkReadsAgreed{} = e, _metadata, fn multi ->
    queue(multi, e.id,
      reads_agreed_at: e.at,
      reads_agreed_by: to_string(e.actor.kind),
      reads_citation: e.citation
    )
  end)

  # Her N (sunna#265).
  fold(%Events.WorkParallelSet{} = e, _metadata, fn multi ->
    queue(multi, e.id, parallel: e.runs)
  end)

  # A bell her coder owes (sunna#218, #219), one a ref.
  fold(%Events.CoderNoticed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      {:coder_notice, e.ref},
      %Store.CoderNotice{
        resident_id: e.id,
        kind: e.kind,
        ref: e.ref,
        about: e.about,
        since: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :kind, :ref]
    )
  end)

  # Her Claude Code's caps (sunna#215).
  fold(%Events.ClaudeCodeCapsSet{} = e, _metadata, fn multi ->
    queue(multi, e.id, code_cap: e.code, docs_cap: e.docs)
  end)

  # A run's one hold (sunna#176, #186): opened, its quiet end or its
  # holds moved, and closed, its time added to the run's held time once,
  # at the close. The events name the activity, and a run holds its
  # activity alone.
  fold(%Events.QuietHoldOpened{} = e, _metadata, fn multi ->
    multi
    |> held(e, set: [held_since: e.at, held_until: e.until, holds: e.holds])
    |> running(e.id)
  end)

  fold(%Events.QuietHoldMoved{} = e, _metadata, fn multi ->
    multi |> held(e, set: [held_until: e.until, holds: e.holds]) |> running(e.id)
  end)

  fold(%Events.QuietHoldClosed{} = e, _metadata, fn multi ->
    multi
    |> held(e,
      set: [held_since: nil, held_until: nil, holds: []],
      inc: [held_seconds: e.held_seconds]
    )
    |> running(e.id)
  end)

  # The runs given back (sunna#53), each activity's with the day's (#101).
  fold(%Events.WorkRunsReset{} = e, _metadata, fn multi ->
    multi
    |> Multi.delete_all(:act_runs, from(r in WorkActivityRuns, where: r.resident_id == ^e.id))
    |> queue(e.id, runs_on_day: 0, rested_reason: nil, rested_at: nil)
  end)

  # One activity's runs given back (sunna#106).
  fold(%Events.ActivityRunsReset{} = e, _metadata, fn multi ->
    multi
    |> Multi.delete_all(
      :act_runs,
      from(r in WorkActivityRuns, where: r.resident_id == ^e.id and r.act == ^e.act)
    )
    |> queue(e.id, rested_reason: nil, rested_at: nil)
  end)

  # A new round of an activity (sunna#135): its count starts over, and
  # nothing else on the line changes (a rest stays a rest).
  fold(%Events.ActivityRunsRenewed{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :act_runs,
      from(r in WorkActivityRuns, where: r.resident_id == ^e.id and r.act == ^e.act)
    )
  end)

  # A stopped line taken up again (sunna#109): its stops are over
  # (brain#167); the runs it paused are taken up by their own events.
  fold(%Events.WorkResumed{} = e, _metadata, fn multi ->
    queue(multi, e.id, rested_reason: nil, rested_at: nil, stops: [])
  end)

  fold(%Events.WorkCareSkipped{} = e, _metadata, fn multi ->
    queue(multi, e.id, care_skipped_at: e.at, rested_reason: nil, rested_at: nil)
  end)

  fold(%Events.WorkRested{} = e, _metadata, fn multi ->
    queue(multi, e.id, rested_reason: e.reason, rested_at: e.at)
  end)

  # The run an end ends: by its run id, else (an end from before run ids)
  # the live run of its activity, the oldest.
  defp ended(repo, %{run_id: id} = e) when is_binary(id),
    do: repo.one(from(r in WorkRun, where: r.resident_id == ^e.id and r.run_id == ^id))

  defp ended(repo, e),
    do:
      repo.one(
        from(r in WorkRun,
          where: r.resident_id == ^e.id and r.act == ^e.act,
          order_by: [r.seq, r.since],
          limit: 1
        )
      )

  # One activity's count as a run ends (sunna#101, #172): from zero once
  # the activity moved; a run that never reached her gives back the run
  # its start counted and adds the platform's failure, if one ended it,
  # to the activity's failures; a run that reached her clears them.
  defp act_runs(repo, %{moved: true} = e),
    do:
      repo.delete_all(
        from(r in WorkActivityRuns, where: r.resident_id == ^e.id and r.act == ^e.act)
      )

  defp act_runs(repo, %{touched: false} = e) do
    failed = if is_binary(e.failure), do: 1, else: 0

    repo.update_all(
      from(r in WorkActivityRuns,
        where: r.resident_id == ^e.id and r.act == ^e.act,
        update: [
          set: [
            runs: fragment("GREATEST(? - 1, 0)", r.runs),
            failures: r.failures + ^failed,
            last_failure: fragment("COALESCE(?, ?)", ^e.failure, r.last_failure)
          ]
        ]
      ),
      []
    )
  end

  defp act_runs(repo, e),
    do:
      repo.update_all(
        from(r in WorkActivityRuns,
          where: r.resident_id == ^e.id and r.act == ^e.act,
          update: [set: [failures: 0, last_failure: nil]]
        ),
        []
      )

  # The day's run given back by a run that never reached her (sunna#172).
  defp given_back(%{touched: false}, %WorkLine{runs_on_day: n}) when is_integer(n) and n > 0,
    do: [runs_on_day: n - 1]

  defp given_back(_ended, _row), do: []

  # The run the check ended, kept until a run of hers ends on its own
  # (sunna#100): its activity, its conversation and since when it ran,
  # for the next run of that activity to be told. Each activity keeps its
  # own (sunna#164), so a cut of one is not lost to the cut of another; a
  # run ending on its own clears its activity's.
  defp cut(%{cut: true} = e, %WorkRun{} = run, row),
    do: [
      cut_act: e.act,
      cut_key: run.key,
      cut_since: run.since,
      cut_at: e.at,
      cuts:
        Map.put(cuts(row), cut_key(run.household, e.act), %{
          "key" => run.key,
          "since" => DateTime.to_iso8601(run.since),
          "at" => DateTime.to_iso8601(e.at)
        })
    ]

  defp cut(%{cut: true} = e, nil, _row),
    do: [cut_act: e.act, cut_key: nil, cut_since: nil, cut_at: e.at]

  defp cut(%{stopped: true}, _run, _row), do: []

  defp cut(e, run, row),
    do: [
      cut_act: nil,
      cut_key: nil,
      cut_since: nil,
      cut_at: nil,
      cuts: Map.delete(cuts(row), cut_key(run && run.household, e.act))
    ]

  defp cuts(%WorkLine{cuts: %{} = cuts}), do: cuts
  defp cuts(_row), do: %{}

  @doc false
  def cut_key(household, act), do: "#{household}/#{act}"

  # The run a stop ended (sunna#109), added to the stops resting her line
  # (brain#167): its activity, task, queue and conversation, and who.
  defp stopped(e, run, row) do
    stop = %{
      "run_id" => run && run.run_id,
      "key" => run && run.key,
      "act" => e.act,
      "task" => run && run.task,
      "household" => run && run.household,
      "by" => e.stopped_by,
      "at" => DateTime.to_iso8601(e.at)
    }

    [
      stopped_act: e.act,
      stopped_task: run && run.task,
      stopped_household: run && run.household,
      stopped_key: run && run.key,
      stopped_by: e.stopped_by,
      stops: stops(row) ++ [stop]
    ]
  end

  # Stops already resting the line: a later stop joins them; a line no
  # stop rests starts afresh.
  defp stops(%WorkLine{stops: [_ | _] = stops, rested_reason: reason}) do
    if Rest.stopped?(reason), do: stops, else: []
  end

  defp stops(_row), do: []

  defp run(multi, e, set) do
    Multi.update_all(
      multi,
      :run,
      from(r in WorkRun, where: r.resident_id == ^e.id and r.run_id == ^e.run_id),
      set: set
    )
  end

  # The line's single running run is the oldest live one (sunna#169), for
  # the views of before, its hold with it (sunna#176); nil when none
  # lives, the last run's held time kept until the next starts.
  defp running(multi, resident_id) do
    Multi.run(multi, :running, fn repo, _ ->
      oldest =
        repo.one(
          from(r in WorkRun,
            where: r.resident_id == ^resident_id,
            order_by: [r.seq, r.since],
            limit: 1
          )
        )

      upsert(repo, resident_id, mirror(oldest))
    end)
  end

  defp mirror(nil),
    do: [
      running_act: nil,
      running_task: nil,
      running_household: nil,
      running_key: nil,
      running_since: nil,
      held_since: nil,
      held_until: nil
    ]

  defp mirror(%WorkRun{} = run),
    do: [
      running_act: run.act,
      running_task: run.task,
      running_household: run.household,
      running_key: run.key,
      running_since: run.since,
      held_since: run.held_since,
      held_until: run.held_until,
      held_seconds: run.held_seconds || 0
    ]

  defp held(multi, e, updates) do
    Multi.update_all(
      multi,
      :held,
      from(r in WorkRun, where: r.resident_id == ^e.id and r.act == ^e.act),
      updates
    )
  end

  defp row_of(repo, id), do: repo.one(from(q in WorkLine, where: q.resident_id == ^id))

  defp queue(multi, resident_id, set),
    do: Multi.run(multi, :queue, fn repo, _ -> upsert(repo, resident_id, set) end)

  defp upsert(repo, resident_id, set) do
    repo.insert(struct(WorkLine, [resident_id: resident_id] ++ set),
      on_conflict: [set: set],
      conflict_target: [:resident_id]
    )
  end

  # A session's receipt in the task's history (sunna#188), as hers.
  defp session_receipt(multi, e, number, act, what, note) do
    Multi.insert(multi, {:history, what}, %Queue.History{
      event_number: number,
      ordinal: 0,
      household_id: e.space,
      act_id: act,
      task: e.task,
      what: what,
      note: note,
      actor_kind: "resident",
      actor_id: e.id,
      at: e.at
    })
  end
end
