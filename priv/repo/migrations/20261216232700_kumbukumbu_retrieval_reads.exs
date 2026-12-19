defmodule Oneiroi.Repo.Migrations.KumbukumbuRetrievalReads do
  use Ecto.Migration

  def up do
    alter table(:kumbukumbu_retrieval_count) do
      add(:read, :integer, null: false, default: 0)
      add(:last_read_at, :utc_datetime_usec)
    end

    execute("SET LOCAL oneiroi.scope = 'platform'")
    Enum.each(backfill(), &execute/1)
  end

  @doc false
  def backfill, do: [read_stage(), read_counts()]

  defp read_stage do
    """
    UPDATE kumbukumbu_retrieval_use
       SET stage = 'read'
     WHERE stage = 'used'
       AND via IN ('bookmark_open', 'library_read', 'writing_get', 'source_read', 'repo_read')
    """
  end

  # A custody copy can preserve several historical party buckets while
  # rewriting their account_id to one reader. Recompute the affected
  # stages once per visible scope and store them in just one bucket.
  defp read_counts do
    """
    WITH counts AS (
      SELECT resident_id, account_id, target,
             count(*) FILTER (WHERE stage = 'read') AS reads,
             count(*) FILTER (WHERE stage = 'used') AS uses,
             max(at) FILTER (WHERE stage = 'read') AS last_read_at,
             max(at) FILTER (WHERE stage = 'used') AS last_used_at
        FROM kumbukumbu_retrieval_use
       WHERE stage IN ('read', 'used')
       GROUP BY resident_id, account_id, target
      HAVING bool_or(stage = 'read')
    ), buckets AS (
      SELECT c.resident_id, c.account_id, c.target, min(c.party::text)::uuid AS keeper
        FROM kumbukumbu_retrieval_count AS c
        JOIN counts USING (resident_id, account_id, target)
       GROUP BY c.resident_id, c.account_id, c.target
    )
    UPDATE kumbukumbu_retrieval_count AS c
       SET read = CASE WHEN c.party = b.keeper THEN counts.reads ELSE 0 END,
           used = CASE WHEN c.party = b.keeper THEN counts.uses ELSE 0 END,
           last_read_at = CASE WHEN c.party = b.keeper THEN counts.last_read_at END,
           last_used_at = CASE WHEN c.party = b.keeper THEN counts.last_used_at END
      FROM counts JOIN buckets AS b USING (resident_id, account_id, target)
     WHERE c.resident_id = counts.resident_id AND c.account_id = counts.account_id
       AND c.target = counts.target
    """
  end

  def down, do: raise("retrieval reads are distinguished permanently")
end
