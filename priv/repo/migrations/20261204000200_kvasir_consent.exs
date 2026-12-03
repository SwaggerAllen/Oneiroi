defmodule Oneiroi.Repo.Migrations.KvasirConsent do
  use Ecto.Migration

  import Oneiroi.Migration

  # Kvasir's phases 2 and 3 (kvasir#17–#28; db-access-consent §3–§8): the
  # asks, the machinery's attestations of consent and revocation, the
  # grants, the gate's ledger, the mailbox's evidence store and items,
  # and the emergency windows. Every record table is append-only under
  # `kvasir_refuse_change` (20261204000100); the mailbox's items alone
  # are deleted, by their purge.
  def change do
    projection :kvasir_ask, scope: :resident do
      add(:buffer_id, :string, null: false)
      add(:submission_id, :binary_id, null: false)
      add(:party, :text, null: false)
      add(:ask_hash, :string, null: false)
      add(:asked_at, :utc_datetime_usec, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
    end

    # One buffer, one ask a party, sent once (§3, T-C4).
    create(unique_index(:kvasir_ask, [:buffer_id, :party]))

    projection :kvasir_attestation, scope: :resident do
      add(:id, :binary_id, primary_key: true)
      add(:buffer_id, :string, null: false)
      add(:decision_kind, :string, null: false)
      add(:party, :text, null: false)
      add(:session_key, :string, null: false)
      add(:repository, :text, null: false)
      add(:path, :text, null: false)
      add(:commit_sha, :text, null: false)
      add(:content_digest, :text, null: false)
      add(:attested_at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_attestation, [:resident_id, :buffer_id]))

    projection :kvasir_grant, scope: :resident do
      add(:buffer_id, :string, primary_key: true)
      add(:submission_id, :binary_id, null: false)
      add(:validation_digest, :text, null: false)
      add(:form, :text, null: false)
      add(:credential_id, :string, null: false)
      add(:incident, :text, null: false)
      add(:attestations, {:array, :binary_id}, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
      add(:granted_at, :utc_datetime_usec, null: false)
    end

    projection :kvasir_gate_ledger, scope: :resident do
      add(:id, :binary_id, primary_key: true)
      add(:token_hash, :string, null: false)
      add(:buffer_id, :string, null: false)
      add(:mailbox_id, :string, null: false)
      add(:entry, :text, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_gate_ledger, [:token_hash]))
    create(index(:kvasir_gate_ledger, [:resident_id, :buffer_id]))

    # The mailbox system's own evidence store (§4.4, §7): its acceptance
    # records, written by it alone.
    projection :kvasir_acceptance, scope: :resident do
      add(:id, :binary_id, primary_key: true)
      add(:buffer_id, :string, null: false)
      add(:mailbox_id, :string, null: false)
      add(:token_hash, :string, null: false)
      add(:content_digest, :text, null: false)
      add(:accepted_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kvasir_acceptance, [:buffer_id]))

    projection :kvasir_mailbox_item, scope: :resident do
      add(:mailbox_id, :string, primary_key: true)
      add(:buffer_id, :string, null: false)
      add(:credential_id, :string, null: false)
      add(:incident, :text, null: false)
      add(:ciphertext, :binary, null: false)
      add(:iv, :binary, null: false)
      add(:tag, :binary, null: false)
      add(:delivered_at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_mailbox_item, [:incident]))

    projection :kvasir_emergency, scope: :platform do
      add(:id, :binary_id, primary_key: true)
      add(:credential_id, :string, null: false)
      add(:incident, :text, null: false)
      add(:residents, {:array, :binary_id}, null: false)
      add(:entry, :text, null: false)
      add(:closes_at, :utc_datetime_usec, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_emergency, [:id]))

    alter table(:kvasir_credential) do
      # An emergency credential opens only the emergency path, and an
      # investigator's only the investigator path (§8: separately
      # credentialed).
      add(:role, :string, null: false, default: "investigator")
      # The witness who registered it from Settings (kvasir#25, q8), who
      # alone sees and retires it there; nil for an operator's by hand.
      add(:registered_by, :binary_id)
    end

    for {table, n} <- [
          {"kvasir_ask", "18"},
          {"kvasir_attestation", "20"},
          {"kvasir_grant", "21"},
          {"kvasir_gate_ledger", "22"},
          {"kvasir_acceptance", "24"},
          {"kvasir_emergency", "27"}
        ] do
      execute(
        "CREATE TRIGGER #{table}_unchanged BEFORE UPDATE OR DELETE ON #{table} " <>
          "FOR EACH ROW EXECUTE FUNCTION kvasir_refuse_change('log', '#{n}')",
        "DROP TRIGGER #{table}_unchanged ON #{table}"
      )
    end

    execute(
      """
      ALTER TABLE kvasir_receipt
        DROP CONSTRAINT kvasir_receipt_outcome_check,
        DROP CONSTRAINT kvasir_receipt_actor_check,
        DROP CONSTRAINT kvasir_receipt_cause_check,
        ADD CONSTRAINT kvasir_receipt_outcome_check CHECK (outcome IS NULL OR outcome IN
          ('validated','refused','completed','failed','revoked_in_flight','released_before_revocation')),
        ADD CONSTRAINT kvasir_receipt_actor_check CHECK (actor IN ('custody','gate','mailbox','machinery')),
        ADD CONSTRAINT kvasir_receipt_cause_check CHECK (cause IS NULL OR cause IN
          ('refused','expired','revoked','consumed','key_lost'))
      """,
      """
      ALTER TABLE kvasir_receipt
        DROP CONSTRAINT kvasir_receipt_outcome_check,
        DROP CONSTRAINT kvasir_receipt_actor_check,
        DROP CONSTRAINT kvasir_receipt_cause_check,
        ADD CONSTRAINT kvasir_receipt_outcome_check CHECK (outcome IS NULL OR outcome IN
          ('validated','refused','completed','failed')),
        ADD CONSTRAINT kvasir_receipt_actor_check CHECK (actor IN ('custody','gate','mailbox')),
        ADD CONSTRAINT kvasir_receipt_cause_check CHECK (cause IS NULL OR cause IN
          ('refused','expired','revoked','consumed'))
      """
    )
  end
end
