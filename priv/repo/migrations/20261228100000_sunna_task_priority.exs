defmodule Oneiroi.Repo.Migrations.SunnaTaskPriority do
  use Ecto.Migration

  # A task's one priority, 1 to 5 or none (sunna/queue#16), and the
  # house's record of which open tasks a resident herself scheduled, so
  # she may take back her own scheduling (sunna/backlog#5).
  def change do
    alter table(:sunna_queue_task) do
      add(:priority, :integer)
    end

    alter table(:sunna_queue_state) do
      add(:scheduled, :map, null: false, default: %{})
    end
  end
end
