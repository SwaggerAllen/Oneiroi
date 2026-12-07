defmodule Oneiroi.Repo.Migrations.SunnaHouseParallel do
  use Ecto.Migration

  # A house's own ceiling on N (sunna#179): its witness's; null is the
  # platform's default (SUNNA_WORK_PARALLEL_RUNS). Nothing to backfill: no
  # house has set one before.
  def change do
    alter table(:sunna_queue_state) do
      add(:work_parallel, :integer)
    end
  end
end
