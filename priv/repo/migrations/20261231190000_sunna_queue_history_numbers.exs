defmodule Oneiroi.Repo.Migrations.SunnaQueueHistoryNumbers do
  use Ecto.Migration

  # The projection already has its Oneiroi.Migration policy. Only the
  # writer's replay can supply these on an existing row (sunna/queue#50).
  def change do
    alter table(:sunna_queue_history) do
      add(:event_number, :bigint)
      add(:ordinal, :integer)
    end
  end
end
