defmodule Oneiroi.Repo.Migrations.GaiaHouseCheckinLastMissed do
  use Ecto.Migration

  # A house check-in's last missed occurrence (sunna/checkins#22): its
  # day, when it was recorded and why, read by the witness's bell.
  def change do
    alter table(:gaia_house_checkin) do
      add(:last_missed_day, :text)
      add(:last_missed_at, :utc_datetime_usec)
      add(:last_missed_note, :text)
    end
  end
end
