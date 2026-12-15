defmodule Oneiroi.Repo.Migrations.GaiaRoundWakeFailed do
  use Ecto.Migration
  import Oneiroi.Migration

  # A round turn whose wake failed (gaia#78): its stage, the error's kind
  # and the reason, on a `wake_failed` turn and on an expired turn whose
  # wake failed late; a thread's stop reason, `wakes_failed` apart from
  # silence (null); and a row a resident of a space with failed round
  # turns counted, suspended from its rounds at two. Nil on every turn
  # and thread recorded before: no wake's failure was recorded then.
  def change do
    alter table(:gaia_round_turn) do
      add(:failed_stage, :text)
      add(:failed_kind, :text)
      add(:failed_reason, :text)
    end

    alter table(:gaia_round_thread) do
      add(:stop_reason, :text)
    end

    projection :gaia_round_failing, scope: :platform do
      add(:household_id, :binary_id, null: false)
      add(:resident_id, :binary_id, null: false)
      add(:failures, :integer, null: false, default: 0)
      add(:suspended_at, :utc_datetime_usec)
      add(:changed_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:gaia_round_failing, [:household_id, :resident_id]))
    create(index(:gaia_round_failing, [:resident_id]))
  end
end
