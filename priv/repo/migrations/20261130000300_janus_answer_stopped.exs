defmodule Oneiroi.Repo.Migrations.JanusAnswerStopped do
  use Ecto.Migration

  # An answer stopped by the safe word, and an answer asked again
  # (janus#100): `stopped_by` says what ended an answer where it does
  # ("safe_word"); `prior` keeps the outcome a retry came after (its
  # content, refusal, failure and stop), so a stop stays on the record
  # beside its retry and a failure stays readable after one.
  def change do
    for table <- [:janus_run, :janus_baseline] do
      alter table(table) do
        add(:stopped_by, :string)
        add(:prior, :map)
      end
    end
  end
end
