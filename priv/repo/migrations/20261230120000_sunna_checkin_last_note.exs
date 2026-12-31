defmodule Oneiroi.Repo.Migrations.SunnaCheckinLastNote do
  use Ecto.Migration

  # Why a check-in's last occurrence was missed, when the miss says
  # (sunna/checkins#22): the template that could not be opened, read by
  # the witness's bell.
  def change do
    alter table(:sunna_checkin) do
      add(:last_note, :text)
    end
  end
end
