defmodule Oneiroi.Repo.Migrations.KumbukumbuMessageCountIndex do
  use Ecto.Migration

  # A session's message count reads the index alone (kumbukumbu#139).
  # The count names the session, which the order index
  # (20261201000200) finds, but the row policy, a three-way OR, needs
  # each row's `resident_id` and `account_id`, which that index does
  # not hold, so every row's heap page was read to check it. On a
  # resident's main chat of ~134k messages in production that was a
  # bitmap heap scan of 14,488 blocks, 4.4 s quiet; under load it
  # passed the pool's 15 s ownership timeout and the turn's task died
  # on the cancel (57014), some thirty times from 2026-12-02. This index
  # holds the policy's columns beside the key, so the count is an index
  # only scan.
  #
  # Built concurrently, as the read indexes were, so the turns writing
  # the table never wait on the build.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS kumbukumbu_message_session_count_index " <>
        "ON kumbukumbu_message (session_key) INCLUDE (resident_id, account_id)",
      [],
      timeout: :infinity
    )
  end

  def down do
    repo().query!("DROP INDEX CONCURRENTLY IF EXISTS kumbukumbu_message_session_count_index")
  end
end
