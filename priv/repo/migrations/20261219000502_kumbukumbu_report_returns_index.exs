defmodule Oneiroi.Repo.Migrations.KumbukumbuReportReturnsIndex do
  use Ecto.Migration

  # RetrievalRecorded folds on the strong path. Keep inserts running throughout.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS kumbukumbu_report_returns " <>
        "ON kumbukumbu_retrieval_use (resident_id, at) WHERE reports IS NOT NULL",
      [],
      timeout: :infinity
    )
  end

  def down do
    repo().query!("DROP INDEX CONCURRENTLY IF EXISTS kumbukumbu_report_returns")
  end
end
