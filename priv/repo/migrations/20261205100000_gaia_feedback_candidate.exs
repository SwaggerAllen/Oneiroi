defmodule Oneiroi.Repo.Migrations.GaiaFeedbackCandidate do
  use Ecto.Migration

  # A report's triage candidate (gaia#66): its disposition, the one thing
  # that names, the note and who converted it and when. None of the
  # report's words: those stay in `body`, read as before.
  def change do
    alter table(:gaia_feedback) do
      add(:candidate_disposition, :text)
      add(:candidate_duplicate_of, :integer)
      add(:candidate_delivered_by, :string)
      add(:candidate_task, :integer)
      add(:candidate_note, :text)
      add(:candidate_by, :string)
      add(:candidate_at, :utc_datetime_usec)
    end
  end
end
