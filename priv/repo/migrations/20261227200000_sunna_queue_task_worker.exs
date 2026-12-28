defmodule Oneiroi.Repo.Migrations.SunnaQueueTaskWorker do
  use Ecto.Migration

  # A task's worker under her coder (sunna/coder#3), on its task's row:
  # the coder's resident, the conversation holding it and its title, its
  # state (`working`, `lost` once its conversation ended, `released`
  # once the task closed), when it started, the step that started it and
  # how many times the task's worker was replaced.
  def change do
    alter table(:sunna_queue_task) do
      add(:worker_resident_id, :text)
      add(:worker_session_key, :text)
      add(:worker_title, :text)
      add(:worker_state, :text)
      add(:worker_started_at, :utc_datetime_usec)
      add(:worker_act, :text)
      add(:worker_replaced, :integer, null: false, default: 0)
    end

    create(
      index(:sunna_queue_task, [:worker_session_key], where: "worker_session_key IS NOT NULL")
    )
  end
end
