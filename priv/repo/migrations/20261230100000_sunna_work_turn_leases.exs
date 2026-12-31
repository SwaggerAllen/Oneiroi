defmodule Oneiroi.Repo.Migrations.SunnaWorkTurnLeases do
  use Ecto.Migration
  import Oneiroi.Migration

  # A running work turn's lease on its step (sunna/work#13): one row a step,
  # its household and activity, naming the run, the turn and the turn's
  # ref that hold it and when it runs out, on the database's own clock;
  # `stop_asked` once the check, past the stale bound, asks the turn to
  # stop. It records no history: a row goes when its turn ends, and an
  # expired one is taken over by the next start or swept by the check.
  def change do
    projection :sunna_work_turn_leases, scope: :resident do
      add(:household, :binary_id, null: false)
      add(:act, :text, null: false)
      add(:run_id, :text, null: false)
      add(:turn, :text, null: false)
      add(:turn_ref, :text, null: false)
      add(:stop_asked, :boolean, null: false, default: false)
      add(:taken_at, :utc_datetime_usec, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:sunna_work_turn_leases, [:household, :act]))
    create(unique_index(:sunna_work_turn_leases, [:turn_ref]))
    create(index(:sunna_work_turn_leases, [:resident_id, :run_id]))
  end
end
