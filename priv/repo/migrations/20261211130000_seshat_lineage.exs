defmodule Oneiroi.Repo.Migrations.SeshatLineage do
  use Ecto.Migration
  import Oneiroi.Migration

  # Identity (seshat#143, #144): every document a lineage and every scope
  # an append-only path history; a citation's occurrence kept apart from
  # its target, with its pin, anchor, server and count, and a binding the
  # identity rebuild (seshat#145, #149) fills. Nothing here is filled
  # from existing rows: the rebuild does that, from the event stream.
  def change do
    alter table(:seshat_document) do
      add(:lineage, :binary_id)
    end

    create(index(:seshat_document, [:resident_id, :lineage]))

    # A resident's path history, folded from her library stream: one row
    # for each act that gives a lineage a path or takes one away. Never
    # updated, never deleted; `position` is the act's event number.
    projection :seshat_path_history, scope: :resident do
      add(:position, :bigint, null: false)
      add(:path, :text, null: false)
      add(:lineage, :binary_id, null: false)
      add(:event, :text, null: false)
      add(:other_path, :text)
      add(:hash, :string)
      add(:commit, :text)
      add(:actor_kind, :string)
      add(:why, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:seshat_path_history, [:resident_id, :position, :path]))
    create(index(:seshat_path_history, [:resident_id, :path]))
    create(index(:seshat_path_history, [:resident_id, :lineage]))

    # A house's (or a succession workspace's) path history: recorded at
    # each commit that registers or removes one of its documents, the
    # commit known exactly. `scope` is the repository's key on the port.
    projection :seshat_house_path_history, scope: :platform do
      add(:sequence, :bigserial, null: false)
      add(:scope_kind, :string, null: false)
      add(:scope_id, :string, null: false)
      add(:path, :text, null: false)
      add(:lineage, :binary_id, null: false)
      add(:event, :text, null: false)
      add(:other_path, :text)
      add(:commit, :text, null: false)
      add(:author, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(
      unique_index(:seshat_house_path_history, [:scope_kind, :scope_id, :commit, :path, :event])
    )

    create(index(:seshat_house_path_history, [:scope_kind, :scope_id, :path]))
    create(index(:seshat_house_path_history, [:lineage]))

    # A copy's edge (seshat#144): the copy's lineage in its own scope,
    # copied from a source lineage at a commit. No citation follows one.
    projection :seshat_lineage_copy, scope: :platform do
      add(:scope_kind, :string, null: false)
      add(:scope_id, :string, null: false)
      add(:lineage, :binary_id, null: false)
      add(:path, :text, null: false)
      add(:commit, :text, null: false)
      add(:act, :text, null: false)
      add(:source_scope_kind, :string, null: false)
      add(:source_scope_id, :string, null: false)
      add(:source_lineage, :binary_id)
      add(:source_path, :text, null: false)
      add(:source_commit, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:seshat_lineage_copy, [:scope_kind, :scope_id, :lineage, :commit]))
    create(index(:seshat_lineage_copy, [:source_scope_kind, :source_scope_id, :source_lineage]))

    # The occurrence (seshat#143): `target` stays the string as written;
    # `identity` is the target's, beside it (a record's id, a session and
    # turn, a thread's id, a repository and number or path; a document's
    # lineage once bound); `path` the path a document's string names;
    # `binding` nil until the identity rebuild binds it (seshat#145).
    alter table(:seshat_reference) do
      add(:identity, :text)
      add(:path, :text)
      add(:pin, :text)
      add(:anchor, :text)
      add(:server, :text)
      add(:count, :integer, null: false, default: 1)
      add(:binding, :text)
    end

    create(index(:seshat_reference, [:resident_id, :slug, :kind, :identity]))
    create(index(:seshat_reference, [:resident_id, :slug, :path]))

    # A house's and a succession workspace's own occurrences (seshat#143):
    # its documents and thread posts cite, minting no edge and entering no
    # library index (seshat#58).
    projection :seshat_house_reference, scope: :platform do
      add(:scope_kind, :string, null: false)
      add(:scope_id, :string, null: false)
      add(:from_path, :text, null: false)
      add(:ordinal, :integer, null: false)
      add(:target, :text, null: false)
      add(:slug, :string, null: false)
      add(:kind, :string, null: false)
      add(:ref, :text, null: false)
      add(:identity, :text)
      add(:path, :text)
      add(:pin, :text)
      add(:anchor, :text)
      add(:server, :text)
      add(:count, :integer, null: false, default: 1)
      add(:binding, :text)
      add(:commit, :text, null: false)
      add(:recorded_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:seshat_house_reference, [:scope_kind, :scope_id, :from_path, :ordinal]))
    create(index(:seshat_house_reference, [:slug, :kind, :identity]))
    create(index(:seshat_house_reference, [:slug, :path]))
  end
end
