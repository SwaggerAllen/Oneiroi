defmodule Oneiroi.Repo.Migrations.SunnaQueueQuestionRouted do
  use Ecto.Migration

  # A question its resident answerer passed to a witness (sunna#178): who
  # passed it, her note (why it is his decision, and what she
  # recommends) and when, kept on the question and shown with it. Nothing
  # to backfill: no question was routed before.
  def change do
    alter table(:sunna_queue_activity) do
      add(:routed_from, :text)
      add(:routed_note, :text)
      add(:routed_at, :utc_datetime_usec)
    end
  end
end
