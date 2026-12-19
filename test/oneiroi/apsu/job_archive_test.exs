defmodule Oneiroi.Apsu.JobArchiveTest do
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.JobArchiveWorker
  alias Oneiroi.Config
  alias Oneiroi.Scope

  # apsu#74: finished jobs past the retention move to the archive, which
  # keeps no arguments; every other job stays where it is.

  @words "her private words"

  setup do
    now = DateTime.utc_now()
    days = Config.fetch!(:apsu, :job_retention_days)
    %{now: now, old: DateTime.add(now, -(days + 1) * 86_400), recent: DateTime.add(now, -86_400)}
  end

  test "the archive pass runs every ten minutes, from the crontab" do
    plugins = Keyword.fetch!(Apsu.oban_config(), :plugins)
    {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)
    assert {"*/10 * * * *", JobArchiveWorker} in Keyword.fetch!(opts, :crontab)
  end

  test "moves only finished jobs past the retention, keeps no args, and a second pass moves nothing",
       %{now: now, old: old, recent: recent} do
    long = String.duplicate("e", 900)

    completed =
      job("completed", old,
        completed_at: old,
        attempt: 2,
        errors: [
          %{"attempt" => 1, "at" => old, "error" => "first"},
          %{"attempt" => 2, "at" => old, "error" => long}
        ]
      )

    cancelled = job("cancelled", old, cancelled_at: old)

    discarded =
      job("discarded", old,
        discarded_at: old,
        errors: [%{"attempt" => 1, "at" => old, "error" => "gave up"}]
      )

    young = job("completed", recent, completed_at: recent)

    # The state alone decides: a live job is never touched, whatever its
    # instants say.
    live =
      for state <- ~w(available scheduled executing retryable),
          do: job(state, old, completed_at: old, cancelled_at: old, discarded_at: old)

    moved = JobArchiveWorker.archive(now)
    assert moved >= 3

    remaining = ids_in_jobs([completed, cancelled, discarded, young | live])
    assert Enum.sort(remaining) == Enum.sort([young | live])

    rows = archived([completed, cancelled, discarded, young | live])
    assert Enum.map(rows, & &1.job_id) == Enum.sort([completed, cancelled, discarded])

    by_id = Map.new(rows, &{&1.job_id, &1})
    c = by_id[completed]
    assert c.worker == "Oneiroi.Apsu.SpanPruneWorker"
    assert c.queue == "apsu_spans"
    assert c.state == "completed"
    assert c.attempt == 2
    assert c.max_attempts == 20
    assert c.error_count == 2
    assert c.last_error == String.duplicate("e", 500)
    assert_close(c.inserted_at, old)
    assert_close(c.attempted_at, old)
    assert_close(c.finished_at, old)

    assert %{state: "cancelled", error_count: 0, last_error: nil} = by_id[cancelled]
    assert_close(by_id[cancelled].finished_at, old)
    assert %{state: "discarded", error_count: 1, last_error: "gave up"} = by_id[discarded]
    assert_close(by_id[discarded].finished_at, old)

    # No args, no meta: neither a column nor a word of them.
    refute "args" in archive_columns()
    refute "meta" in archive_columns()
    refute inspect(rows) =~ @words

    # Idempotent: a second pass finds nothing of these and archives none twice.
    _ = JobArchiveWorker.archive(now)
    assert archived([completed, cancelled, discarded]) == rows
    assert Enum.sort(ids_in_jobs([young | live])) == Enum.sort([young | live])
  end

  test "a pass moves whole batches up to its bound, and the next takes the rest", %{
    now: now,
    old: old
  } do
    ids = for _ <- 1..5, do: job("completed", old, completed_at: old)

    assert JobArchiveWorker.archive(now, 2, 2) == 4
    assert length(ids_in_jobs(ids)) == 1
    assert length(archived(ids)) == 4

    assert JobArchiveWorker.archive(now, 2, 2) == 1
    assert JobArchiveWorker.archive(now, 2, 2) == 0
    assert ids_in_jobs(ids) == []
    assert Enum.map(archived(ids), & &1.job_id) == Enum.sort(ids)
  end

  defp job(state, at, fields) do
    row =
      Map.merge(
        %{
          state: state,
          queue: "apsu_spans",
          worker: "Oneiroi.Apsu.SpanPruneWorker",
          args: %{"note" => @words},
          meta: %{"about" => @words},
          errors: [],
          attempt: 1,
          max_attempts: 20,
          inserted_at: at,
          scheduled_at: at,
          attempted_at: at
        },
        Map.new(fields)
      )

    {1, [%{id: id}]} =
      Scope.platform(fn -> Repo.insert_all(Oban.Job, [row], returning: [:id]) end)

    id
  end

  defp ids_in_jobs(ids),
    do: Scope.platform(fn -> Repo.all(from(j in Oban.Job, where: j.id in ^ids, select: j.id)) end)

  defp archived(ids) do
    Scope.platform(fn ->
      Repo.all(
        from(a in "apsu_job_archive",
          where: a.job_id in ^ids,
          order_by: a.job_id,
          select: %{
            job_id: a.job_id,
            worker: a.worker,
            queue: a.queue,
            state: a.state,
            attempt: a.attempt,
            max_attempts: a.max_attempts,
            inserted_at: a.inserted_at,
            attempted_at: a.attempted_at,
            finished_at: a.finished_at,
            error_count: a.error_count,
            last_error: a.last_error
          }
        )
      )
    end)
  end

  defp archive_columns do
    %{rows: rows} =
      Repo.query!(
        "SELECT column_name FROM information_schema.columns WHERE table_name = 'apsu_job_archive'"
      )

    List.flatten(rows)
  end

  defp assert_close(%NaiveDateTime{} = got, %DateTime{} = want),
    do: assert(abs(NaiveDateTime.diff(got, DateTime.to_naive(want), :millisecond)) < 1)
end
