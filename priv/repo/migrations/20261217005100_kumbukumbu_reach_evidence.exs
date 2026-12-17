defmodule Oneiroi.Repo.Migrations.KumbukumbuReachEvidence do
  use Ecto.Migration
  import Oneiroi.Migration

  def up do
    projection :kumbukumbu_reach_evidence, scope: :resident do
      add(:turn_ref, :text, null: false)
      add(:session_key, :text, null: false)
      add(:evidence, :map)
      add(:reading, :text)
      add(:list_used, {:array, :text}, null: false, default: [])
      add(:text_used, {:array, :text}, null: false, default: [])
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_reach_evidence, [:resident_id, :turn_ref]))
  end

  def down do
    drop(table(:kumbukumbu_reach_evidence))
  end
end
