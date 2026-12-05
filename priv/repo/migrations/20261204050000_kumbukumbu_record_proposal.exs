defmodule Oneiroi.Repo.Migrations.KumbukumbuRecordProposal do
  use Ecto.Migration
  import Oneiroi.Migration

  # The witness's classification proposals on her records waiting on her
  # answer (kumbukumbu#135): the latest per record, cleared when she
  # answers. Ids and domains only, never the words.
  def change do
    projection :kumbukumbu_record_proposal, scope: :resident do
      add(:kind, :string, null: false)
      add(:record_id, :string, null: false)
      add(:person, :text)
      add(:domain, :string)
      add(:note, :text)
      add(:proposed_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_record_proposal, [:resident_id, :kind, :record_id]))
  end
end
