defmodule Oneiroi.Repo.Migrations.SunnaCoderNotice do
  use Ecto.Migration
  import Oneiroi.Migration

  # The bells her coder owes her witness that no other row holds
  # (sunna#218, #219): a usage limit's settlement and a run whose outcome
  # reached no conversation, one row a ref.
  def up do
    projection :sunna_coder_notice, scope: :resident do
      add(:kind, :text, null: false)
      add(:ref, :text, null: false)
      add(:about, :map, null: false, default: %{})
      add(:since, :utc_datetime_usec, null: false)
    end

    create(unique_index(:sunna_coder_notice, [:resident_id, :kind, :ref]))
  end

  def down do
    drop(table(:sunna_coder_notice))
  end
end
