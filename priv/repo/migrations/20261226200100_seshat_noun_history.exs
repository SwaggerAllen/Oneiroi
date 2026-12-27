defmodule Oneiroi.Repo.Migrations.SeshatNounHistory do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her noun history as rows (seshat/library#2), so a turn reads the entries
  # its evidence names with what they depend on, never the book whole.
  # Folded by `Library.Projectors.NounHistory`, eventual from the log's
  # current end, from each save's `NounHistoryWritten`; a book written
  # before it comes by its one-time import, the same event in chunks.
  # `nouns/history.json` in her repository stays the record.
  def change do
    projection :seshat_noun_event, scope: :resident do
      add(:position, :integer, null: false)
      add(:event_id, :text)
      add(:op, :text)
      add(:noun, :text)
      add(:other, :text)
      add(:part, :text)
      add(:source, :text)
      add(:requires, {:array, :text}, null: false, default: [])
      add(:links, {:array, :text}, null: false, default: [])
      add(:supersedes, :text)
      add(:disagrees, :text)
      add(:portrait, :text)
      add(:labels, {:array, :map}, null: false, default: [])
      add(:row, :map, null: false, default: %{})
    end

    create(unique_index(:seshat_noun_event, [:resident_id, :position]))
    create(index(:seshat_noun_event, [:resident_id, :event_id]))
    create(index(:seshat_noun_event, [:resident_id, :noun]))
    create(index(:seshat_noun_event, [:resident_id, :other]))
    create(index(:seshat_noun_event, [:resident_id, :part]))
    create(index(:seshat_noun_event, [:resident_id, :supersedes]))
    create(index(:seshat_noun_event, [:resident_id, :disagrees]))
    create(index(:seshat_noun_event, [:resident_id, :portrait]))

    projection :seshat_noun_head, scope: :resident do
      add(:blob_sha, :text)
      add(:total, :integer, null: false, default: 0)
    end

    create(unique_index(:seshat_noun_head, [:resident_id]))
  end
end
