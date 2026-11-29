defmodule Oneiroi.Repo.Migrations.SunnaQueueTaskArchived do
  use Ecto.Migration

  # A task archived as made by mistake (sunna#120): out of the backlog,
  # what finished and the task lists while the column is set.
  def change do
    alter table(:sunna_queue_task) do
      add(:archived_at, :utc_datetime_usec)
    end
  end
end
