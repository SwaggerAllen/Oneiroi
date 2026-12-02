defmodule Oneiroi.Repo.Migrations.KumbukumbuRetrievalCount do
  use Ecto.Migration
  import Oneiroi.Migration

  # Retrieval's counts per target, kept as the uses are recorded
  # (kumbukumbu#123): `retrieval_counts/1` aggregated every row of
  # `kumbukumbu_retrieval_use` on each read, and that table, a row a use
  # and some 26 a turn, had read 5.19 billion tuples in production by
  # 2026-12-01. The uses stay; this is their sum, per resident, party
  # and target, scoped both ways as the uses are, so a witness's read is
  # still the sessions he is party to.
  #
  # The key is `party`, the use's `account_id` when it was recorded, and
  # not `account_id` itself: a fork's row copy rewrites every
  # `account_id` of hers to the copy's one id (`LogCopy.rows/6`), which
  # would fold two parties' counts for one target onto one key and refuse
  # the copy. `account_id` starts equal to `party` and is what the policy
  # reads.
  #
  # The backfill is one INSERT ... SELECT ... GROUP BY over the uses
  # (1.82M rows in production): it holds only an ACCESS SHARE lock on
  # `kumbukumbu_retrieval_use`, which blocks no insert, for the seconds
  # the aggregate takes, and nothing inserts meanwhile anyway: the
  # service has a disk, so a deploy stops the old instance before this
  # migration runs (render.yaml), and no projector folds a use between
  # the sum and the code that keeps it.
  def up do
    projection :kumbukumbu_retrieval_count, scope: :both do
      add(:party, :binary_id, null: false)
      add(:target, :text, null: false)
      add(:considered, :integer, null: false, default: 0)
      add(:returned, :integer, null: false, default: 0)
      add(:carried, :integer, null: false, default: 0)
      add(:used, :integer, null: false, default: 0)
      add(:last_returned_at, :utc_datetime_usec)
      add(:last_used_at, :utc_datetime_usec)
    end

    create(unique_index(:kumbukumbu_retrieval_count, [:resident_id, :party, :target]))

    # Under the platform scope, as every cross-tenant write is.
    execute("SET LOCAL oneiroi.scope = 'platform'")

    execute(backfill())
  end

  # The same arithmetic as the fold's (`Store.count_uses/1`): a section
  # carried on every turn (`promised`) is counted apart (kumbukumbu#52).
  # Public for the test that holds it to the uses.
  @doc false
  def backfill,
    do: """
    INSERT INTO kumbukumbu_retrieval_count
      (resident_id, account_id, party, target, considered, returned, carried, used,
       last_returned_at, last_used_at)
    SELECT resident_id, account_id, account_id, target,
           count(*) FILTER (WHERE stage = 'considered' AND via <> 'promised'),
           count(*) FILTER (WHERE stage = 'returned' AND via <> 'promised'),
           count(*) FILTER (WHERE stage = 'returned' AND via = 'promised'),
           count(*) FILTER (WHERE stage = 'used'),
           max(at) FILTER (WHERE stage = 'returned'),
           max(at) FILTER (WHERE stage = 'used')
      FROM kumbukumbu_retrieval_use
     GROUP BY resident_id, account_id, target
    """

  def down do
    drop(table(:kumbukumbu_retrieval_count))
  end
end
