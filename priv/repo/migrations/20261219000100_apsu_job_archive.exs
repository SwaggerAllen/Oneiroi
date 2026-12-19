defmodule Oneiroi.Repo.Migrations.ApsuJobArchive do
  use Ecto.Migration
  import Oneiroi.Migration

  # The record of Oban's finished jobs once they leave its table
  # (apsu#74): a row a job, its worker, queue, final state, attempts,
  # instants and last error; never its args or meta. The platform's own
  # record, read by worker and time.
  def change do
    projection :apsu_job_archive, scope: :platform do
      add(:job_id, :bigint, primary_key: true)
      add(:worker, :text, null: false)
      add(:queue, :text, null: false)
      add(:state, :string, null: false)
      add(:attempt, :integer, null: false)
      add(:max_attempts, :integer, null: false)
      add(:inserted_at, :utc_datetime_usec, null: false)
      add(:attempted_at, :utc_datetime_usec)
      add(:finished_at, :utc_datetime_usec, null: false)
      add(:error_count, :integer, null: false, default: 0)
      add(:last_error, :text)
    end

    create(index(:apsu_job_archive, [:worker, :finished_at]))
  end
end
