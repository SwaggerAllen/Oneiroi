defmodule Oneiroi.Repo.Migrations.KumbukumbuTurnSurfaceKind do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_session) do
      add(:open_turn_surface_kind, :string)
    end

    alter table(:kumbukumbu_turn) do
      add(:surface_kind, :string)
    end

    alter table(:kumbukumbu_message) do
      add(:surface_kind, :string)
    end

    alter table(:kumbukumbu_capture_failure) do
      add(:surface_kind, :string)
    end
  end
end
