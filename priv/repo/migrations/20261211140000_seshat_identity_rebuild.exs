defmodule Oneiroi.Repo.Migrations.SeshatIdentityRebuild do
  use Ecto.Migration
  import Oneiroi.Migration

  # Binding by time (seshat#145) and the identity rebuild (seshat#149):
  # each occurrence's moment beside its binding; the rewrite maps a
  # migration, an import or a server rename records (old, new, file,
  # line, commit, by whom), which carry a binding through a rewrite; and
  # the mark the rebuild leaves per scope and for the platform, which the
  # migration (seshat#150) and the refusal at write (seshat#148) check.
  # Nothing here is filled from existing rows: the rebuild does that.
  def change do
    alter table(:seshat_reference) do
      add(:moment, :text)
    end

    alter table(:seshat_house_reference) do
      add(:moment, :text)
    end

    projection :seshat_rewrite_map, scope: :platform do
      add(:id, :bigserial, primary_key: true)
      add(:scope_kind, :string, null: false)
      add(:scope_id, :string, null: false)
      add(:file, :text, null: false)
      add(:line, :integer)
      add(:old, :text, null: false)
      add(:new, :text, null: false)
      add(:commit, :text, null: false)
      add(:act, :text, null: false)
      add(:by, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:seshat_rewrite_map, [:scope_kind, :scope_id, :file, :commit]))

    projection :seshat_identity_rebuild, scope: :platform do
      add(:scope_kind, :string, null: false)
      add(:scope_id, :string, null: false)
      add(:completed_at, :utc_datetime_usec, null: false)
      add(:figures, :map, null: false, default: %{})
    end

    create(unique_index(:seshat_identity_rebuild, [:scope_kind, :scope_id]))
  end
end
