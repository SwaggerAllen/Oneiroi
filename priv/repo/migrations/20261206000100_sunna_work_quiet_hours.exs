defmodule Oneiroi.Repo.Migrations.SunnaWorkQuietHours do
  use Ecto.Migration

  # Work in quiet hours (sunna#173): her setting, on or held, on her
  # schedule's row. Nil reads held, so a resident made after this deploy
  # starts held; every resident existing at it reads on, whether or not
  # her schedule had a row yet, so the deploy changes no resident's line.
  # Seeded once from the residents' table, never by replaying the log
  # (conventions §16): the fold (`sunna_schedules`) is already caught up,
  # and no subscription is new.
  #
  # A run's quiet hold (sunna#176): when the hold began and the end it
  # computed, and the run's held time, which the stale bound subtracts.
  # Nothing to backfill: no run was held before.
  def up do
    alter table(:sunna_schedule) do
      add(:work_in_quiet_hours, :text)
    end

    alter table(:sunna_work_queue) do
      add(:held_since, :utc_datetime_usec)
      add(:held_until, :utc_datetime_usec)
      add(:held_seconds, :bigint, null: false, default: 0)
    end

    # Under the platform scope, as every cross-tenant write is.
    execute("SET LOCAL oneiroi.scope = 'platform'")
    execute(backfill())
  end

  @doc false
  def backfill,
    do: """
    INSERT INTO sunna_schedule (resident_id, work_in_quiet_hours)
    SELECT resident_id, 'on' FROM agathos_daimon_resident
    ON CONFLICT (resident_id) DO UPDATE SET work_in_quiet_hours = 'on'
    """

  def down do
    alter table(:sunna_work_queue) do
      remove(:held_since)
      remove(:held_until)
      remove(:held_seconds)
    end

    alter table(:sunna_schedule) do
      remove(:work_in_quiet_hours)
    end
  end
end
