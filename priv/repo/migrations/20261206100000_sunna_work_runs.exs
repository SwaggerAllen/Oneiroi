defmodule Oneiroi.Repo.Migrations.SunnaWorkRuns do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her live work runs, each its own (sunna#162, #163, #169): by run id,
  # which is the run's conversation key, with its queue's key, task and
  # activity, since when it runs, whether it is paused (sunna#165), when
  # its stale clock starts (its start, or its resume), its last turn and
  # the turn it waits to take while paused. `sunna_work_queue`'s
  # `running_*` stay, the oldest live run, for the clients of before.
  def up do
    projection :sunna_work_runs, scope: :resident do
      add(:run_id, :string, null: false)
      add(:key, :string, null: false)
      add(:household, :binary_id)
      add(:task, :integer)
      add(:act, :text, null: false)
      add(:since, :utc_datetime_usec, null: false)
      add(:clock_at, :utc_datetime_usec, null: false)
      add(:state, :string, null: false, default: "running")
      add(:paused_at, :utc_datetime_usec)
      add(:turn, :text)
      add(:held_turn, :text)
      add(:seq, :bigint, null: false, default: 0)
    end

    create(unique_index(:sunna_work_runs, [:resident_id, :run_id]))
    create(index(:sunna_work_runs, [:resident_id, :seq]))

    # Her N (sunna#162), the stops that rest her line with their runs
    # (brain#167), and each activity's last cut run (sunna#100, #164).
    alter table(:sunna_work_queue) do
      add(:parallel, :integer, null: false, default: 1)
      add(:stops, {:array, :map}, null: false, default: [])
      add(:cuts, :map, null: false, default: %{})
    end

    # The household's M (sunna#162, #179): its witness's; null is unset.
    alter table(:sunna_queue_state) do
      add(:work_runs, :integer)
    end

    # Seeded from the line as it stands (conventions §16), never by
    # replaying the log: the one running run of each line is its one live
    # run, its run id its conversation key (sunna#169).
    execute("""
    INSERT INTO sunna_work_runs
      (resident_id, run_id, key, household, task, act, since, clock_at, state, seq)
    SELECT resident_id, running_key, running_key, running_household, running_task,
           running_act, running_since, running_since, 'running', 1
      FROM sunna_work_queue
     WHERE running_act IS NOT NULL AND running_key IS NOT NULL AND running_since IS NOT NULL
    """)

    # A line a stop rests keeps its one stopped run as the stop's entry.
    execute("""
    UPDATE sunna_work_queue
       SET stops = ARRAY[jsonb_build_object(
             'run_id', stopped_key, 'key', stopped_key, 'act', stopped_act,
             'task', stopped_task, 'household', stopped_household,
             'by', stopped_by, 'at', rested_at)]
     WHERE stopped_act IS NOT NULL AND rested_reason LIKE 'stopped:%'
    """)
  end

  def down do
    drop(table(:sunna_work_runs))

    alter table(:sunna_work_queue) do
      remove(:parallel)
      remove(:stops)
      remove(:cuts)
    end

    alter table(:sunna_queue_state) do
      remove(:work_runs)
    end
  end
end
