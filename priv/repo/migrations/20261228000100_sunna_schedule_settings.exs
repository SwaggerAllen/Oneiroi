defmodule Oneiroi.Repo.Migrations.ScheduleSettings do
  use Ecto.Migration

  # A schedule's steps' settings (sunna/queue#36, sunna/checkins#3): the
  # values it gives its template's steps, by position. Null on a schedule
  # set before, which gives none.
  def change do
    alter table(:sunna_checkin) do
      add(:settings, :map)
    end

    alter table(:gaia_house_checkin) do
      add(:settings, :map)
    end
  end
end
