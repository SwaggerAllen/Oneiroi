defmodule Oneiroi.Repo.Migrations.CheckinSchedules do
  use Ecto.Migration

  # A check-in is a schedule naming a task template (sunna/checkins#3):
  # the template, the project its tasks are filed in, the holder of each
  # role the template leaves open, and its holds (sunna/checkins#6).
  # Null until the conversion fills them (sunna/checkins#9).
  def change do
    alter table(:sunna_checkin) do
      add(:template, :text)
      add(:project, :text)
      add(:roles, :map)
      add(:holds, {:array, :string})
    end

    alter table(:gaia_house_checkin) do
      add(:template, :text)
      add(:project, :text)
      add(:roles, :map)
    end
  end
end
