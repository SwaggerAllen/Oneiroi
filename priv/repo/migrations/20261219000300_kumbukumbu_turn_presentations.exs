defmodule Oneiroi.Repo.Migrations.KumbukumbuTurnPresentations do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_turn_surface) do
      add(:presentations, {:array, :map})
      add(:surface_digest, :text)
      add(:capture_model, :text)
    end
  end
end
