defmodule Oneiroi.Repo.Migrations.KumbukumbuRecordChunk do
  use Ecto.Migration
  import Oneiroi.Migration

  # The record chunks (kumbukumbu#238): journal rows, scenes, positions,
  # open letters and noun parts cut at their paragraphs and embedded at
  # the library's width, keyed by the record's citation and the chunk's
  # place, with the digest of the words they were cut from. Derived rows,
  # rebuilt from the records. A new table, empty when it is created, so
  # its index builds with it and no write waits on the build.
  def change do
    projection :kumbukumbu_record_chunk, scope: :resident do
      add(:kind, :string, null: false)
      add(:ref, :text, null: false)
      add(:digest, :text, null: false)
      add(:ordinal, :integer, null: false)
      add(:text, :text, null: false)
      add(:model, :string, null: false)
      add(:embedding, :vector, size: 1536, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    # The per-turn query names the resident and the admitted records, so
    # this index serves it (and the refresh's deletes) under the row
    # policy; the distance is computed over those rows alone.
    create(unique_index(:kumbukumbu_record_chunk, [:resident_id, :ref, :ordinal]))
  end
end
