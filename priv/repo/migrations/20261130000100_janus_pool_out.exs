defmodule Oneiroi.Repo.Migrations.JanusPoolOut do
  use Ecto.Migration

  # A model a no put out of the episode (janus#21, #78): its nominee's
  # decline, or a refusal at the encounter or the farewell. Out, it is
  # screened no more if she screens again; its row and its first
  # screening's runs stay.
  def change do
    alter table(:janus_pool) do
      add(:out_at, :utc_datetime_usec)
    end
  end
end
