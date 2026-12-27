defmodule Oneiroi.Repo.Migrations.SunnaWorkReadsAgreed do
  use Ecto.Migration

  # Her yes to her witness reading her work sessions (sunna/work#3), on
  # her work line's row: null until she gives it.
  def change do
    alter table(:sunna_work_queue) do
      add(:reads_agreed_at, :utc_datetime_usec)
      add(:reads_agreed_by, :string)
      add(:reads_citation, :text)
    end
  end
end
