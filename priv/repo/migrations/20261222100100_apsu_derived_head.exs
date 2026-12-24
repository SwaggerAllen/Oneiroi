defmodule Oneiroi.Repo.Migrations.ApsuDerivedHead do
  use Ecto.Migration

  import Oneiroi.Migration

  # Derived state's head (apsu#79): one row per model and resident, the
  # version every fold and seed batch moves and every reader compares.
  # New and empty, so built in the migration's own transaction.
  def change do
    projection :apsu_derived_head, scope: :resident do
      add :model, :text, null: false
      add :module, :text, null: false
      add :model_version, :integer, null: false
      add :version, :bigint, null: false, default: 0
      add :positions, :map, null: false, default: %{}
      add :seed_cursor, :text
      add :seed_started_at, :utc_datetime_usec
      add :seeded_at, :utc_datetime_usec
      add :dirty_at, :utc_datetime_usec
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:apsu_derived_head, [:model, :resident_id])
  end
end
