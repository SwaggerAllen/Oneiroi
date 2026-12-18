defmodule Oneiroi.Repo.Migrations.KumbukumbuLetterNamedIndex do
  use Ecto.Migration

  # A coder letter's delivery (kumbukumbu#169) asks for the first turn of
  # its conversation whose context carried a letters section after it
  # arrived: `kumbukumbu_context_injection` by session, label and time.
  # No index held those columns, so each ask read the whole table, and
  # the queue's task and waiting pages ask it once per live binding (123
  # in one request). In production on 2026-12-18, while turns wrote the
  # same table, each ask ran into the 15 s statement timeout and the
  # pages timed out. Leads with the column the read names, as
  # 20261201000200's indexes do, so it serves every scope.
  #
  # Built concurrently, so the turns writing this table never wait on it.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    execute("""
    CREATE INDEX CONCURRENTLY IF NOT EXISTS kumbukumbu_context_injection_session_label_index
    ON kumbukumbu_context_injection (session_key, label, at)
    """)
  end

  def down do
    execute("DROP INDEX CONCURRENTLY IF EXISTS kumbukumbu_context_injection_session_label_index")
  end
end
