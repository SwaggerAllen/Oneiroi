defmodule Oneiroi.Repo.Migrations.KvasirWall do
  use Ecto.Migration

  # Kvasir's tables walled off from the application (kvasir#33; Andrew,
  # 2026-12-03): the application role keeps no privilege on any of them,
  # default or explicit, and only the five component logins and
  # kvasir_reader reach them, each with exactly what it needs.
  #
  # `oneiroi_app` becomes a member of each component role WITH INHERIT
  # FALSE, SET TRUE (Postgres 16): it may `SET ROLE` to one, which is how
  # a component configured `shared` runs on the application's pool, but
  # holds none of its privileges as itself.
  @tables ~w(kvasir_credential kvasir_mint kvasir_submission kvasir_buffer kvasir_receipt
             kvasir_ask kvasir_attestation kvasir_grant kvasir_gate_ledger kvasir_acceptance
             kvasir_mailbox_item kvasir_emergency)

  # What each role holds beyond 20261204000300's grants: the machinery's
  # and the emergency path's table work runs as custody (kvasir#33), and
  # the receipts are read by the gate, which renders and serves them
  # holding no content (kvasir#32).
  @more [
    {"kvasir_custody", "INSERT ON kvasir_ask, kvasir_attestation"},
    {"kvasir_custody", "SELECT, INSERT ON kvasir_emergency"},
    {"kvasir_gate", "SELECT ON kvasir_receipt"}
  ]

  @roles ~w(kvasir_custody kvasir_gate kvasir_mailbox kvasir_mint kvasir_registry)

  def up do
    # A prefetch that could not store its buffer (kvasir#34) is a sixth
    # destruction cause.
    execute("""
    ALTER TABLE kvasir_receipt DROP CONSTRAINT kvasir_receipt_cause_check,
      ADD CONSTRAINT kvasir_receipt_cause_check CHECK (cause IS NULL OR cause IN
        ('refused','expired','revoked','consumed','key_lost','failed'))
    """)

    for t <- @tables, do: execute("REVOKE ALL ON #{t} FROM oneiroi_app")
    for {role, g} <- @more, do: execute("GRANT #{g} TO #{role}")

    for role <- @roles,
        do: execute("GRANT #{role} TO oneiroi_app WITH INHERIT FALSE, SET TRUE")
  end

  def down do
    for role <- @roles, do: execute("REVOKE #{role} FROM oneiroi_app")
    for {role, g} <- @more, do: execute("REVOKE #{g} FROM #{role}")

    for t <- @tables,
        do: execute("GRANT SELECT, INSERT, UPDATE, DELETE ON #{t} TO oneiroi_app")
  end
end
