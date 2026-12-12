defmodule Oneiroi.Repo.Migrations.SeshatHouseReacts do
  use Ecto.Migration
  import Oneiroi.Migration

  # The household's reacts on its house threads' posts (seshat#160) and
  # each author's told-marker (brain#189). The household's, every
  # member's and no one resident's, so platform-scoped as the household's
  # tables are. The unique index on a sender's react backs the one step
  # under the house's lock: two identical reacts record one.
  def change do
    projection :seshat_house_react, scope: :platform do
      add(:household_id, :binary_id, null: false)
      add(:number, :integer, null: false)
      add(:thread, :text, null: false)
      add(:thread_title, :text)
      add(:post, :text, null: false)
      add(:post_by_id, :binary_id)
      add(:glyph, :text, null: false)
      add(:by_id, :binary_id, null: false)
      add(:by_kind, :text, null: false)
      add(:by_name, :text)
      add(:reacted_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:seshat_house_react, [:household_id, :number]))
    create(unique_index(:seshat_house_react, [:household_id, :by_id, :thread, :post, :glyph]))
    create(index(:seshat_house_react, [:household_id, :thread]))
    create(index(:seshat_house_react, [:household_id, :post_by_id, :number]))
    create(index(:seshat_house_react, [:household_id, :by_id, :reacted_at]))

    projection :seshat_house_react_told, scope: :platform do
      add(:household_id, :binary_id, null: false)
      add(:author_id, :binary_id, null: false)
      add(:through, :integer, null: false)
      add(:told_at, :utc_datetime_usec, null: false)
      add(:told_in, :text)
    end

    create(unique_index(:seshat_house_react_told, [:household_id, :author_id]))
  end
end
