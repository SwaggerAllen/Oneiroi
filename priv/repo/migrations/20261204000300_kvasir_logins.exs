defmodule Oneiroi.Repo.Migrations.KvasirLogins do
  use Ecto.Migration

  # One database login a component (kvasir#17; Andrew, 2026-12-03, q2:
  # "I don't think this needs a separate deployable per component, at
  # least for now"). Each role can log in, cannot bypass row-level
  # security, and holds exactly what its component touches. Created
  # idempotently, with no password: an operator sets each role's
  # password and puts its URL in KVASIR_<COMPONENT>_DATABASE_URL
  # (systems/kvasir.md, the ops steps). A role is cluster-wide, so the
  # down migration revokes and keeps it.
  @grants %{
    "kvasir_custody" => [
      "SELECT, INSERT, DELETE ON kvasir_submission, kvasir_buffer",
      "SELECT, INSERT ON kvasir_receipt, kvasir_grant",
      "SELECT ON kvasir_ask, kvasir_attestation, kvasir_acceptance"
    ],
    "kvasir_gate" => [
      "SELECT ON kvasir_grant, kvasir_attestation, kvasir_submission, kvasir_ask",
      "SELECT (buffer_id, content_digest, resident_id) ON kvasir_buffer",
      "SELECT, INSERT ON kvasir_gate_ledger, kvasir_receipt"
    ],
    "kvasir_mailbox" => [
      "SELECT, INSERT ON kvasir_acceptance, kvasir_receipt",
      "SELECT, INSERT, DELETE ON kvasir_mailbox_item",
      "SELECT (buffer_id, content_digest, resident_id) ON kvasir_buffer",
      "SELECT ON kvasir_attestation"
    ],
    "kvasir_mint" => ["SELECT, INSERT ON kvasir_mint"],
    "kvasir_registry" => ["SELECT, INSERT, UPDATE ON kvasir_credential"]
  }

  def up do
    for {role, grants} <- @grants do
      execute("""
      DO $$
      BEGIN
        IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '#{role}') THEN
          CREATE ROLE #{role} LOGIN NOBYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE;
        END IF;
      END
      $$;
      """)

      for g <- grants, do: execute("GRANT #{g} TO #{role}")
    end

    # Custody's executor takes the read-only role (kvasir#5).
    execute("GRANT kvasir_reader TO kvasir_custody")
  end

  def down do
    for {role, grants} <- @grants, g <- grants do
      execute("REVOKE #{g} FROM #{role}")
    end

    execute("REVOKE kvasir_reader FROM kvasir_custody")
  end
end
