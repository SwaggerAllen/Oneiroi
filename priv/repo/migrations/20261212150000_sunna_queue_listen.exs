defmodule Oneiroi.Repo.Migrations.SunnaQueueListen do
  use Ecto.Migration
  import Oneiroi.Migration

  # A step's listens (sunna#216): one row a listen, its step, what it
  # waits for, when it began, its deadline and its one end. Open while
  # `ended_at` is nil; the sweep reads the open ones past their deadline.
  # The queue's own, read under the platform scope as its other rows are.
  def up do
    projection :sunna_queue_listen, scope: :platform do
      add(:household_id, :binary_id, null: false)
      add(:listen_id, :string, null: false)
      add(:task, :integer, null: false)
      add(:act_id, :string, null: false)
      add(:resident_id, :binary_id, null: false)
      add(:events, {:array, :map}, null: false, default: [])
      add(:started_at, :utc_datetime_usec, null: false)
      add(:deadline_at, :utc_datetime_usec, null: false)
      add(:ended_at, :utc_datetime_usec)
      add(:cause, :text)
      add(:letter, :integer)
    end

    create(unique_index(:sunna_queue_listen, [:household_id, :listen_id]))
    create(index(:sunna_queue_listen, [:household_id, :act_id]))
    create(index(:sunna_queue_listen, [:resident_id, :ended_at]))
    create(index(:sunna_queue_listen, [:deadline_at], where: "ended_at IS NULL"))
  end

  def down do
    drop(table(:sunna_queue_listen))
  end
end
