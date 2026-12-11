defmodule Oneiroi.Repo.Migrations.SeshatMemoryReports do
  use Ecto.Migration
  import Oneiroi.Migration

  # The memory door (seshat#134 to #141, gaia#68): her filings with their
  # private parts and the platform report as sent, his correction
  # proposals, the durable notices and the domain owners' consents. The
  # dyad's alone, under her resident scope; folded from
  # `memory-reports-<resident_id>`.
  def change do
    projection :seshat_memory_filing, scope: :resident do
      add(:number, :integer, null: false)
      add(:key, :text, null: false)
      add(:kind, :string, null: false)
      add(:subject, :text)
      add(:record_kind, :string)
      add(:how, :string)
      add(:base, :string)
      add(:version, :string)
      add(:old, :text)
      add(:new, :text)
      add(:reason, :string, null: false)
      add(:other, :text)
      add(:account, :text)
      add(:what, :text)
      add(:looked, {:array, :map})
      add(:found, :text)
      add(:report, :map, null: false)
      add(:notice_to, :string)
      add(:proposal, :integer)
      add(:proposer, :map)
      add(:filed_by, :string, null: false)
      add(:filed_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:seshat_memory_filing, [:resident_id, :number]))
    create(index(:seshat_memory_filing, [:resident_id, :subject]))

    projection :seshat_memory_proposal, scope: :resident do
      add(:number, :integer, null: false)
      add(:subject, :text, null: false)
      add(:record_kind, :string, null: false)
      add(:how, :string, null: false)
      add(:base, :string)
      add(:old, :text, null: false)
      add(:new, :text, null: false)
      add(:reason, :string, null: false)
      add(:other, :text)
      add(:account, :text, null: false)
      add(:proposed_by, :string)
      add(:proposed_at, :utc_datetime_usec, null: false)
      add(:state, :string, null: false)
      add(:filing, :integer)
      add(:answer_note, :text)
      add(:answered_at, :utc_datetime_usec)
    end

    create(unique_index(:seshat_memory_proposal, [:resident_id, :number]))

    projection :seshat_memory_notice, scope: :resident do
      add(:id, :string, null: false)
      add(:kind, :string, null: false)
      add(:to, :string, null: false)
      add(:filing, :integer)
      add(:subject, :text)
      add(:record_kind, :string)
      add(:reason, :string)
      add(:path, :text)
      add(:hash, :string)
      add(:at, :utc_datetime_usec, null: false)
      add(:read_at, :utc_datetime_usec)
    end

    create(unique_index(:seshat_memory_notice, [:resident_id, :id]))

    projection :seshat_memory_consent, scope: :resident do
      add(:person, :string, null: false)
      add(:domain, :string, null: false)
      add(:given, :boolean, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:seshat_memory_consent, [:resident_id, :person, :domain]))
  end
end
