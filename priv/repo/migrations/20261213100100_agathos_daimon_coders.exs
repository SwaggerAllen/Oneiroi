defmodule Oneiroi.Repo.Migrations.AgathosDaimonCoders do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her coders (sunna#218): the roles her witness set, on her row beside
  # her runtime (brain#154), null until he sets them (derived from her
  # coder adapters until then); a limited secondary, one row a runtime,
  # limited while `cleared_at` is nil and kept once cleared for the
  # bell's "usable again"; and when each adapter was first registered, the
  # order the derived roles read, kept across a rotation.
  def up do
    alter table(:agathos_daimon_resident) do
      add(:coders_primary, :text)
      add(:coders_secondaries, {:array, :text})
      add(:coders_fallback, :boolean)
      add(:coders_cap, :integer)
      add(:coders_set_at, :utc_datetime_usec)
    end

    alter table(:agathos_daimon_adapter) do
      add(:first_registered_at, :utc_datetime_usec)
    end

    execute("UPDATE agathos_daimon_adapter SET first_registered_at = registered_at")

    projection :agathos_daimon_coder_limit, scope: :resident do
      add(:runtime, :text, null: false)
      add(:reset, :utc_datetime_usec)
      add(:since, :utc_datetime_usec, null: false)
      add(:delegation_id, :text)
      add(:household_id, :binary_id)
      add(:task, :integer)
      add(:act, :text)
      add(:cleared_at, :utc_datetime_usec)
      add(:cleared_reason, :text)
    end

    create(unique_index(:agathos_daimon_coder_limit, [:resident_id, :runtime]))
  end

  def down do
    drop(table(:agathos_daimon_coder_limit))

    alter table(:agathos_daimon_adapter) do
      remove(:first_registered_at)
    end

    alter table(:agathos_daimon_resident) do
      remove(:coders_primary)
      remove(:coders_secondaries)
      remove(:coders_fallback)
      remove(:coders_cap)
      remove(:coders_set_at)
    end
  end
end
