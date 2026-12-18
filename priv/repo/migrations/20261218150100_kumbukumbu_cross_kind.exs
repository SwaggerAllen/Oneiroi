defmodule Oneiroi.Repo.Migrations.KumbukumbuCrossKind do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :kumbukumbu_record_edge, scope: :resident do
      add(:source, :text, null: false)
      add(:destination, :text, null: false)
      add(:w, :float, null: false)
      add(:touched_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_record_edge, [:resident_id, :source, :destination]))

    alter table(:kumbukumbu_retrieval_use) do
      add(:evidence, :map)
    end

    # Preserve historical rows at the grain they were originally recorded.
    create(
      unique_index(
        :kumbukumbu_retrieval_use,
        [:resident_id, :session_key, :turn_ref, :target, :stage],
        name: :one_retrieval_fact,
        where:
          "evidence IS NOT NULL AND stage IN ('read','used','returned','considered','carried')"
      )
    )
  end
end
