defmodule Oneiroi.Repo.Migrations.KumbukumbuMessageEmbeddedAt do
  use Ecto.Migration

  # A message marks itself embedded (kumbukumbu#131). The passage worker
  # found the messages waiting by anti-joining every message of a
  # resident's to `kumbukumbu_passage` on the full key and part 0, and
  # the row policy (a three-way OR, never an index condition) read the
  # whole table first: some 370k messages against 141k passages every
  # ten minutes per resident. In production it held a connection past
  # the 15 s ownership timeout six times from 2026-12-03 20:00 to
  # 2026-12-04 08:20 UTC and once timed out a witness's turn.
  #
  # `embedded_at` is nullable and has no default, so adding it rewrites
  # nothing. The backfill marks every message whose first passage is
  # put, with that passage's `at`, in batches of @batch passages walked
  # in the passage table's own key order, each its own transaction, so
  # no statement holds many rows' locks or runs long; nothing writes
  # meanwhile anyway (the service has a disk, so a deploy stops the old
  # instance before this runs, render.yaml). Then the partial index of
  # the unmarked alone, built concurrently: once the backfill has run it
  # holds only the messages still waiting, and the worker's read is a
  # range of it.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @batch 5_000

  def up do
    repo().query!("ALTER TABLE kumbukumbu_message ADD COLUMN IF NOT EXISTS embedded_at timestamp")
    backfill(repo())

    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS kumbukumbu_message_unembedded_index " <>
        "ON kumbukumbu_message (resident_id, sent_at) " <>
        "WHERE embedded_at IS NULL AND role IN ('user', 'assistant') AND content <> ''",
      [],
      timeout: :infinity
    )
  end

  def down do
    repo().query!("DROP INDEX CONCURRENTLY IF EXISTS kumbukumbu_message_unembedded_index")
    repo().query!("ALTER TABLE kumbukumbu_message DROP COLUMN IF EXISTS embedded_at")
  end

  @doc """
  Marks every message whose first passage is put, `size` passages at a
  time, each batch in its own transaction under the platform scope;
  how many messages it marked. Public for the test that holds it to the
  passages.
  """
  def backfill(repo, size \\ @batch) do
    step(repo, size, ["00000000-0000-0000-0000-000000000000", "", "0001-01-01 00:00:00", ""], 0)
  end

  defp step(repo, size, cursor, marked) do
    {:ok, %{rows: [[read, n, last]]}} =
      repo.transaction(
        fn ->
          # Under the platform scope, as every cross-tenant write is.
          repo.query!("SET LOCAL oneiroi.scope = 'platform'")
          repo.query!(batch_sql(), cursor ++ [size], timeout: :infinity)
        end,
        timeout: :infinity
      )

    if read < size, do: marked + n, else: step(repo, size, last, marked + n)
  end

  # The next `$5` first passages after the cursor `($1..$4)`, as text,
  # in the unique index's order, and the messages they belong to marked; the
  # batch's count, the marked count and its last key, the next cursor.
  defp batch_sql,
    do: """
    WITH batch AS MATERIALIZED (
      SELECT resident_id, session_key, sent_at, hash, at
        FROM kumbukumbu_passage
       WHERE (resident_id, session_key, sent_at, hash) > ($1::text::uuid, $2::text, $3::text::timestamp, $4::text)
         AND part = 0
       ORDER BY resident_id, session_key, sent_at, hash
       LIMIT $5
    ),
    marked AS (
      UPDATE kumbukumbu_message m
         SET embedded_at = b.at
        FROM batch b
       WHERE m.resident_id = b.resident_id AND m.session_key = b.session_key
         AND m.sent_at = b.sent_at AND m.hash = b.hash AND m.embedded_at IS NULL
      RETURNING 1
    )
    SELECT (SELECT count(*) FROM batch),
           (SELECT count(*) FROM marked),
           (SELECT ARRAY[resident_id::text, session_key, sent_at::text, hash]
              FROM batch ORDER BY resident_id DESC, session_key DESC, sent_at DESC, hash DESC
             LIMIT 1)
    """
end
