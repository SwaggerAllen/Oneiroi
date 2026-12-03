defmodule Oneiroi.Repo.Migrations.JanusEncounterStep do
  use Ecto.Migration

  # A relay step of the encounter that carried nothing (janus#125): when,
  # its reason's kind (never words) and the side whose turn it was, until
  # a word is said or her witness gives the encounter a turn. Every row
  # before this has none; nothing is backfilled.
  def change do
    alter table(:janus_succession) do
      add(:encounter_step_failed_at, :utc_datetime_usec)
      add(:encounter_step_failure, :text)
      add(:encounter_step_side, :text)
    end
  end
end
