defmodule Oneiroi.Repo.Migrations.JanusOperationalCheck do
  use Ecto.Migration

  import Oneiroi.Migration

  # The operational check (janus#69): the platform's own cache, one row a
  # check, never overwritten or deleted. A changed condition is a changed
  # key and a new row beside the old; a failed key checked again is a new
  # row too, so the key is indexed, never unique.
  def change do
    projection :janus_operational_check, scope: :platform do
      add(:id, :binary_id, primary_key: true)
      add(:key, :text, null: false)
      add(:key_sha256, :text, null: false)
      add(:model, :text, null: false)
      add(:suite_version, :text, null: false)
      add(:fixture_digest, :text, null: false)
      add(:tool_contract, :text, null: false)
      add(:result, :text, null: false)
      add(:failure_class, :text)
      add(:attempts, :integer, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:janus_operational_check, [:key_sha256, :at]))

    # A pool entry's check (janus#69): null on a row added before it, a
    # grandfathered entry, in the pool as it was.
    alter table(:janus_pool) do
      add(:check_state, :string)
      add(:check_failure_class, :text)
      add(:check_suite_version, :text)
      add(:check_key, :string)
      add(:check_at, :utc_datetime_usec)
    end
  end
end
