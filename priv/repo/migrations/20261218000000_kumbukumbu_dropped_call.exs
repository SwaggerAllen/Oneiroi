defmodule Oneiroi.Repo.Migrations.KumbukumbuDroppedCall do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_turn) do
      add(:dropped_call, :text)
    end
  end
end
