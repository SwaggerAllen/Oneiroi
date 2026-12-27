defmodule Oneiroi.Repo.Migrations.SunnaQueueTriage do
  use Ecto.Migration

  # Triage for agent-filed tasks (sunna/queue#5 to #14): a task's triage
  # state, its filing and its decision; the steps a filing holds and the
  # closes held; the work a fold leaves owed; a source's spin-off waits.
  def change do
    alter table(:sunna_queue_task) do
      add(:triage, :text)
      add(:filing, :map)
      add(:triage_decision, :map)
      add(:triage_decided_at, :utc_datetime_usec)
      add(:owes, :map)
    end

    alter table(:sunna_queue_activity) do
      add(:held_by, {:array, :integer}, default: [])
      add(:held_close, :map)
      add(:fold_lines, {:array, :text}, default: [])
    end

    alter table(:sunna_queue_task_wait) do
      add(:spin_off, :boolean, default: false)
    end

    create(index(:sunna_queue_task, [:household_id, :triage]))
  end
end
