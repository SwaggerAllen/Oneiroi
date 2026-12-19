defmodule Oneiroi.Repo.Migrations.BrainSurfaceSnapshot do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :brain_surface_snapshot, scope: :platform do
      add(:digest, :text, primary_key: true)
      add(:definitions, :map, null: false)
      add(:first_seen_at, :utc_datetime_usec, null: false)
    end
  end
end
