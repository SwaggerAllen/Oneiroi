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
    end

    alter table(:sunna_queue_batch) do
      add(:rule, :text)
      add(:saved_by, :text)
      add(:saved_at, :utc_datetime_usec)
      add(:deleted, :map)
    end
  end
end
