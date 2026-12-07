defmodule Oneiroi.Repo.Migrations.KumbukumbuLetterAnswers do
  use Ecto.Migration

  # Late answers to ended runs (kumbukumbu#140 to #142): the kind of
  # answer one of the four senders recorded when it wrote the letter,
  # with its own request's number and library path; and on a notice, the
  # number of the late answer it reports, which is where the letter list
  # reads "noticed as" from. Every letter already written recorded no
  # kind and reports none, so the defaults are the truth about it.
  def change do
    alter table(:kumbukumbu_house_letter) do
      add(:answer, :map)
      add(:notice_of, :integer)
    end
  end
end
