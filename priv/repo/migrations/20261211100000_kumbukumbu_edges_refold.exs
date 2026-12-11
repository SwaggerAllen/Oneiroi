defmodule Oneiroi.Repo.Migrations.KumbukumbuEdgesRefold do
  use Ecto.Migration
  import Oneiroi.Migration

  # kumbukumbu#162: generation 4, the cutover refold's tables, written by
  # `kumbukumbu_edges_4` alone: the learned connections folded again from
  # the recorded feedback under learning from use (kumbukumbu#160), and
  # each turn's learning record (kumbukumbu#161). No citation table: the
  # citations are kept whole where they are. Empty until the operator
  # starts the refold; read only once it is swapped in.
  def change do
    projection :kumbukumbu_edge_4, scope: :resident do
      add(:from_number, :bigint, null: false)
      add(:to_number, :bigint, null: false)
      add(:w, :float, null: false)
      add(:touched_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_edge_4, [:resident_id, :from_number, :to_number]))

    projection :kumbukumbu_edge_turn_4, scope: :resident do
      add(:turn_ref, :string, null: false)
      add(:session_key, :string)
      add(:returned, :map, null: false, default: %{})
      add(:indexed, :boolean, null: false, default: false)
      add(:reading, :text)
      add(:provenance, :text)
      add(:list_used, {:array, :text}, null: false, default: [])
      add(:text_used, {:array, :text}, null: false, default: [])
      add(:applied, {:array, :text}, null: false, default: [])
      add(:refused, {:array, :map}, null: false, default: [])
      add(:changes, {:array, :map}, null: false, default: [])
      add(:missing, {:array, :map}, null: false, default: [])
      add(:duplicates, :integer, null: false, default: 0)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_edge_turn_4, [:resident_id, :turn_ref]))
  end
end
