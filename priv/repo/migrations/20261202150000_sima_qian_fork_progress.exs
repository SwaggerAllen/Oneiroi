defmodule Oneiroi.Repo.Migrations.SimaQianForkProgress do
  use Ecto.Migration
  import Oneiroi.Migration

  # A fork made in batches (sima-qian#81): one row a fork attempt, naming
  # the copy, her streams and their versions at the cutoff, and every
  # batch that has landed. The platform's own bookkeeping, no tenant's:
  # it names her only as the source, never as `resident_id`, so it is no
  # resident table and neither a fork nor a cutover copies it.
  def change do
    projection :sima_qian_fork_progress, scope: :platform do
      add(:copy_id, :binary_id, primary_key: true)
      add(:source_id, :binary_id, null: false)
      add(:key, :string)
      add(:streams, :map, null: false)
      add(:sequence, :bigint, null: false)
      add(:done, :map, null: false, default: %{})
      add(:marked_at, :utc_datetime_usec)
      add(:inserted_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:sima_qian_fork_progress, [:key]))
    create(index(:sima_qian_fork_progress, [:source_id]))
  end
end
