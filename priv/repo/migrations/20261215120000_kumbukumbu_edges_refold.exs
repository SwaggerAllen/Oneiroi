defmodule Oneiroi.Repo.Migrations.KumbukumbuEdgesRefold do
  use Ecto.Migration
  import Oneiroi.Migration

  # kumbukumbu#162: generation 4, the cutover refold's tables, written by
  # `kumbukumbu_edges_4` alone: the learned connections folded again from
  # the recorded feedback under learning from use (kumbukumbu#160), and
  # each turn's learning record (kumbukumbu#161), the turn connections
  # (kumbukumbu#158) and the use-citations (kumbukumbu#157). No table of
  # the citations the bookmarks and documents make: those are kept whole
  # where they are. Empty until the operator starts the refold; its
  # learned weights read only once it is swapped in.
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
      add(:identity, :text)
      add(:returned, :map, null: false, default: %{})
      add(:paths, :map, null: false, default: %{})
      add(:indexed, :boolean, null: false, default: false)
      add(:reading, :text)
      add(:provenance, :text)
      add(:list_used, {:array, :text}, null: false, default: [])
      add(:text_used, {:array, :text}, null: false, default: [])
      add(:base, :map, null: false, default: %{})
      add(:wrote, :map, null: false, default: %{})
      add(:done, :map, null: false, default: %{})
      add(:trails, :map, null: false, default: %{})
      add(:refused, {:array, :map}, null: false, default: [])
      add(:changes, {:array, :map}, null: false, default: [])
      add(:missing, {:array, :map}, null: false, default: [])
      add(:duplicates, :integer, null: false, default: 0)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_edge_turn_4, [:resident_id, :turn_ref]))

    # A used bookmark's two turn connections (kumbukumbu#158): `toward`
    # `turn` is stored from the bookmark to the turn, `record` from the
    # turn to the bookmark.
    projection :kumbukumbu_turn_edge_4, scope: :resident do
      add(:number, :bigint, null: false)
      add(:session_key, :string, null: false)
      add(:turn_ref, :string, null: false)
      add(:toward, :text, null: false)
      add(:w, :float, null: false)
      add(:touched_at, :utc_datetime_usec, null: false)
    end

    create(
      unique_index(:kumbukumbu_turn_edge_4, [
        :resident_id,
        :number,
        :session_key,
        :turn_ref,
        :toward
      ])
    )

    create(index(:kumbukumbu_turn_edge_4, [:resident_id, :session_key, :turn_ref]))

    # What a turn used, cited from the turn (kumbukumbu#157): history,
    # never changed by what is learned.
    projection :kumbukumbu_use_citation_4, scope: :resident do
      add(:session_key, :string, null: false)
      add(:turn_ref, :string, null: false)
      add(:target, :text, null: false)
      add(:source, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(
      unique_index(:kumbukumbu_use_citation_4, [:resident_id, :session_key, :turn_ref, :target])
    )

    create(index(:kumbukumbu_use_citation_4, [:resident_id, :target]))
  end
end
