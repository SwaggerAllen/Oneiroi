defmodule Oneiroi.Repo.Migrations.SunnaSlotSurfaceAdditions do
  use Ecto.Migration

  def change do
    alter table(:sunna_schedule) do
      add(:free_time_surface_additions, :map, null: false, default: %{})
    end

    alter table(:sunna_free_time_once) do
      add(:surface_additions, {:array, :string}, null: false, default: [])
    end
  end
end
