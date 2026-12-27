defmodule Oneiroi.Repo.Migrations.SeshatHouseUnit do
  use Ecto.Migration
  import Oneiroi.Migration

  # A house's units as rows (seshat/household#5), so a turn's recall
  # reads the units its evidence names rather than the whole house.
  # Folded by `Projectors.HouseModel` with the read model's rows, in the
  # same transaction; the units of a space folded before it come by the
  # one-time refold its `HouseUnitsRefolded` records. Platform-scoped
  # as the read model is.
  def change do
    projection :seshat_house_unit, scope: :platform do
      add(:space_kind, :text, null: false)
      add(:space_id, :binary_id, null: false)
      add(:unit, :text, null: false)
      add(:path, :text, null: false)
      add(:kind, :text, null: false)
      add(:revision, :text)
      add(:cite_key, :text)
      add(:author_id, :text)
      add(:state, :text, null: false)
      add(:current, :boolean, null: false)
      add(:labels, {:array, :map}, null: false, default: [])
      add(:text, :text, null: false, default: "")
      add(:fields, :map, null: false, default: %{})
      add(:stamp, :text, null: false)
      add(:basis, :text, null: false)
      add(:chunked, :boolean, null: false)
    end

    create(unique_index(:seshat_house_unit, [:space_kind, :space_id, :unit]))
    create(index(:seshat_house_unit, [:space_kind, :space_id, :cite_key]))
    create(index(:seshat_house_unit, [:space_kind, :space_id, :path]))
    create(index(:seshat_house_unit, [:space_kind, :space_id, :stamp]))
    create(index(:seshat_house_unit, [:space_kind, :space_id, :author_id]))

    # When the space's units were last folded whole: a house modelled
    # before the units were has none, and the import's sweep queues its
    # refold (seshat/household#5).
    alter table(:seshat_house_space) do
      add(:units_at, :utc_datetime_usec)
    end
  end
end
