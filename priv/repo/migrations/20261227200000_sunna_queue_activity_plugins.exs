defmodule Oneiroi.Repo.Migrations.SunnaQueueActivityPlugins do
  use Ecto.Migration

  # Activity plugins (sunna/queue#26, #27, #34, #36): each activity's
  # plugin (`key@version`) and its frozen settings; a task's timing and
  # what opened it when no person did; the household's enabled plugins.
  def change do
    alter table(:sunna_queue_activity) do
      add(:plugin, :string)
      add(:settings, :map)
    end

    alter table(:sunna_queue_task) do
      add(:timing, :map)
      add(:opened_from, :map)
    end

    alter table(:sunna_queue_state) do
      add(:plugins, :map)
    end
  end
end
