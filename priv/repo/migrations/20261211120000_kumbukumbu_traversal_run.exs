defmodule Oneiroi.Repo.Migrations.KumbukumbuTraversalRun do
  use Ecto.Migration
  import Oneiroi.Migration

  # A traversal's runs (kumbukumbu#151, #155): each kept with its turn, or
  # without one when no turn was open; a refusal's diagnostic among them.
  def change do
    projection :kumbukumbu_traversal_run, scope: :resident do
      add(:number, :integer, null: false)
      add(:session_key, :text)
      add(:turn_ref, :text)
      add(:origin, :text, null: false)
      add(:expression, :text, null: false)
      add(:refused, :text)
      add(:continues, :integer)
      add(:record, :map)
      add(:by, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_traversal_run, [:resident_id, :number]))
    create(index(:kumbukumbu_traversal_run, [:resident_id, :turn_ref]))
  end
end
