defmodule Oneiroi.Repo.Migrations.SunnaWakeFailed do
  use Ecto.Migration

  # A wake whose turn failed (sunna/wake#3): when, and the error's kind
  # and meaning, so the log never reads it as delivered.
  def change do
    alter table(:sunna_wake) do
      add(:failed_at, :utc_datetime_usec)
      add(:failure, :map)
    end
  end
end
