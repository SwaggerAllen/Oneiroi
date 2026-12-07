defmodule Oneiroi.Repo.Migrations.SunnaWorkRunQuietHolds do
  use Ecto.Migration

  # Each live run's own quiet hold (sunna#176 with sunna#163): when it
  # began, the end it computed, and the run's held time, which the stale
  # bound subtracts. The line keeps its oldest run's, as it keeps
  # `running_*`. Seeded from the line as it stands (conventions §16),
  # never by replaying the log: a line's hold is its one running run's.
  def up do
    alter table(:sunna_work_runs) do
      add(:held_since, :utc_datetime_usec)
      add(:held_until, :utc_datetime_usec)
      add(:held_seconds, :bigint, null: false, default: 0)
    end

    execute("SET LOCAL oneiroi.scope = 'platform'")

    execute("""
    UPDATE sunna_work_runs r
       SET held_since = q.held_since, held_until = q.held_until, held_seconds = q.held_seconds
      FROM sunna_work_queue q
     WHERE q.resident_id = r.resident_id AND q.running_key = r.run_id
    """)
  end

  def down do
    alter table(:sunna_work_runs) do
      remove(:held_since)
      remove(:held_until)
      remove(:held_seconds)
    end
  end
end
