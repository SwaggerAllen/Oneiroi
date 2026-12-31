defmodule Oneiroi.Repo.Migrations.SunnaTaskProjectMove do
  use Ecto.Migration

  def change do
    alter table(:sunna_queue_task) do
      add(:project_move, :map)
    end
  end
end
