defmodule Oneiroi.Repo.Migrations.SunnaActivitySurfaceAdditions do
  use Ecto.Migration

  def change do
    alter table(:sunna_queue_activity) do
      add(:surface_additions, {:array, :string}, null: false, default: [])
      add(:surface_additions_by, :string)
    end
  end
end
