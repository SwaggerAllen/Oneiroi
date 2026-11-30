defmodule Oneiroi.Repo.Migrations.JanusTags do
  use Ecto.Migration

  import Oneiroi.Migration

  # Tags, not scales (janus#68): her definitions, each accepted one with
  # its durable id, and each judge's live applications to whole answers
  # (a run, or her baseline on a question when `run` is null).
  def change do
    projection :janus_tag, scope: :resident do
      add(:episode, :integer, null: false)
      add(:number, :integer, null: false)
      add(:tag_id, :text)
      add(:slug, :text, null: false)
      add(:definition, :text, null: false)
      add(:state, :text, null: false)
      add(:note, :text)
      add(:proposed_by, :text, null: false)
      add(:proposed_at, :utc_datetime_usec, null: false)
      add(:decided_at, :utc_datetime_usec)
      add(:retired_at, :utc_datetime_usec)
    end

    create(unique_index(:janus_tag, [:resident_id, :episode, :number]))

    projection :janus_tag_application, scope: :resident do
      add(:episode, :integer, null: false)
      add(:party, :text, null: false)
      add(:question, :integer, null: false)
      add(:run, :integer)
      add(:tag_id, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    # One live application per author, answer and tag: the baseline's
    # null run is one answer, not many.
    create(
      unique_index(:janus_tag_application, [:resident_id, :episode, :party, :question, :run, :tag_id],
        nulls_distinct: false
      )
    )
  end
end
