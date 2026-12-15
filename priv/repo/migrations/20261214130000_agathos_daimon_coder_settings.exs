defmodule Oneiroi.Repo.Migrations.AgathosDaimonCoderSettings do
  use Ecto.Migration
  import Oneiroi.Migration

  # Her coder's settings, one row a runtime (sunna#222): as her witness
  # set them (no row, or a row only read, is the defaults) and the last
  # good read by one of her coder's commands; and each start that could
  # not read them, as the next good read reported it.
  def up do
    projection :agathos_daimon_coder_setting, scope: :resident do
      add(:runtime, :text, null: false)
      add(:permissions, :text, null: false)
      add(:primary_model, :text)
      add(:secondary_model, :text)
      add(:network, :boolean)
      add(:set_at, :utc_datetime_usec)
      add(:last_read_at, :utc_datetime_usec)
      add(:last_read_by, :text)
    end

    create(unique_index(:agathos_daimon_coder_setting, [:resident_id, :runtime]))

    projection :agathos_daimon_coder_fallback, scope: :resident do
      add(:fallback_id, :text, null: false)
      add(:runtime, :text, null: false)
      add(:at, :text, null: false)
      add(:command, :text, null: false)
      add(:used, :text, null: false)
      add(:reason, :text, null: false)
      add(:mode, :text)
      add(:reported_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:agathos_daimon_coder_fallback, [:resident_id, :fallback_id]))
  end

  def down do
    drop(table(:agathos_daimon_coder_fallback))
    drop(table(:agathos_daimon_coder_setting))
  end
end
