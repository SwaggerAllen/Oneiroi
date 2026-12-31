defmodule Oneiroi.Repo.Migrations.KumbukumbuRetrievalUseSessionIndex do
  use Ecto.Migration

  # A session made private (kumbukumbu#28) rekeys the session's retrieval
  # uses to her in the conversations projection, by resident and session
  # key: with no index on the pair, the update read every use of hers (a
  # resident with years of turns holds most of the table), on every
  # SessionMadePrivate, inside a strong projection, so every strong
  # dispatch on the platform waited on it (2026-12-31). Built
  # concurrently, as the read indexes are
  # (20261222100000_tenant_predicate_indexes.exs), so the turns writing
  # uses never wait on the build.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS kumbukumbu_retrieval_use_resident_session_index " <>
        "ON kumbukumbu_retrieval_use (resident_id, session_key)",
      [],
      timeout: :infinity
    )
  end

  def down do
    repo().query!(
      "DROP INDEX CONCURRENTLY IF EXISTS kumbukumbu_retrieval_use_resident_session_index"
    )
  end
end
