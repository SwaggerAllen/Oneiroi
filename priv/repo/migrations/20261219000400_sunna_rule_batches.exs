defmodule Oneiroi.Repo.Migrations.SunnaRuleBatches do
  use Ecto.Migration

  def up do
    alter table(:sunna_queue_task) do
      add(:labels, {:array, :text}, null: false, default: [])
      add(:mark, :map)
      add(:batch_rule, :text)
    end

    alter table(:sunna_queue_question) do
      add(:before_outcome, :utc_datetime_usec)
    end

    alter table(:sunna_queue_state) do
      add(:label_set, :map)
      add(:membership_epoch, :bigint, null: false, default: 0)
    end

    alter table(:sunna_queue_batch) do
      add(:rule, :text)
      add(:saved_by, :text)
      add(:saved_at, :utc_datetime_usec)
      add(:deleted, :map)
    end

    flush()
    Enum.each(statements(), &execute/1)
  end

  def statements do
    [
      "SELECT set_config('oneiroi.scope', 'platform', true)",
      # Precisely the old Finished query. An empty group never qualified.
      """
      UPDATE sunna_queue_batch AS b SET deleted = jsonb_build_object(
        'by', 'platform', 'at', CURRENT_TIMESTAMP, 'note', 'Previously listed as finished',
        'rank', b.rank + 1, 'tasks', '[]'::jsonb, 'open', b.open)
      FROM (
        SELECT household_id,batch FROM sunna_queue_task
        WHERE archived_at IS NULL AND batch IS NOT NULL
        GROUP BY household_id,batch
        HAVING bool_and(status IN ('complete','dropped') AND completed_at IS NOT NULL)
      ) AS finished WHERE b.household_id = finished.household_id AND b.number = finished.batch
      """,
      """
      UPDATE sunna_queue_batch AS b SET rank = NULL, open = false
      WHERE NOT EXISTS (SELECT 1 FROM sunna_queue_task t
        WHERE t.household_id = b.household_id AND t.batch = b.number AND t.archived_at IS NULL)
      """,
      "UPDATE sunna_queue_task SET batch = NULL WHERE archived_at IS NOT NULL"
    ]
  end
end
