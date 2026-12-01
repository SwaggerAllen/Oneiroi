defmodule Oneiroi.Repo.Migrations.GaiaWorkspace do
  use Ecto.Migration
  import Oneiroi.Migration

  # The workspace registry (gaia#61): a succession's own repository and
  # roster, never a household row. The workspace itself is platform-scoped
  # as the household is, every member's and no one's alone; each
  # membership row is its member's own, a witness's under the account
  # scope and a resident's under the resident's, the household tables'
  # shape.
  def change do
    projection :gaia_workspace, scope: :platform do
      add(:id, :binary_id, primary_key: true)
      add(:kind, :text, null: false)
      add(:household_id, :binary_id, null: false)
      add(:resident_id, :binary_id, null: false)
      add(:episode, :integer, null: false)
      add(:dry_run, :boolean, null: false, default: false)
      add(:state, :text, null: false)
      add(:opened_at, :utc_datetime_usec, null: false)
      add(:closed_at, :utc_datetime_usec)
    end

    create(index(:gaia_workspace, [:household_id]))
    create(index(:gaia_workspace, [:resident_id]))

    projection :gaia_workspace_witness, scope: :account do
      add(:workspace_id, :binary_id, null: false)
      add(:joined_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:gaia_workspace_witness, [:workspace_id, :account_id]))
    create(index(:gaia_workspace_witness, [:account_id]))

    projection :gaia_workspace_resident, scope: :resident do
      add(:workspace_id, :binary_id, null: false)
      add(:joined_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:gaia_workspace_resident, [:workspace_id, :resident_id]))
    create(index(:gaia_workspace_resident, [:resident_id]))
  end
end
