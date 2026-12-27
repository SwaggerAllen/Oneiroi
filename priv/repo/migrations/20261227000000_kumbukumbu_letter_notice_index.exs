defmodule Oneiroi.Repo.Migrations.KumbukumbuLetterNoticeIndex do
  use Ecto.Migration

  # The notice that reported a letter (kumbukumbu#142), read beside each
  # letter an inbox, a waiting answer or a read by number returns
  # (kumbukumbu/letters#2): with her and the letter it reports named, a
  # probe of the few notices she has rather than a scan of her letters.
  # Built concurrently, as the read indexes are
  # (20261222100000_tenant_predicate_indexes.exs), so the turns writing
  # letters never wait on the build.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS kumbukumbu_house_letter_resident_notice_index " <>
        "ON kumbukumbu_house_letter (resident_id, notice_of) WHERE notice_of IS NOT NULL",
      [],
      timeout: :infinity
    )
  end

  def down do
    repo().query!("DROP INDEX CONCURRENTLY IF EXISTS kumbukumbu_house_letter_resident_notice_index")
  end
end
