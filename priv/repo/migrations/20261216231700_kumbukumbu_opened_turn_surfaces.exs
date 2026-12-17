defmodule Oneiroi.Repo.Migrations.KumbukumbuOpenedTurnSurfaces do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :kumbukumbu_turn_surface, scope: :resident do
      add(:session_key, :string, null: false)
      add(:turn_ref, :string, null: false)
      add(:kind, :string, null: false)
      add(:opened_at, :utc_datetime_usec, null: false)
      add(:additions, {:array, :string}, null: false, default: [])
    end

    create(unique_index(:kumbukumbu_turn_surface, [:resident_id, :session_key, :turn_ref]))
  end
end
