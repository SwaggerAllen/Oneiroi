defmodule Oneiroi.Repo.Migrations.SunnaQueueTaskWait do
  use Ecto.Migration
  import Oneiroi.Migration

  # A task waiting on whole tasks (sunna#144): one row a wait, with its
  # reason, who set it and when. Nothing to backfill: no wait existed
  # before.
  def change do
    projection :sunna_queue_task_wait, scope: :platform do
      add(:household_id, :binary_id, primary_key: true)
      add(:task, :integer, primary_key: true)
      add(:waits_on, :integer, primary_key: true)
      add(:reason, :text)
      add(:set_by, :text)
      add(:set_at, :utc_datetime_usec)
    end
  end
end
