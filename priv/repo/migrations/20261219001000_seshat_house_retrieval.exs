defmodule Oneiroi.Repo.Migrations.SeshatHouseRetrieval do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :seshat_house_passage, scope: :platform do
      add(:house, :text, null: false)
      add(:stamp, :text, null: false)
      add(:unit, :text, null: false)
      add(:revision, :text, null: false)
      add(:labels, {:array, :map}, null: false)
      add(:model, :text, null: false)
      add(:projection, :integer, null: false)
      add(:position, :integer, null: false)
      add(:embedding, :vector, size: 1536, null: false)
    end

    create(unique_index(:seshat_house_passage, [:house, :stamp, :position]))

    projection :seshat_house_processing, scope: :platform do
      add(:call, :text, primary_key: true)
      add(:house, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
      add(:record, :map, null: false)
      add(:cost_nanos, :bigint)
    end
  end
end
