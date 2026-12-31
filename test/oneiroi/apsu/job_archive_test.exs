defmodule Oneiroi.Apsu.JobArchiveTest do
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.JobArchiveWorker
  alias Oneiroi.Config
  alias Oneiroi.Scope

  # apsu#103: finished jobs past the retention move to the archive, which
  # keeps no arguments; every other job stays where it is. Archive rows
  # whose job finished longer ago than the retention and the archive's
  # days together are deleted.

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

  test "thirty days in the job table, sixty more in the archive, by default" do
    assert Config.fetch!(:apsu, :job_retention_days) == 30
    assert Config.fetch!(:apsu, :job_archive_days) == 60
  end

  test "a job finished 31 days ago is archived, one finished 29 days ago stays", %{now: now} do
    days_ago = &DateTime.add(now, -&1 * 86_400)
    past = job("completed", days_ago.(31), completed_at: days_ago.(31))
    within = job("completed", days_ago.(29), completed_at: days_ago.(29))

    unfinished =
      for state <- ~w(available scheduled executing retryable),
          do: job(state, days_ago.(31), completed_at: days_ago.(31))

    _ = JobArchiveWorker.archive(now)

    assert Enum.sort(ids_in_jobs([past, within | unfinished])) ==
             Enum.sort([within | unfinished])

    assert Enum.map(archived([past, within | unfinished]), & &1.job_id) == [past]
  end

  test "an archive row whose job finished 91 days ago is deleted, one 89 days ago kept, counted from its finish",
       %{now: now} do
    days_ago = &DateTime.add(now, -&1 * 86_400)
    # Archived just now, finished long ago: the finish decides.
    gone = archive_row(days_ago.(91))
    kept = archive_row(days_ago.(89))
    young = archive_row(days_ago.(31))
    unfinished = job("executing", days_ago.(120), completed_at: days_ago.(120))

    assert JobArchiveWorker.prune(now) >= 1
    assert Enum.map(archived([gone, kept, young]), & &1.job_id) == Enum.sort([kept, young])
    assert ids_in_jobs([unfinished]) == [unfinished]
  end

  test "the archive's deletion moves whole batches up to its bound, and the next takes the rest",
       %{now: now} do
    old = DateTime.add(now, -91 * 86_400)
    ids = for _ <- 1..5, do: archive_row(old)

    assert JobArchiveWorker.prune(now, 2, 2) == 4
    assert length(archived(ids)) == 1
    assert JobArchiveWorker.prune(now, 2, 2) == 1
    assert JobArchiveWorker.prune(now, 2, 2) == 0
    assert archived(ids) == []
  end

  test "the worker's run archives and prunes in one pass", %{now: now} do
    days_ago = &DateTime.add(now, -&1 * 86_400)
    moved = job("completed", days_ago.(31), completed_at: days_ago.(31))
    gone = archive_row(days_ago.(91))

    :ok = Clock.Fake.put(now)
    assert :ok = JobArchiveWorker.run(%{})
    assert ids_in_jobs([moved]) == []
    assert Enum.map(archived([moved, gone]), & &1.job_id) == [moved]
  end

  # An archive row of a job that left Oban's table long ago, as the pass
  # wrote it; ids past any the job table's sequence reaches here.
  defp archive_row(finished) do
    id = 1_000_000_000_000 + System.unique_integer([:positive, :monotonic])
    at = DateTime.to_naive(finished)

    {1, _} =
      Scope.platform(fn ->
        Repo.insert_all("apsu_job_archive", [
          %{
            job_id: id,
            worker: "Oneiroi.Apsu.SpanPruneWorker",
            queue: "apsu_spans",
            state: "completed",
            attempt: 1,
            max_attempts: 20,
            inserted_at: at,
            attempted_at: at,
            finished_at: at,
            error_count: 0
          }
        ])
      end)

    id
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
