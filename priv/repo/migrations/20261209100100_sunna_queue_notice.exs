defmodule Oneiroi.Repo.Migrations.SunnaQueueNotice do
  use Ecto.Migration
  import Oneiroi.Migration

  # A witness's wakes on a task (sunna#189, #190; brain#174): a person's
  # post in its threads, or a platform line that concerns him, while he
  # can act on it now. Each a pushed notice on his bell, never counted;
  # one row a witness and post or line. The queue's own, read under the
  # platform scope as its other rows are.
  def up do
    projection :sunna_queue_notice, scope: :platform do
      add(:household_id, :binary_id, null: false)
      add(:task, :integer, null: false)
      add(:account_id, :binary_id, null: false)
      add(:ref, :string, null: false)
      add(:kind, :string, null: false)
      add(:about, :map, null: false, default: %{})
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:sunna_queue_notice, [:household_id, :task, :account_id, :ref]))
    create(index(:sunna_queue_notice, [:household_id, :account_id, :at]))
  end

  def down do
    drop(table(:sunna_queue_notice))
  end
end
