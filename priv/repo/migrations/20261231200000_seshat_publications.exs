defmodule Oneiroi.Repo.Migrations.SeshatPublications do
  use Ecto.Migration
  import Oneiroi.Migration

  @key "ALWAYS AS (coalesce(lineage::text, 'path:' || path)) STORED"

  # Her publications as rows (seshat/library#20, #21): every commit of a
  # document she or her witness published, at the path the commit holds
  # it, with its lineage (seshat#144), and each document's latest
  # unpublish, by lineage, so a move carries both and what her housemates
  # may read is a query, never `PUBLISHED.md`. `key` is the lineage, or
  # the path where no lineage is known.
  # Folded by `Library.Projectors.Publications`, eventual from the log's
  # current end. Seeded here, before any read switches to the table,
  # from the library streams' own `DocumentPublished` events: the record
  # every PUBLISHED.md line was written from, so what was public stays
  # public at the same commits. A publish recorded between this seed and
  # the projection's start is folded by the per-repository migration job
  # (`PublishedMigrationWorker`), which reads her stream again.
  def up do
    projection :seshat_publication, scope: :resident do
      add(:path, :text, null: false)
      add(:sha, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
      add(:actor, :text, null: false)
      add(:note, :text)
      add(:seq, :bigint, null: false, default: 0)
      add(:lineage, :binary_id)
      add(:key, :text, generated: @key)
    end

    create(unique_index(:seshat_publication, [:resident_id, :path, :sha]))
    create(index(:seshat_publication, [:resident_id, :at]))
    create(index(:seshat_publication, [:resident_id, :key]))

    projection :seshat_unpublication, scope: :resident do
      add(:path, :text, null: false)
      add(:sha, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
      add(:actor, :text, null: false)
      add(:note, :text)
      add(:seq, :bigint, null: false, default: 0)
      add(:lineage, :binary_id)
      add(:key, :text, generated: @key)
    end

    create(unique_index(:seshat_unpublication, [:resident_id, :key]))

    execute("SELECT set_config('oneiroi.scope', 'platform', true)")

    for statement <- Oneiroi.Seshat.Library.Publications.seed_statements() do
      execute(statement)
    end
  end

  def down do
    drop(table(:seshat_unpublication))
    drop(table(:seshat_publication))
  end
end
