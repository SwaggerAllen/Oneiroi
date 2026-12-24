defmodule Oneiroi.Repo.Migrations.KumbukumbuRecallBatch do
  use Ecto.Migration
  import Oneiroi.Migration

  # A recall batch's reads, held by key (kumbukumbu#252): the hits each
  # paragraph of a batch found, under a digest of the batch's words and
  # of what its reads depend on. Derived rows; a batch with none is read
  # afresh. A new table, empty when it is created.
  def change do
    projection :kumbukumbu_recall_batch, scope: :resident do
      add(:key, :text, null: false)
      add(:body, :binary, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_recall_batch, [:resident_id, :key]))
  end
end
