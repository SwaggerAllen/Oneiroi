defmodule Oneiroi.Repo.Migrations.CoderSlot do
  use Ecto.Migration
  import Oneiroi.Migration

  def up do
    projection :kumbukumbu_coder_slot, scope: :resident do
      add(:cause_id, :string, primary_key: true)
      add(:sequence, :bigint, null: false)
      add(:runtime, :text, null: false)
      add(:session_key, :string, null: false)
      add(:superseded_keys, {:array, :string}, null: false)
      add(:taken_at, :utc_datetime_usec, null: false)
      add(:completed_at, :utc_datetime_usec)
    end

    create(index(:kumbukumbu_coder_slot, [:resident_id, :runtime, :sequence]))

    alter table(:kumbukumbu_session) do
      add(:lifecycle_version, :bigint)
      add(:lifecycle_position, :bigint)
    end

    alter table(:kumbukumbu_wake) do
      add(:superseded_by, :string)
    end
  end

  def down do
    alter table(:kumbukumbu_wake) do
      remove(:superseded_by)
    end

    alter table(:kumbukumbu_session) do
      remove(:lifecycle_version)
      remove(:lifecycle_position)
    end

    drop(table(:kumbukumbu_coder_slot))
  end
end
