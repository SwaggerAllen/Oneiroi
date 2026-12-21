defmodule Oneiroi.Repo.Migrations.ParagraphRecall do
  use Ecto.Migration

  # A fresh mark and partial index feed the existing bounded worker. Keep
  # old passages searchable until each message's replacement commits.
  def change do
    rename(table(:kumbukumbu_message), :embedded_at, to: :packed_at)

    alter table(:kumbukumbu_message) do
      add(:embedded_at, :utc_datetime_usec)
    end

    create(
      index(:kumbukumbu_message, [:resident_id, :sent_at],
        name: :kumbukumbu_paragraph_waiting,
        where: "embedded_at IS NULL AND role IN ('user', 'assistant') AND content <> ''"
      )
    )

    alter table(:kumbukumbu_passage) do
      add(:paragraph, :boolean, null: false, default: false)
    end

    # The nightly index treats a missing cut digest as a model change.
    alter table(:seshat_document) do
      add(:paragraph_digest, :text)
      add(:indexed_commit, :text)
      add(:indexed_path, :text)
    end

    alter table(:kumbukumbu_context_injection) do
      add(:retrieval_run, :map)
    end
  end
end
