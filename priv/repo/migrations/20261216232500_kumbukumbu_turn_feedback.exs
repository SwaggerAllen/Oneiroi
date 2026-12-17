defmodule Oneiroi.Repo.Migrations.KumbukumbuTurnFeedback do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :kumbukumbu_turn_feedback, scope: :resident do
      add(:session_key, :string, null: false)
      add(:turn_ref, :string, null: false)
      add(:present, {:array, :map}, null: false)
      add(:outputs, {:array, :map}, null: false)
      add(:reading, :text)
      add(:list_used, {:array, :text}, null: false)
      add(:text_used, {:array, :text}, null: false)
      add(:returned, {:array, :map}, null: false)
      add(:refused, {:array, :map}, null: false)
    end

    create(unique_index(:kumbukumbu_turn_feedback, [:resident_id, :session_key, :turn_ref]))
    create(index(:kumbukumbu_turn_feedback, [:resident_id, :turn_ref]))
  end
end
