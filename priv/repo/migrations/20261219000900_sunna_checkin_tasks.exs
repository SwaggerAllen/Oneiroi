defmodule Oneiroi.Repo.Migrations.SunnaCheckinTasks do
  use Ecto.Migration

  def change do
    alter(table(:sunna_queue_task), do: add(:checkin, :map))
    alter(table(:sunna_firing), do: add(:defer_reason, :text))
    alter(table(:gaia_house_checkin), do: add(:set_at, :utc_datetime_usec))
  end
end
