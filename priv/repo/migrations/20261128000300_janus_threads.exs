defmodule Oneiroi.Repo.Migrations.JanusThreads do
  use Ecto.Migration

  import Oneiroi.Migration

  # The workspace's threads, the succession's own (janus#54): an entry an
  # event or a word said, by step, in the stream's order.
  def change do
    projection :janus_thread_entry, scope: :resident do
      add(:episode, :integer, null: false)
      add(:step, :text, null: false)
      add(:seq, :bigint, null: false)
      add(:kind, :text, null: false)
      add(:event, :text, null: false)
      add(:party, :text)
      add(:text, :text, null: false)
      add(:to_party, :text)
      add(:private, :boolean, null: false, default: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:janus_thread_entry, [:resident_id, :seq]))
    create(index(:janus_thread_entry, [:resident_id, :episode, :step, :seq]))
  end
end
