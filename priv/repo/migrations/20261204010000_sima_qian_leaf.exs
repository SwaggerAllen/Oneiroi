defmodule Oneiroi.Repo.Migrations.SimaQianLeaf do
  use Ecto.Migration
  import Oneiroi.Migration

  # The Merkle leaf of each file under her `records/` (sima-qian#82), by
  # the blob it was taken from: the backup's root and the attestation
  # reuse a leaf whose blob is still the repository's, and read only the
  # files whose blob moved. Written by those runs alone, never folded
  # from the log; a row is always the leaf of the blob it names.
  def change do
    projection :sima_qian_leaf, scope: :resident do
      add(:path, :text, null: false)
      add(:blob_sha, :text, null: false)
      add(:leaf, :binary, null: false)
    end

    create(unique_index(:sima_qian_leaf, [:resident_id, :path]))
  end
end
