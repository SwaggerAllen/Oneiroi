defmodule Oneiroi.Repo.Migrations.KumbukumbuEdgesRebuild do
  use Ecto.Migration
  import Oneiroi.Migration

  # kumbukumbu#129: generation 3 of the edges' tables, the same columns
  # and keys as generation 2's (20261103000030, 20261107000050), written
  # by `kumbukumbu_edges_3` alone, the rebuild from the log's first event
  # that clears what the bookmark bleed (kumbukumbu#126) wrote. Empty
  # until the operator starts it; read only once it is swapped in.
  def change do
    projection :kumbukumbu_edge_3, scope: :resident do
      add(:from_number, :bigint, null: false)
      add(:to_number, :bigint, null: false)
      add(:w, :float, null: false)
      add(:touched_at, :utc_datetime_usec, null: false)
      add(:touched_count, :bigint, null: false, default: 0)
    end

    create(unique_index(:kumbukumbu_edge_3, [:resident_id, :from_number, :to_number]))

    projection :kumbukumbu_edge_turn_3, scope: :resident do
      add(:turn_ref, :string, null: false)
      add(:returned, {:array, :bigint}, null: false, default: [])
      add(:used, {:array, :bigint}, null: false, default: [])
      add(:indexed, :boolean, null: false, default: false)
      add(:feedback, :boolean, null: false, default: false)
      add(:learned_at, :utc_datetime_usec)
    end

    create(unique_index(:kumbukumbu_edge_turn_3, [:resident_id, :turn_ref]))

    projection :kumbukumbu_edge_source_3, scope: :resident do
      add(:number, :bigint, null: false)
      add(:seeded, :bigint, null: false, default: 0)
    end

    create(unique_index(:kumbukumbu_edge_source_3, [:resident_id, :number]))

    projection :kumbukumbu_citation_edge_3, scope: :resident do
      add(:source, :text, null: false)
      add(:from_number, :bigint, null: false)
      add(:to_number, :bigint, null: false)
      add(:w, :float, null: false)
    end

    create(
      unique_index(:kumbukumbu_citation_edge_3, [:resident_id, :source, :from_number, :to_number])
    )

    create(index(:kumbukumbu_citation_edge_3, [:resident_id, :from_number]))
  end
end
