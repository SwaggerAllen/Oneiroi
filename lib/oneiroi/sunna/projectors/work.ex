defmodule Oneiroi.Sunna.Projectors.Work do
  @moduledoc """
  Folds the work streams (sunna#33) into one row of the line's state and
  her runs of each activity, a run's quiet hold and held time with them
  (sunna#176). The retired items' events (sunna#102) are folded no more
  (sunna#122): their rows stay as they were written.
  """
  use Oneiroi.Projection, name: "sunna_work"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Store.{WorkActivityRuns, WorkLine}
  alias Oneiroi.Sunna.WorkRest

  # A house queue activity's run on her line (sunna#86): counted in the
  # day's runs, the loop's record naming the activity.
  fold(%Events.ActivityRunStarted{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:day_runs, fn repo, _ ->
      row = repo.one(from(q in WorkLine, where: q.resident_id == ^e.id))
      {:ok, if(row && row.run_day == e.day, do: row.runs_on_day + 1, else: 1)}
    end)
    |> Multi.run(:act_runs, fn repo, _ ->
      repo.insert(%WorkActivityRuns{resident_id: e.id, act: e.act, runs: 1},
        on_conflict: [inc: [runs: 1]],
        conflict_target: [:resident_id, :act]
      )
    end)
    |> Multi.run(:queue, fn repo, %{day_runs: runs} ->
      upsert(repo, e.id,
        running_act: e.act,
        running_task: e.task,
        running_household: e.household,
        running_key: e.session_key,
        running_since: e.at,
        rested_reason: nil,
        rested_at: nil,
        run_day: e.day,
        runs_on_day: runs,
        held_since: nil,
        held_until: nil,
        held_seconds: 0
      )
    end)
  end)

  fold(%Events.ActivityRunEnded{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:cut, fn repo, _ ->
      row = repo.one(from(q in WorkLine, where: q.resident_id == ^e.id))
      {:ok, cut(e, row)}
    end)
    |> Multi.run(:act_runs, fn repo, _ -> {:ok, act_runs(repo, e)} end)
    |> Multi.run(:queue, fn repo, %{cut: cut} ->
      upsert(
        repo,
        e.id,
        [
          running_act: nil,
          running_task: nil,
          running_household: nil,
          running_key: nil,
          running_since: nil,
          held_since: nil,
          held_until: nil
        ] ++
          cut ++
          given_back(e, row_of(repo, e.id)) ++
          if(e.stopped,
            do:
              [rested_reason: WorkRest.text(:stopped), rested_at: e.at] ++
                stopped(e, row_of(repo, e.id)),
            else: []
          )
      )
    end)
  end)

  # A run's quiet hold (sunna#176): opened, its end moved, and closed,
  # its time added to the run's held time once, at the close.
  fold(%Events.QuietHoldOpened{} = e, _metadata, fn multi ->
    queue(multi, e.id, held_since: e.at, held_until: e.until)
  end)

  fold(%Events.QuietHoldMoved{} = e, _metadata, fn multi ->
    queue(multi, e.id, held_until: e.until)
  end)

  fold(%Events.QuietHoldClosed{} = e, _metadata, fn multi ->
    Multi.run(multi, :queue, fn repo, _ ->
      upsert(repo, e.id,
        held_since: nil,
        held_until: nil,
        held_seconds: held_seconds(row_of(repo, e.id)) + e.held_seconds
      )
    end)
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

  # A stopped line taken up again (sunna#109).
  fold(%Events.WorkResumed{} = e, _metadata, fn multi ->
    queue(multi, e.id, rested_reason: nil, rested_at: nil)
  end)

  fold(%Events.WorkCareSkipped{} = e, _metadata, fn multi ->
    queue(multi, e.id, care_skipped_at: e.at, rested_reason: nil, rested_at: nil)
  end)

  fold(%Events.WorkRested{} = e, _metadata, fn multi ->
    queue(multi, e.id, rested_reason: e.reason, rested_at: e.at)
  end)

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
  # for the next run of that activity to be told.
  defp cut(%{cut: true} = e, %WorkLine{} = row),
    do: [cut_act: e.act, cut_key: row.running_key, cut_since: row.running_since, cut_at: e.at]

  defp cut(_ended, _row), do: [cut_act: nil, cut_key: nil, cut_since: nil, cut_at: nil]

  # The run a stop ended (sunna#109), read off the line before the end
  # clears it: its activity, task, household and conversation, and who.
  defp stopped(e, %WorkLine{} = row),
    do: [
      stopped_act: e.act,
      stopped_task: row.running_task,
      stopped_household: row.running_household,
      stopped_key: row.running_key,
      stopped_by: e.stopped_by
    ]

  defp stopped(e, nil), do: [stopped_act: e.act, stopped_by: e.stopped_by]

  defp held_seconds(%WorkLine{held_seconds: held}) when is_integer(held), do: held
  defp held_seconds(_row), do: 0

  defp row_of(repo, id), do: repo.one(from(q in WorkLine, where: q.resident_id == ^id))

  defp queue(multi, resident_id, set),
    do: Multi.run(multi, :queue, fn repo, _ -> upsert(repo, resident_id, set) end)

  defp upsert(repo, resident_id, set) do
    repo.insert(struct(WorkLine, [resident_id: resident_id] ++ set),
      on_conflict: [set: set],
      conflict_target: [:resident_id]
    )
  end
end
