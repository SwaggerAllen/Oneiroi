defmodule Oneiroi.Repo.Migrations.SunnaWorkRunFailures do
  use Ecto.Migration

  # The platform's failures of one activity's runs that never reached her
  # (sunna#172): counted until a run reaches her, the activity moves or a
  # new round starts, with the last failure's words for the block that
  # ends the retries.
  def change do
    alter table(:sunna_work_activity_runs) do
      add(:failures, :integer, null: false, default: 0)
      add(:last_failure, :text)
    end
  end
end
