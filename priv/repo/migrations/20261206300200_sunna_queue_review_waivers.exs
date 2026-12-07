defmodule Oneiroi.Repo.Migrations.SunnaQueueReviewWaivers do
  use Ecto.Migration

  # A review waived by its assignee (sunna#180), under a standing waiver
  # from an earlier decision of hers (sunna#181), and the platform's line
  # for why a task's pull request has not merged into staging yet
  # (sunna#182). Nothing to backfill: none existed before.
  def change do
    alter table(:sunna_queue_activity) do
      add(:waived_by, :text)
      add(:waived_from, :text)
      add(:merge_gate, :text)
    end
  end
end
