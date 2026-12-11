defmodule Oneiroi.Repo.Migrations.GaiaFeedbackMemoryReport do
  use Ecto.Migration

  # A memory report (gaia#67, #68), the platform report stream's third
  # kind: its words are the filer's account alone, and a restricted
  # subject's bare entry withholds even that, so a report's body may be
  # none; its description has columns of its own. Nothing else changes
  # for the bug and the feature request.
  def change do
    alter table(:gaia_feedback) do
      modify(:body, :text, null: true, from: {:text, null: false})
      add(:memory_key, :string)
      add(:memory_kind, :string)
      add(:memory_reason, :string)
      add(:memory_other, :text)
      add(:memory_record_kind, :string)
      add(:memory_day, :string)
      add(:memory_restricted, :boolean)
    end

    create(unique_index(:gaia_feedback, [:stream_key, :memory_key], where: "memory_key IS NOT NULL"))
  end
end
