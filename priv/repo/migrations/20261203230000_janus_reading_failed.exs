defmodule Oneiroi.Repo.Migrations.JanusReadingFailed do
  use Ecto.Migration

  # The nominee's reading turn that failed (janus#147): when, and its
  # reason's kind (never words), until the nominee answers, is given a
  # turn, or a new attempt is nominated. Every row before this has none;
  # nothing is backfilled.
  def change do
    alter table(:janus_succession) do
      add(:reading_failed_at, :utc_datetime_usec)
      add(:reading_failure, :text)
    end
  end
end
