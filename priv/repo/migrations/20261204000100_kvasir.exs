defmodule Oneiroi.Repo.Migrations.Kvasir do
  use Ecto.Migration

  import Oneiroi.Migration

  # Kvasir, custody (kvasir#3–#14; db-access-consent §4–§7, phase 1): the
  # credential registry, the mint log, the signed submissions, the
  # write-once buffer store and the receipts feed, and the read-only
  # role the executor runs as. No table here holds a key: the per-buffer
  # keys live outside the database (kvasir#10), so a backup holds
  # ciphertext only.
  def change do
    # The investigators' registered credentials (§3): read by custody
    # and the mint, written by the platform's operators alone.
    projection :kvasir_credential, scope: :platform do
      add(:id, :string, primary_key: true)
      add(:investigator, :text, null: false)
      add(:public_key, :binary, null: false)
      add(:active, :boolean, null: false, default: true)
      add(:registered_at, :utc_datetime_usec, null: false)
    end

    # The mint log (§5.2): one content-free record per mint, append-only,
    # at most one per submission identity.
    projection :kvasir_mint, scope: :platform do
      add(:buffer_id, :string, primary_key: true)
      add(:submission_hash, :string, null: false)
      add(:validation_digest, :text, null: false)
      add(:correlation_ref, :string)
      add(:minted_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kvasir_mint, [:submission_hash]))

    # The signed submissions (§3, §12 step 1): the canonical bytes and
    # the signature as the investigator sent them, never rewritten.
    projection :kvasir_submission, scope: :resident do
      add(:id, :binary_id, primary_key: true)
      add(:credential_id, :string, null: false)
      add(:submission_ref, :string, null: false)
      add(:canonical, :binary, null: false)
      add(:signature, :binary, null: false)
      add(:operation_version, :text)
      add(:validation_digest, :text)
      add(:state, :string, null: false)
      add(:rule_kind, :string)
      add(:buffer_id, :string)
      add(:submitted_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kvasir_submission, [:credential_id, :submission_ref]))

    # The buffer store (§5.1–5.3): one buffer per request, the
    # write-once record of id, content digest and ciphertext.
    projection :kvasir_buffer, scope: :resident do
      add(:buffer_id, :string, primary_key: true)
      add(:submission_id, :binary_id, null: false)
      add(:content_digest, :text, null: false)
      add(:ciphertext, :binary, null: false)
      add(:iv, :binary, null: false)
      add(:tag, :binary, null: false)
      add(:created_at, :utc_datetime_usec, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_buffer, [:expires_at]))

    # The receipts feed (§7): content-free by its columns, every value
    # an id, a digest, an enum or an instant.
    projection :kvasir_receipt, scope: :resident do
      add(:id, :binary_id, primary_key: true)
      add(:submission_id, :binary_id, null: false)
      add(:buffer_id, :string)
      add(:receipt_kind, :string, null: false)
      add(:phase, :text, null: false)
      add(:outcome, :text)
      add(:reason_kind, :string)
      add(:cause, :text)
      add(:form, :text)
      add(:actor, :text, null: false)
      add(:intent_id, :binary_id)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_receipt, [:resident_id, :at]))
    create(index(:kvasir_receipt, [:intent_id]))

    execute(
      """
      ALTER TABLE kvasir_receipt
        ADD CONSTRAINT kvasir_receipt_kind_check CHECK (receipt_kind IN
          ('request','prefetch','consent_set','grant','denial','destruction','authorization',
           'release','acceptance','revocation','emergency','denied','repeat')),
        ADD CONSTRAINT kvasir_receipt_phase_check CHECK (phase IN ('intent','outcome')),
        ADD CONSTRAINT kvasir_receipt_outcome_check CHECK (outcome IS NULL OR outcome IN
          ('validated','refused','completed','failed')),
        ADD CONSTRAINT kvasir_receipt_reason_check CHECK (reason_kind IS NULL OR reason_kind ~ '^kvasir_[a-z_]{1,60}$'),
        ADD CONSTRAINT kvasir_receipt_cause_check CHECK (cause IS NULL OR cause IN
          ('refused','expired','revoked','consumed')),
        ADD CONSTRAINT kvasir_receipt_form_check CHECK (form IS NULL OR form IN ('boolean','span','full')),
        ADD CONSTRAINT kvasir_receipt_actor_check CHECK (actor IN ('custody','gate','mailbox')),
        ADD CONSTRAINT kvasir_receipt_buffer_check CHECK (buffer_id IS NULL OR buffer_id ~ '^[0-9A-HJKMNP-TV-Z]{26}$')
      """,
      """
      ALTER TABLE kvasir_receipt
        DROP CONSTRAINT kvasir_receipt_kind_check, DROP CONSTRAINT kvasir_receipt_phase_check,
        DROP CONSTRAINT kvasir_receipt_outcome_check, DROP CONSTRAINT kvasir_receipt_reason_check,
        DROP CONSTRAINT kvasir_receipt_cause_check, DROP CONSTRAINT kvasir_receipt_form_check,
        DROP CONSTRAINT kvasir_receipt_actor_check, DROP CONSTRAINT kvasir_receipt_buffer_check
      """
    )

    # Append-only and write-once (§5.2, §7): an UPDATE is refused on all
    # four; a DELETE only under the platform scope, which a fork's
    # discard (sima-qian#73) and the receipts' never-rewrite rule both
    # read: custody destroys a buffer under the resident's scope, so the
    # buffer table alone admits a resident-scoped DELETE.
    execute(
      """
      CREATE FUNCTION kvasir_refuse_change() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'DELETE' AND (TG_ARGV[0] = 'buffer'
            OR current_setting('oneiroi.scope', true) = 'platform') THEN
          RETURN OLD;
        END IF;
        RAISE EXCEPTION 'kvasir: % is % (kvasir#%)', TG_TABLE_NAME,
          CASE WHEN TG_ARGV[0] = 'buffer' THEN 'write-once' ELSE 'append-only' END, TG_ARGV[1]
          USING ERRCODE = 'insufficient_privilege';
      END
      $$
      """,
      "DROP FUNCTION kvasir_refuse_change()"
    )

    for {table, how, n} <- [
          {"kvasir_mint", "log", "5"},
          {"kvasir_submission", "log", "4"},
          {"kvasir_buffer", "buffer", "7"},
          {"kvasir_receipt", "log", "10"}
        ] do
      execute(
        "CREATE TRIGGER #{table}_unchanged BEFORE UPDATE OR DELETE ON #{table} " <>
          "FOR EACH ROW EXECUTE FUNCTION kvasir_refuse_change('#{how}', '#{n}')",
        "DROP TRIGGER #{table}_unchanged ON #{table}"
      )
    end

    # The executor's role (§4.1, kvasir#5): read-only, without BYPASSRLS,
    # SELECT on the registry's relations alone, and taken by the
    # application role (`oneiroi_app`) with SET LOCAL ROLE inside the
    # executor's read-only transaction. Created idempotently, as the
    # application role is (20261026000003): a role is cluster-wide, and a
    # credential without CREATEROLE fails this migration loudly, the
    # deploy stopping with the previous release serving.
    execute(
      """
      DO $$
      BEGIN
        IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'kvasir_reader') THEN
          CREATE ROLE kvasir_reader NOLOGIN NOBYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE;
        END IF;
      END
      $$;
      """,
      # A role is cluster-wide and another database may use it: kept.
      "SELECT 1"
    )

    execute(
      "GRANT SELECT ON kumbukumbu_message, kumbukumbu_session TO kvasir_reader",
      "REVOKE SELECT ON kumbukumbu_message, kumbukumbu_session FROM kvasir_reader"
    )

    execute("GRANT kvasir_reader TO oneiroi_app", "REVOKE kvasir_reader FROM oneiroi_app")
  end
end
