defmodule Oneiroi.Repo.Migrations.SunnaTaskRound do
  use Ecto.Migration
  import Oneiroi.Migration

  # A thread's round in a task's threads and its mention chain
  # (seshat/turns#2, seshat/turns#3): one row a thread, the platform's,
  # holding the round running there (or the last one, ended) and how many
  # turns sessions have traded there by mentions since a person last
  # posted. Kept so a restart loses no round.
  def up do
    projection :sunna_task_round, scope: :platform do
      add(:household_id, :binary_id, primary_key: true)
      add(:thread, :text, primary_key: true)
      add(:task, :integer)
      add(:round_id, :text)
      add(:pass, :integer, null: false, default: 0)
      add(:order, {:array, :text}, null: false, default: [])
      add(:queue, {:array, :text}, null: false, default: [])
      add(:current, :text)
      add(:posted, :boolean, null: false, default: false)
      add(:by, :text)
      add(:reply, :integer)
      add(:replies, {:array, :integer}, null: false, default: [])
      add(:doc, :text)
      add(:written_against, :text)
      add(:started_at, :utc_datetime_usec)
      add(:ended_at, :utc_datetime_usec)
      add(:ended_reason, :text)
      add(:chain, :integer, null: false, default: 0)
      add(:updated_at, :utc_datetime_usec)
    end

    create(index(:sunna_task_round, [:round_id]))
    create(index(:sunna_task_round, [:household_id, :task]))
  end

  def down do
    drop(table(:sunna_task_round))
  end
end
