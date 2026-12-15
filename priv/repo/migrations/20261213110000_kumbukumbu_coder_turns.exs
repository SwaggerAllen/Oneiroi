defmodule Oneiroi.Repo.Migrations.KumbukumbuCoderTurns do
  use Ecto.Migration
  import Oneiroi.Migration

  # A coder's conversation (kumbukumbu#169-#171): each started turn with
  # what its runtime reported and how it ended, the lease's hash the turn
  # was given, the delegations registered against those leases, the
  # local attempt record and its settlement per runtime turn, the wakes
  # and continuations issued for letters, and the step a letter is for.
  def change do
    projection :kumbukumbu_turn, scope: :resident do
      add(:session_key, :text, null: false)
      add(:turn_ref, :text, null: false)
      add(:runtime_turn_id, :text)
      add(:model, :text)
      add(:speaker, :text)
      add(:wake_id, :text)
      add(:lease_id, :text)
      add(:started_at, :utc_datetime_usec, null: false)
      add(:closed_how, :text)
      add(:closed_at, :utc_datetime_usec)
      add(:ending, :text)
      add(:reply_unavailable, :boolean, null: false, default: false)
      add(:stopped, :text)
    end

    create(unique_index(:kumbukumbu_turn, [:resident_id, :session_key, :turn_ref]))
    create(unique_index(:kumbukumbu_turn, [:resident_id, :lease_id], where: "lease_id IS NOT NULL"))
    create(index(:kumbukumbu_turn, [:resident_id, :session_key, :runtime_turn_id]))

    projection :kumbukumbu_delegation, scope: :resident do
      add(:delegation_id, :text, null: false)
      add(:session_key, :text, null: false)
      add(:turn_ref, :text, null: false)
      add(:lease_id, :text, null: false)
      add(:household, :text)
      add(:task, :integer)
      add(:act, :text)
      add(:runtime, :text)
      add(:worktree, :text)
      add(:started_at, :utc_datetime_usec, null: false)
      add(:recorded_end_at, :utc_datetime_usec)
      add(:model, :text)
      add(:started, :utc_datetime_usec)
      add(:ended, :utc_datetime_usec)
      add(:outcome, :text)
      add(:reason, :text)
      add(:reset, :utc_datetime_usec)
      add(:brief, :text)
      add(:final_message, :text)
      add(:worker_session_id, :text)
      add(:worker_turn_id, :text)
    end

    create(unique_index(:kumbukumbu_delegation, [:resident_id, :delegation_id]))
    create(index(:kumbukumbu_delegation, [:resident_id, :outcome]))
    create(index(:kumbukumbu_delegation, [:resident_id, :household, :task, :act]))

    projection :kumbukumbu_attempt, scope: :resident do
      add(:session_key, :text, null: false)
      add(:runtime_turn_id, :text, null: false)
      add(:seq, :integer, null: false)
      add(:status, :text, null: false)
      add(:error, :text)
      add(:agent_id, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(
      unique_index(:kumbukumbu_attempt, [:resident_id, :session_key, :runtime_turn_id, :seq])
    )

    projection :kumbukumbu_settlement, scope: :resident do
      add(:session_key, :text, null: false)
      add(:runtime_turn_id, :text, null: false)
      add(:turn_ref, :text)
      add(:terminal, :text)
      add(:n, :integer)
      add(:verdict, :text)
      add(:reset, :utc_datetime_usec)
      add(:settled_at, :utc_datetime_usec)
    end

    create(unique_index(:kumbukumbu_settlement, [:resident_id, :session_key, :runtime_turn_id]))

    projection :kumbukumbu_wake, scope: :resident do
      add(:wake_id, :text, null: false)
      add(:session_key, :text)
      add(:nonce_hash, :text, null: false)
      add(:letter, :integer, null: false)
      add(:via, :text, null: false)
      add(:issued_at, :utc_datetime_usec, null: false)
      add(:answered_turn_ref, :text)
      add(:answered_session_key, :text)
      add(:answered_at, :utc_datetime_usec)
    end

    create(unique_index(:kumbukumbu_wake, [:resident_id, :wake_id]))
    create(index(:kumbukumbu_wake, [:resident_id, :nonce_hash]))
    create(index(:kumbukumbu_wake, [:resident_id, :session_key, :issued_at]))

    alter table(:kumbukumbu_session) do
      add(:ended_at, :utc_datetime_usec)
      add(:end_reason, :text)
    end

    alter table(:kumbukumbu_house_letter) do
      add(:step, :map)
      add(:routed_at, :utc_datetime_usec)
    end
  end
end
