defmodule Oneiroi.Repo.Migrations.SunnaWorkSession do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her work sessions (sunna#188): one for each task of her household's
  # queue, from her first step on it until the task closes, every run of
  # hers on the task in its conversation. The row stays after its
  # release, `released_at` set, so a late answer finds the session ended.
  def up do
    projection :sunna_work_session, scope: :resident do
      add(:space, :binary_id, null: false)
      add(:task, :integer, null: false)
      add(:session_key, :string, null: false)
      add(:act, :text)
      add(:opened_at, :utc_datetime_usec, null: false)
      add(:released_at, :utc_datetime_usec)
      add(:released_reason, :string)
    end

    create(unique_index(:sunna_work_session, [:resident_id, :session_key]))
    create(index(:sunna_work_session, [:resident_id, :space, :task]))
  end

  def down do
    drop(table(:sunna_work_session))
  end
end
