defmodule Oneiroi.Repo.Migrations.SunnaSessionTasks do
  use Ecto.Migration

  # A delegated session's task (sunna#264): what was fired, frozen, and
  # its record's entries, turns and ends (seshat#194).
  def change do
    alter(table(:sunna_queue_task), do: add(:session, :map))
  end
end
