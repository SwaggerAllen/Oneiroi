defmodule Oneiroi.Repo.Migrations.BrainSurface do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :brain_surface, scope: :resident do
      add(:state, :map, null: false)
    end

    create(unique_index(:brain_surface, [:resident_id]))

    projection :brain_surface_event, scope: :resident do
      add(:number, :integer, null: false)
      add(:data, :map, null: false)
    end

    create(unique_index(:brain_surface_event, [:resident_id, :number]))

    projection :brain_surface_week, scope: :resident do
      add(:week, :date, null: false)
      add(:kind, :text, null: false)
      add(:data, :map, null: false)
    end

    create(unique_index(:brain_surface_week, [:resident_id, :week, :kind]))

    projection :brain_surface_counted, scope: :resident do
      add(:marker, :text, null: false)
      add(:week, :date, null: false)
    end

    create(unique_index(:brain_surface_counted, [:resident_id, :marker]))
  end
end
