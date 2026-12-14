defmodule Oneiroi.Repo.Migrations.Truss do
  use Ecto.Migration
  import Oneiroi.Migration

  # The truss daemon's platform end (truss#3 to #6). Every table is the
  # account's: a daemon is registered by the witness, and what it reports
  # (its coders, its prompts) is his to read.
  def change do
    # A registered daemon: its token (by hash, Gaia's), the machine it was
    # registered for, the daemon id its first hello pinned, and whether it
    # holds the socket now, since when.
    projection :truss_daemon, scope: :account do
      add(:token_hash, :string, primary_key: true)
      add(:machine, :text, null: false)
      add(:daemon_id, :string)
      add(:version, :text)
      add(:online, :boolean, null: false, default: false)
      add(:since, :utc_datetime_usec, null: false)
    end

    # Each primary coder a daemon reports, as of its last hello or state.
    projection :truss_coder, scope: :account do
      add(:token_hash, :string, null: false)
      add(:slug, :string, null: false)
      add(:runtime, :text, null: false)
      add(:session_key, :string)
      add(:idle, :boolean, null: false)
      add(:seen_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:truss_coder, [:token_hash, :slug, :runtime]))

    # A permission prompt as it stands, written by the service as its
    # events are recorded. The raw nonce is kept here only until the
    # prompt settles (the events hold its hash), because the answer must
    # carry it back to the waiting hook.
    projection :truss_permission, scope: :both do
      add(:request_id, :string, primary_key: true)
      add(:token_hash, :string, null: false)
      add(:nonce, :text)
      add(:slug, :string, null: false)
      add(:runtime, :text, null: false)
      add(:tool, :text, null: false)
      add(:summary, :text, null: false)
      add(:role, :string, null: false)
      add(:session_key, :string)
      add(:turn_ref, :string)
      add(:delegation_id, :string)
      add(:household, :text)
      add(:task, :integer)
      add(:act, :text)
      add(:state, :string, null: false)
      add(:decision, :text)
      add(:answered_by, :string)
      add(:reason, :text)
      add(:answer_msg_id, :string)
      add(:answer_acked, :boolean, null: false, default: false)
      add(:outcome, :text)
      add(:requested_at, :utc_datetime_usec, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
      add(:settled_at, :utc_datetime_usec)
    end

    create(index(:truss_permission, [:resident_id, :state]))
    create(index(:truss_permission, [:state, :expires_at]))

    # What each daemon's messages caused, by msg_id, for a day
    # (truss#4): a repeat is acknowledged again and its reply re-sent.
    projection :truss_received, scope: :account do
      add(:token_hash, :string, null: false)
      add(:msg_id, :string, null: false)
      add(:reply, :text)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:truss_received, [:token_hash, :msg_id]))
    create(index(:truss_received, [:at]))

    # A wake sent for a held letter (truss#5): to which daemon and
    # conversation, its message id until acknowledged, and what the daemon
    # answered. A letter has at most one wake standing; a busy or typing
    # pane's leaves it to be sent again on the next idle.
    projection :truss_wake, scope: :both do
      add(:wake_id, :string, primary_key: true)
      add(:token_hash, :string, null: false)
      add(:slug, :string, null: false)
      add(:runtime, :text, null: false)
      add(:session_key, :string)
      add(:letter, :integer, null: false)
      add(:msg_id, :string, null: false)
      add(:acked, :boolean, null: false, default: false)
      add(:outcome, :text)
      add(:sent_at, :utc_datetime_usec, null: false)
      add(:answered_at, :utc_datetime_usec)
    end

    create(index(:truss_wake, [:resident_id, :session_key, :letter]))
    create(index(:truss_wake, [:token_hash, :acked]))
  end
end
