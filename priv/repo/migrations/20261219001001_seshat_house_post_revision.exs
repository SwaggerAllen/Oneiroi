defmodule Oneiroi.Repo.Migrations.SeshatHousePostRevision do
  use Ecto.Migration

  def change do
    alter table(:seshat_house_post) do
      add(:last_commit, :text)
    end
  end
end
