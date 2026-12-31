defmodule Oneiroi.Repo.Migrations.ApsuJobArchiveFinishedIndex do
  use Ecto.Migration

  # The archive's own retention (apsu#103) deletes rows by their
  # finishing instant alone; the worker-and-instant index leads with the
  # worker, so without this a pass that finds nothing to delete reads
  # the whole archive every ten minutes.
  def change do
    create(index(:apsu_job_archive, [:finished_at]))
  end
end
