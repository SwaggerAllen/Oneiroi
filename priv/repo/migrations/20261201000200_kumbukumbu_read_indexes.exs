defmodule Oneiroi.Repo.Migrations.KumbukumbuReadIndexes do
  use Ecto.Migration

  # The conversation tables' reads name a session, a turn or a span of
  # time, and never the resident: the row policy is a three-way OR
  # (platform, or resident, or account), so it is never an index
  # condition, and every index here led with `resident_id`. Postgres 16
  # either read the whole of such an index for the second column or, where
  # no index held the column at all, the whole table. In production on
  # 2026-12-01 (0.5 CPU, 1 GB, 256 MB of shared buffers) that was 5.19
  # billion tuples read from `kumbukumbu_retrieval_use` in 15,725 seq
  # scans, 2.0 billion from `kumbukumbu_context_injection` and 1.0 billion
  # from `kumbukumbu_message`, at a heap cache hit under 50%, and the
  # witness's `GET sessions/:key` averaged 12.5 s of database time. Each
  # index leads with the column the read names, so it serves every scope;
  # the policy filters the handful of rows it finds.
  #
  # Built concurrently, as the event store's was (20261127000100), so the
  # turns writing these tables never wait on the build.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @indexes [
    # A turn's injections and fingerprints (the inspector), and the
    # chat's "drew on" counts for the turns on a page.
    {"kumbukumbu_context_injection_turn_index", "kumbukumbu_context_injection (turn_ref, position)"},
    # What a turn's feedback said it used (kumbukumbu#112), read per
    # record by the label pass: a few rows of the table, so a partial index.
    {"kumbukumbu_retrieval_use_feedback_index",
     "kumbukumbu_retrieval_use (turn_ref) WHERE via = 'feedback' AND stage = 'used'"},
    # A conversation's messages in order: every transcript page, the
    # brain's live transcript, the unread count.
    {"kumbukumbu_message_session_order_index",
     "kumbukumbu_message (session_key, sequence, position)"},
    # A turn's messages (labels, sealing).
    {"kumbukumbu_message_turn_index", "kumbukumbu_message (turn_ref)"},
    # Messages in a span of time: the nightly pass, the label and
    # backfill passes, tool counts, the free-time floor, the day views.
    {"kumbukumbu_message_sent_at_index", "kumbukumbu_message (sent_at)"}
  ]

  def up do
    for {name, on} <- @indexes,
        do: execute("CREATE INDEX CONCURRENTLY IF NOT EXISTS #{name} ON #{on}")
  end

  def down do
    for {name, _on} <- @indexes, do: execute("DROP INDEX CONCURRENTLY IF EXISTS #{name}")
  end
end
