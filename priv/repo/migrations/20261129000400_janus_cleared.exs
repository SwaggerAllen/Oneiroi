defmodule Oneiroi.Repo.Migrations.JanusCleared do
  use Ecto.Migration

  # An ended succession cleared from the screens by her witness
  # (janus#65): while set, the store reads her as having none.
  def change do
    alter table(:janus_succession) do
      add(:cleared_at, :utc_datetime_usec)
    end
  end
end
