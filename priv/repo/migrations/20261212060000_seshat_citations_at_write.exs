defmodule Oneiroi.Repo.Migrations.SeshatCitationsAtWrite do
  use Ecto.Migration
  import Oneiroi.Migration

  # Records as citers and attaching (seshat#145, #148): each occurrence a
  # record nobody edits holds (a bookmark, a soul annotation, a delivered
  # letter, a queue note or result, a transcript turn), bound at the
  # event that wrote it, or attached afterwards with who, when and why.
  # And the citation migration (seshat#150): one row a scope it asked,
  # with her answer, the strings it would change, the report of what it
  # could not bind, and its commit once run; one for the platform once
  # every scope is done, which the refusal at write (seshat#148) checks.
  # Nothing here is filled from existing rows: the rebuild and the
  # migration do that, run by an operator.
  def change do
    projection :seshat_record_reference, scope: :resident do
      add(:record_kind, :string, null: false)
      add(:record_id, :string, null: false)
      add(:ordinal, :integer, null: false)
      add(:target, :text, null: false)
      add(:slug, :string)
      add(:kind, :string)
      add(:ref, :text)
      add(:identity, :text)
      add(:path, :text)
      add(:pin, :text)
      add(:anchor, :text)
      add(:server, :text)
      add(:count, :integer, null: false, default: 1)
      add(:binding, :text)
      add(:moment, :text)
      add(:at, :utc_datetime_usec, null: false)
      add(:attached_by, :string)
      add(:note, :text)
    end

    create(
      unique_index(:seshat_record_reference, [:resident_id, :record_kind, :record_id, :ordinal])
    )

    create(index(:seshat_record_reference, [:resident_id, :identity]))

    projection :seshat_citation_migration, scope: :platform do
      add(:scope_kind, :string, null: false)
      add(:scope_id, :string, null: false)
      add(:state, :string, null: false)
      add(:strings, :map, null: false, default: %{})
      add(:report, :map, null: false, default: %{})
      add(:commit, :text)
      add(:note, :text)
      add(:asked_at, :utc_datetime_usec)
      add(:answered_at, :utc_datetime_usec)
      add(:migrated_at, :utc_datetime_usec)
    end

    create(unique_index(:seshat_citation_migration, [:scope_kind, :scope_id]))
  end
end
