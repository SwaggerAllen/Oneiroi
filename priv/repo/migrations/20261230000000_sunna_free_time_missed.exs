defmodule Oneiroi.Repo.Migrations.SunnaFreeTimeMissed do
  use Ecto.Migration
  import Oneiroi.Migration

  # A free-time slot that never ran (sunna/free_time#3): a missed row is a
  # run row with `noticed_at` set; the standing list's history, a row a
  # list with the instant it came into force, so the tick offers only
  # slots owed when they were due; and `schedulable_since` on the
  # resident, so time paused or not yet formed is never counted
  # (agathos-daimon#82).
  #
  # Both starting points are this release's own instant, and one
  # transaction's `now()`: every existing resident is schedulable from it,
  # and each who has set a list has it in force from it. Nothing due
  # before is ever recorded, so no earlier history is needed. Seeded once
  # from the tables that hold the state, never by replaying the log
  # (conventions §16): the folds (`sunna_schedules`, the residents) are
  # already caught up, and no subscription is new.
  def up do
    alter table(:sunna_free_time_run) do
      add(:noticed_at, :utc_datetime_usec)
    end

    projection :sunna_free_time_list, scope: :resident do
      add(:from_at, :utc_datetime_usec, null: false)
      add(:times, {:array, :text}, null: false)
    end

    create(unique_index(:sunna_free_time_list, [:resident_id, :from_at]))

    alter table(:agathos_daimon_resident) do
      add(:schedulable_since, :utc_datetime_usec)
    end

    # Under the platform scope, as every cross-tenant write is.
    execute("SET LOCAL oneiroi.scope = 'platform'")
    execute(lists())
    execute(schedulable())
  end

  # `at` is the SQL for the release's instant: `now()`, the
  # transaction's own, unless a test names one.
  @doc false
  def lists(at \\ "now()"),
    do: """
    INSERT INTO sunna_free_time_list (resident_id, from_at, times)
    SELECT resident_id, #{at},
           CASE WHEN cardinality(free_times) > 0 THEN free_times ELSE ARRAY[free_time] END
    FROM sunna_schedule
    WHERE cardinality(free_times) > 0 OR free_time IS NOT NULL
    ON CONFLICT (resident_id, from_at) DO NOTHING
    """

  @doc false
  def schedulable(at \\ "now()"),
    do: "UPDATE agathos_daimon_resident SET schedulable_since = #{at}"

  def down do
    alter table(:agathos_daimon_resident) do
      remove(:schedulable_since)
    end

    drop(table(:sunna_free_time_list))

    alter table(:sunna_free_time_run) do
      remove(:noticed_at)
    end
  end
end
