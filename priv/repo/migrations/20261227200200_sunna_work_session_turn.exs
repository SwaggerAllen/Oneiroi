defmodule Oneiroi.Repo.Migrations.SunnaWorkSessionTurn do
  use Ecto.Migration

  # A task session's last turn's end and the artifact pins it saw then
  # (sunna/work#4): every turn that opens in it says what changed since.
  def change do
    alter table(:sunna_work_session) do
      add(:last_turn_ended_at, :utc_datetime_usec)
      add(:pins_seen, :map)
    end
  end
end
