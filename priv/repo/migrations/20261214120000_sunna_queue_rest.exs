defmodule Oneiroi.Repo.Migrations.SunnaQueueRest do
  use Ecto.Migration

  # A step resting on its own open questions (sunna#224): since when, on
  # its activity's row; nil while it does not rest.
  def change do
    alter table(:sunna_queue_activity) do
      add(:rested_at, :utc_datetime_usec)
    end
  end
end
