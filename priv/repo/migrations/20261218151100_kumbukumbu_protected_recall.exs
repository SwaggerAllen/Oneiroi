defmodule Oneiroi.Repo.Migrations.KumbukumbuProtectedRecall do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :kumbukumbu_protected_recall, scope: :resident do
      add(:turn_ref, :text, null: false)
      add(:record, :map, null: false)
    end

    create(unique_index(:kumbukumbu_protected_recall, [:resident_id, :turn_ref]))
  end
end
