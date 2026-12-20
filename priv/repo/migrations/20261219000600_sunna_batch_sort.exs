defmodule Oneiroi.Repo.Migrations.SunnaBatchSort do
  use Ecto.Migration

  def change do
    alter table(:sunna_queue_batch) do
      add(:last_sort, :map)
    end
  end
end
