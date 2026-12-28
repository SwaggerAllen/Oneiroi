defmodule Oneiroi.Repo.Migrations.KumbukumbuSplatDefault do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her own default expression for the splat (brain/bookmarks#2): the
  # branches it runs from the anchors, who set it and when; none, the
  # platform's.
  def change do
    projection :kumbukumbu_splat_default, scope: :resident do
      add(:branches, {:array, :text}, null: false)
      add(:by, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_splat_default, [:resident_id]))
  end
end
