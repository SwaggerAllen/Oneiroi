defmodule Oneiroi.Repo.Migrations.SunnaQueueQuestionsRelease do
  use Ecto.Migration

  # A question beside the step that asks it (sunna#157): the step it asks
  # for and the decision needed. A release step waiting on main to contain
  # its pull request's merge (sunna#161). An adjacent task's source, the
  # task and activity it was found in (sunna#156). Nothing to backfill:
  # none existed before.
  def change do
    alter table(:sunna_queue_activity) do
      add(:asks, :text)
      add(:decision, :text)
      add(:awaiting_release, :boolean, null: false, default: false)
    end

    alter table(:sunna_queue_task) do
      add(:source_task, :integer)
      add(:source_act, :text)
    end
  end
end
