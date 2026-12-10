defmodule Oneiroi.Repo.Migrations.SunnaQueueMergePass do
  use Ecto.Migration
  import Oneiroi.Migration

  # Resolve conflicts, the merge pass and the reset buttons (sunna#198 to
  # #207). On a task: whether it is on doc-to-pr's resolve-conflicts
  # version (sunna#199 (b)), its bounce count and escalation (sunna#203);
  # on an approval, the base it was approved on (sunna#204). A task's
  # merge-pass facts and resets, each its own row (sunna#204, #206). And
  # the pass's durable dirty flag and running marker, one row a household
  # (sunna#199). Nothing to backfill: every task open today is on an older
  # version, which the pass leaves alone (sunna#207).
  def up do
    alter table(:sunna_queue_task) do
      add(:resolve_conflicts, :boolean, null: false, default: false)
      add(:bounces, :integer, null: false, default: 0)
      add(:escalated, :boolean, null: false, default: false)
      add(:escalation_act, :text)
    end

    alter table(:sunna_queue_activity) do
      add(:approved_base, :text)
    end

    projection :sunna_queue_fact, scope: :platform do
      add(:id, :bigserial, primary_key: true)
      add(:household_id, :binary_id, null: false)
      add(:task, :integer, null: false)
      add(:kind, :string, null: false)
      add(:reason, :text)
      add(:act_id, :text)
      add(:data, :map, null: false, default: %{})
      add(:actor_kind, :string)
      add(:actor_id, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:sunna_queue_fact, [:household_id, :task, :at]))

    projection :sunna_queue_merge_pass, scope: :platform do
      add(:household_id, :binary_id, primary_key: true)
      add(:dirty, :boolean, null: false, default: false)
      add(:running_at, :utc_datetime_usec)
      add(:seen, :text)
      add(:updated_at, :utc_datetime_usec)
    end
  end

  def down do
    drop(table(:sunna_queue_merge_pass))
    drop(table(:sunna_queue_fact))

    alter table(:sunna_queue_activity) do
      remove(:approved_base)
    end

    alter table(:sunna_queue_task) do
      remove(:resolve_conflicts)
      remove(:bounces)
      remove(:escalated)
      remove(:escalation_act)
    end
  end
end
